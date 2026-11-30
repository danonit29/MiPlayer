//! Memory-safe parsers for M3U/M3U8 playlists and SRT/WebVTT subtitles.
//! Designed to neutralize buffer overflows and malformed UTF-8 crashes on untrusted inputs.

use crate::error::{MiError, MiResult};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedPlaylistEntry {
    pub uri: String,
    pub title: String,
    pub duration_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SubtitleCue {
    pub index: usize,
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

/// Parses M3U / M3U8 playlist content safely, resolving relative file paths against base_dir.
pub fn parse_m3u_content(content: &str, base_dir: Option<&Path>) -> Vec<ParsedPlaylistEntry> {
    let cleaned = content.trim_start_matches('\u{FEFF}');
    let mut entries = Vec::new();
    let mut pending_duration_ms: i64 = 0;
    let mut pending_title: Option<String> = None;

    for raw_line in cleaned.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(extinf) = line.strip_prefix("#EXTINF:") {
            if let Some((dur_part, title_part)) = extinf.split_once(',') {
                let dur_secs = dur_part.trim().parse::<f64>().unwrap_or(-1.0);
                pending_duration_ms = if dur_secs > 0.0 {
                    (dur_secs * 1000.0).round() as i64
                } else {
                    0
                };
                let t = title_part.trim();
                if !t.is_empty() {
                    pending_title = Some(t.to_string());
                }
            }
            continue;
        }
        if line.starts_with('#') {
            continue;
        }

        let resolved_uri = resolve_media_uri(line, base_dir);
        let title = pending_title
            .take()
            .unwrap_or_else(|| crate::playlist::PlaylistEngine::derive_title(&resolved_uri));

        entries.push(ParsedPlaylistEntry {
            uri: resolved_uri,
            title,
            duration_ms: pending_duration_ms,
        });
        pending_duration_ms = 0;
    }

    entries
}

fn resolve_media_uri(raw: &str, base_dir: Option<&Path>) -> String {
    let lower = raw.to_ascii_lowercase();
    if lower.starts_with("http://")
        || lower.starts_with("https://")
        || lower.starts_with("rtsp://")
        || lower.starts_with("file://")
    {
        return raw.to_string();
    }
    let path = Path::new(raw);
    if path.is_absolute() {
        return raw.to_string();
    }
    if let Some(dir) = base_dir {
        let joined: PathBuf = dir.join(path);
        return joined.to_string_lossy().into_owned();
    }
    raw.to_string()
}

/// Parses SubRip (.srt) or WebVTT (.vtt) timestamp strings (e.g. `00:01:23,456` or `01:23.456`).
pub fn parse_subtitle_timestamp(raw: &str) -> MiResult<i64> {
    let token = raw.split_whitespace().next().unwrap_or("");
    let normalized = token.replace(',', ".");
    let parts: Vec<&str> = normalized.split(':').collect();

    let (hours, minutes, sec_str) = match parts.len() {
        3 => (
            parts[0]
                .parse::<i64>()
                .map_err(|_| MiError::ParseError(format!("Invalid hours in '{raw}'")))?,
            parts[1]
                .parse::<i64>()
                .map_err(|_| MiError::ParseError(format!("Invalid minutes in '{raw}'")))?,
            parts[2],
        ),
        2 => (
            0,
            parts[0]
                .parse::<i64>()
                .map_err(|_| MiError::ParseError(format!("Invalid minutes in '{raw}'")))?,
            parts[1],
        ),
        _ => {
            return Err(MiError::ParseError(format!(
                "Unsupported timestamp format '{raw}'"
            )))
        }
    };

    let (secs, millis) = if let Some((s, ms)) = sec_str.split_once('.') {
        let s_val = s
            .parse::<i64>()
            .map_err(|_| MiError::ParseError(format!("Invalid seconds in '{raw}'")))?;
        // Pad or truncate fractional seconds safely to milliseconds
        let ms_digits: String = ms.chars().filter(|c| c.is_ascii_digit()).take(3).collect();
        let ms_padded = format!("{ms_digits:0<3}");
        let ms_val = ms_padded.parse::<i64>().unwrap_or(0);
        (s_val, ms_val)
    } else {
        let s_val = sec_str
            .parse::<i64>()
            .map_err(|_| MiError::ParseError(format!("Invalid seconds in '{raw}'")))?;
        (s_val, 0)
    };

    Ok(((hours * 3600 + minutes * 60 + secs) * 1000) + millis)
}

/// Strips unsafe markup tags while preserving clean subtitle lines.
fn sanitize_subtitle_text(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut in_tag = false;
    for ch in raw.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out.trim().to_string()
}

/// Parses `.srt` or `.vtt` subtitle text safely into sorted cues.
pub fn parse_subtitles(content: &str) -> Vec<SubtitleCue> {
    let cleaned = content.trim_start_matches('\u{FEFF}').replace("\r\n", "\n");
    let mut cues = Vec::new();
    let mut idx_counter = 1usize;

    for block in cleaned.split("\n\n") {
        let lines: Vec<&str> = block.lines().map(|l| l.trim()).collect();
        if lines.is_empty() {
            continue;
        }
        // Locate the timing line containing "-->"
        let Some(timing_pos) = lines.iter().position(|l| l.contains("-->")) else {
            continue;
        };
        let timing_line = lines[timing_pos];
        let Some((start_str, end_str)) = timing_line.split_once("-->") else {
            continue;
        };

        let Ok(start_ms) = parse_subtitle_timestamp(start_str) else {
            continue;
        };
        let Ok(end_ms) = parse_subtitle_timestamp(end_str) else {
            continue;
        };
        if end_ms < start_ms {
            continue;
        }

        let text_lines = &lines[timing_pos + 1..];
        let joined = text_lines.join("\n");
        let text = sanitize_subtitle_text(&joined);
        if text.is_empty() {
            continue;
        }

        cues.push(SubtitleCue {
            index: idx_counter,
            start_ms,
            end_ms,
            text,
        });
        idx_counter += 1;
    }

    cues.sort_by_key(|c| c.start_ms);
    cues
}

/// Finds active subtitle cue at `playback_ms` adjusted by `delay_ms` using binary search O(log N).
pub fn find_active_cue(cues: &[SubtitleCue], playback_ms: i64, delay_ms: i64) -> Option<&SubtitleCue> {
    if cues.is_empty() {
        return None;
    }
    let effective_ms = playback_ms - delay_ms;
    let pos = cues.partition_point(|c| c.start_ms <= effective_ms);
    if pos == 0 {
        return None;
    }
    let candidate = &cues[pos - 1];
    if effective_ms >= candidate.start_ms && effective_ms <= candidate.end_ms {
        Some(candidate)
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_m3u_playlist() {
        let m3u = "\u{FEFF}#EXTM3U\n#EXTINF:125,Test Song\nmedia/song.mp3\nhttps://example.com/live.m3u8\n";
        let base = Path::new("C:\\Music");
        let parsed = parse_m3u_content(m3u, Some(base));
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].title, "Test Song");
        assert_eq!(parsed[0].duration_ms, 125_000);
        assert!(parsed[0].uri.contains("song.mp3"));
        assert_eq!(parsed[1].uri, "https://example.com/live.m3u8");
    }

    #[test]
    fn test_parse_srt_and_binary_search_lookup() {
        let srt = "1\r\n00:00:01,500 --> 00:00:04,000\r\n<b>Hello</b> MiPlayer!\r\n\r\n2\r\n00:00:05,000 --> 00:00:08,250\r\nSecond line\r\n";
        let cues = parse_subtitles(srt);
        assert_eq!(cues.len(), 2);
        assert_eq!(cues[0].start_ms, 1500);
        assert_eq!(cues[0].end_ms, 4000);
        assert_eq!(cues[0].text, "Hello MiPlayer!");

        assert!(find_active_cue(&cues, 1000, 0).is_none());
        assert_eq!(find_active_cue(&cues, 2000, 0).unwrap().text, "Hello MiPlayer!");
        // Delay +1000ms shifts cue 1 from 1500..4000 to 2500..5000
        assert!(find_active_cue(&cues, 2000, 1000).is_none());
        assert_eq!(find_active_cue(&cues, 3000, 1000).unwrap().text, "Hello MiPlayer!");
    }

    #[test]
    fn test_malformed_subtitle_does_not_panic() {
        let bad = "WEBVTT\n\nGARBAGE --> BAD\nText\n\n00:00:10.000 --> 00:00:05.000\nInverted\n";
        let cues = parse_subtitles(bad);
        assert!(cues.is_empty());
    }
}
