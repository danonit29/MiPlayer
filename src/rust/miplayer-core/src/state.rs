//! Deterministic playback state machine and atomic snapshot representation.

use std::sync::atomic::{AtomicBool, AtomicI32, AtomicI64, AtomicU32, AtomicU8, Ordering};

/// High-level playback state exposed across FFI.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlaybackState {
    Idle = 0,
    Opening = 1,
    Buffering = 2,
    Playing = 3,
    Paused = 4,
    Stopped = 5,
    Ended = 6,
    Error = 7,
}

impl PlaybackState {
    pub fn from_u8(val: u8) -> Self {
        match val {
            1 => Self::Opening,
            2 => Self::Buffering,
            3 => Self::Playing,
            4 => Self::Paused,
            5 => Self::Stopped,
            6 => Self::Ended,
            7 => Self::Error,
            _ => Self::Idle,
        }
    }
}

/// Lock-free atomic state shared between VLC event callbacks and UI polling.
/// Eliminates cross-thread deadlocks between LibVLC internals and UI threads.
pub struct AtomicPlaybackMetrics {
    pub state: AtomicU8,
    pub time_ms: AtomicI64,
    pub duration_ms: AtomicI64,
    pub position_bps: AtomicU32, // 0..10000 basis points (0.00% .. 100.00%)
    pub buffering_pct: AtomicU32,
    pub volume: AtomicI32,
    pub is_muted: AtomicBool,
    pub rate_milli: AtomicI32, // 1000 = 1.0x
    pub video_width: AtomicU32,
    pub video_height: AtomicU32,
    pub is_seekable: AtomicBool,
    pub subtitle_delay_ms: AtomicI64,
    pub audio_delay_ms: AtomicI64,
    pub current_spu_id: AtomicI32,
    pub spu_count: AtomicI32,
    pub audio_track_count: AtomicI32,
}

impl Default for AtomicPlaybackMetrics {
    fn default() -> Self {
        Self {
            state: AtomicU8::new(PlaybackState::Idle as u8),
            time_ms: AtomicI64::new(0),
            duration_ms: AtomicI64::new(0),
            position_bps: AtomicU32::new(0),
            buffering_pct: AtomicU32::new(0),
            volume: AtomicI32::new(100),
            is_muted: AtomicBool::new(false),
            rate_milli: AtomicI32::new(1000),
            video_width: AtomicU32::new(0),
            video_height: AtomicU32::new(0),
            is_seekable: AtomicBool::new(false),
            subtitle_delay_ms: AtomicI64::new(0),
            audio_delay_ms: AtomicI64::new(0),
            current_spu_id: AtomicI32::new(-1),
            spu_count: AtomicI32::new(0),
            audio_track_count: AtomicI32::new(0),
        }
    }
}

impl AtomicPlaybackMetrics {
    pub fn set_state(&self, state: PlaybackState) {
        self.state.store(state as u8, Ordering::Release);
    }

    pub fn get_state(&self) -> PlaybackState {
        PlaybackState::from_u8(self.state.load(Ordering::Acquire))
    }

    pub fn set_position(&self, pos: f32) {
        let clamped = pos.clamp(0.0, 1.0);
        let bps = (clamped * 10000.0).round() as u32;
        self.position_bps.store(bps, Ordering::Release);
    }

    pub fn get_position(&self) -> f32 {
        self.position_bps.load(Ordering::Acquire) as f32 / 10000.0
    }

    pub fn reset_media_metrics(&self) {
        self.time_ms.store(0, Ordering::Release);
        self.duration_ms.store(0, Ordering::Release);
        self.position_bps.store(0, Ordering::Release);
        self.buffering_pct.store(0, Ordering::Release);
        self.video_width.store(0, Ordering::Release);
        self.video_height.store(0, Ordering::Release);
        self.is_seekable.store(false, Ordering::Release);
        self.subtitle_delay_ms.store(0, Ordering::Release);
        self.audio_delay_ms.store(0, Ordering::Release);
        self.current_spu_id.store(-1, Ordering::Release);
        self.spu_count.store(0, Ordering::Release);
        self.audio_track_count.store(0, Ordering::Release);
    }
}

/// C-compatible snapshot structure read by Avalonia UI in a single FFI call.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct MiPlayerSnapshot {
    pub state: u8,
    pub is_muted: u8,
    pub is_seekable: u8,
    pub has_video: u8,
    pub volume: i32,
    pub rate: f32,
    pub position: f32,
    pub buffering_pct: f32,
    pub time_ms: i64,
    pub duration_ms: i64,
    pub video_width: u32,
    pub video_height: u32,
    pub subtitle_delay_ms: i64,
    pub audio_delay_ms: i64,
    pub playlist_index: i32,
    pub playlist_count: i32,
    pub repeat_mode: u8,
    pub shuffle: u8,
    pub spu_count: i32,
    pub audio_track_count: i32,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_state_roundtrip_and_position_clamping() {
        let m = AtomicPlaybackMetrics::default();
        assert_eq!(m.get_state(), PlaybackState::Idle);
        m.set_state(PlaybackState::Playing);
        assert_eq!(m.get_state(), PlaybackState::Playing);

        m.set_position(1.5);
        assert!((m.get_position() - 1.0).abs() < f32::EPSILON);

        m.set_position(-0.5);
        assert!((m.get_position() - 0.0).abs() < f32::EPSILON);

        m.set_position(0.425);
        assert!((m.get_position() - 0.425).abs() < 0.001);
    }
}
