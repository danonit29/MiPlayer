//! Thread-safe playlist management with repeat and deterministic shuffle navigation.

use serde::{Deserialize, Serialize};
use std::path::Path;

#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum RepeatMode {
    None = 0,
    One = 1,
    All = 2,
}

impl RepeatMode {
    pub fn from_u8(val: u8) -> Self {
        match val {
            1 => Self::One,
            2 => Self::All,
            _ => Self::None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PlaylistItem {
    pub id: u64,
    pub uri: String,
    pub title: String,
    pub duration_ms: i64,
}

/// Manages ordered media entries, cursor tracking, repeat modes, and shuffle navigation.
pub struct PlaylistEngine {
    items: Vec<PlaylistItem>,
    current_index: Option<usize>,
    repeat_mode: RepeatMode,
    shuffle: bool,
    next_id: u64,
    rng_state: u64,
}

impl Default for PlaylistEngine {
    fn default() -> Self {
        Self {
            items: Vec::new(),
            current_index: None,
            repeat_mode: RepeatMode::None,
            shuffle: false,
            next_id: 1,
            rng_state: 0x9E37_79B9_7F4A_7C15,
        }
    }
}

impl PlaylistEngine {
    /// Derives a clean display title from file path or URL if title is absent.
    pub fn derive_title(uri: &str) -> String {
        let trimmed = uri.trim();
        if trimmed.is_empty() {
            return String::from("Untitled Media");
        }
        if let Some(name) = Path::new(trimmed).file_name().and_then(|s| s.to_str()) {
            if !name.is_empty() {
                return name.to_string();
            }
        }
        trimmed
            .rsplit('/')
            .next()
            .filter(|s| !s.is_empty())
            .unwrap_or(trimmed)
            .to_string()
    }

    pub fn add(&mut self, uri: String, title: Option<String>, duration_ms: i64) -> usize {
        let resolved_title = title
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .unwrap_or_else(|| Self::derive_title(&uri));
        let item = PlaylistItem {
            id: self.next_id,
            uri,
            title: resolved_title,
            duration_ms: duration_ms.max(0),
        };
        self.next_id += 1;
        self.items.push(item);
        let idx = self.items.len() - 1;
        if self.current_index.is_none() {
            self.current_index = Some(idx);
        }
        idx
    }

    pub fn remove(&mut self, index: usize) -> bool {
        if index >= self.items.len() {
            return false;
        }
        self.items.remove(index);
        if self.items.is_empty() {
            self.current_index = None;
        } else if let Some(cur) = self.current_index {
            if cur == index {
                self.current_index = Some(cur.min(self.items.len() - 1));
            } else if cur > index {
                self.current_index = Some(cur - 1);
            }
        }
        true
    }

    pub fn clear(&mut self) {
        self.items.clear();
        self.current_index = None;
    }

    pub fn items(&self) -> &[PlaylistItem] {
        &self.items
    }

    pub fn current_index(&self) -> Option<usize> {
        self.current_index
    }

    pub fn current_item(&self) -> Option<&PlaylistItem> {
        self.current_index.and_then(|idx| self.items.get(idx))
    }

    pub fn jump_to(&mut self, index: usize) -> Option<&PlaylistItem> {
        if index < self.items.len() {
            self.current_index = Some(index);
            self.items.get(index)
        } else {
            None
        }
    }

    pub fn set_repeat_mode(&mut self, mode: RepeatMode) {
        self.repeat_mode = mode;
    }

    pub fn repeat_mode(&self) -> RepeatMode {
        self.repeat_mode
    }

    pub fn set_shuffle(&mut self, shuffle: bool) {
        self.shuffle = shuffle;
    }

    pub fn is_shuffle(&self) -> bool {
        self.shuffle
    }

    fn next_pseudo_random(&mut self) -> usize {
        // Xorshift64* zero-dependency deterministic PRNG
        let mut x = self.rng_state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.rng_state = x;
        ((x.wrapping_mul(0x2545_F491_4F6C_DD1D)) >> 32) as usize
    }

    /// Advances cursor according to repeat/shuffle rules.
    pub fn advance_next(&mut self, auto_advance: bool) -> Option<&PlaylistItem> {
        let len = self.items.len();
        if len == 0 {
            return None;
        }
        if auto_advance && self.repeat_mode == RepeatMode::One {
            return self.current_item();
        }
        if self.shuffle && len > 1 {
            let cur = self.current_index.unwrap_or(0);
            let mut next_idx = self.next_pseudo_random() % len;
            if next_idx == cur {
                next_idx = (cur + 1) % len;
            }
            self.current_index = Some(next_idx);
            return self.items.get(next_idx);
        }

        let cur = self.current_index.unwrap_or(0);
        if cur + 1 < len {
            self.current_index = Some(cur + 1);
            self.items.get(cur + 1)
        } else if self.repeat_mode == RepeatMode::All || !auto_advance {
            self.current_index = Some(0);
            self.items.first()
        } else {
            None
        }
    }

    /// Moves cursor backward.
    pub fn step_prev(&mut self) -> Option<&PlaylistItem> {
        let len = self.items.len();
        if len == 0 {
            return None;
        }
        let cur = self.current_index.unwrap_or(0);
        let prev_idx = if cur > 0 { cur - 1 } else { len - 1 };
        self.current_index = Some(prev_idx);
        self.items.get(prev_idx)
    }

    pub fn update_duration_for_uri(&mut self, uri: &str, duration_ms: i64) {
        if duration_ms <= 0 {
            return;
        }
        for item in &mut self.items {
            if item.uri == uri && item.duration_ms <= 0 {
                item.duration_ms = duration_ms;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_playlist_navigation_and_repeat_modes() {
        let mut pl = PlaylistEngine::default();
        assert!(pl.advance_next(true).is_none());

        pl.add("C:\\Videos\\a.mp4".into(), None, 1000);
        pl.add("C:\\Videos\\b.mp4".into(), Some("Custom B".into()), 2000);

        assert_eq!(pl.current_index(), Some(0));
        assert_eq!(pl.current_item().unwrap().title, "a.mp4");

        // Next without repeat
        assert_eq!(pl.advance_next(true).unwrap().title, "Custom B");
        // End of playlist stops on auto_advance when RepeatMode::None
        assert!(pl.advance_next(true).is_none());

        // Repeat One stays at index 1 on auto_advance
        pl.set_repeat_mode(RepeatMode::One);
        assert_eq!(pl.advance_next(true).unwrap().title, "Custom B");

        // Repeat All wraps around
        pl.set_repeat_mode(RepeatMode::All);
        assert_eq!(pl.advance_next(true).unwrap().title, "a.mp4");
        assert_eq!(pl.step_prev().unwrap().title, "Custom B");
    }

    #[test]
    fn test_playlist_remove_adjusts_cursor() {
        let mut pl = PlaylistEngine::default();
        pl.add("1.mp4".into(), None, 0);
        pl.add("2.mp4".into(), None, 0);
        pl.add("3.mp4".into(), None, 0);
        pl.jump_to(2);
        assert!(pl.remove(0));
        assert_eq!(pl.current_index(), Some(1));
        assert_eq!(pl.current_item().unwrap().uri, "3.mp4");
    }
}
