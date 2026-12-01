//! C ABI FFI boundary for MiPlayer Rust Control Plane.
//! Exposes a panic-safe, deadlock-free C interface consumed by .NET 10 Avalonia UI.
#![allow(clippy::missing_safety_doc)]

use crate::cache::{CacheManager, TaskScheduler};
use crate::error::{MiError, MiResult, StatusCode};
use crate::libvlc_bridge::LibVlcDataPlane;
use crate::parser::{find_active_cue, parse_m3u_content, parse_subtitles, SubtitleCue};
use crate::playlist::{PlaylistEngine, RepeatMode};
use crate::state::{AtomicPlaybackMetrics, MiPlayerSnapshot, PlaybackState};
use crate::video_buffer::{
    vlc_video_cleanup_cb, vlc_video_display_cb, vlc_video_format_cb, vlc_video_lock_cb,
    vlc_video_unlock_cb, FrameNotifyFn, VideoFrameData, VideoFrameStore,
};
use std::ffi::{c_char, c_float, c_void, CStr, CString};
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

pub struct MiPlayerController {
    metrics: Arc<AtomicPlaybackMetrics>,
    end_reached_pending: Arc<AtomicBool>,
    playlist: Mutex<PlaylistEngine>,
    cache: Mutex<CacheManager>,
    subtitles: Mutex<Vec<SubtitleCue>>,
    last_error: Mutex<Option<String>>,
    scheduler: TaskScheduler,
    data_plane: Mutex<Option<LibVlcDataPlane>>,
    frame_store: Arc<VideoFrameStore>,
    pending_hwnd: Mutex<Option<usize>>,
}

impl Drop for MiPlayerController {
    fn drop(&mut self) {
        if let Ok(mut guard) = self.data_plane.lock() {
            *guard = None;
        }
        self.frame_store.clear_notify_callback();
    }
}

impl MiPlayerController {
    pub fn new(vlc_dir: Option<&Path>) -> Self {
        let metrics = Arc::new(AtomicPlaybackMetrics::default());
        let end_reached_pending = Arc::new(AtomicBool::new(false));
        let cache_mgr = CacheManager::load_from(CacheManager::default_cache_path());
        metrics
            .volume
            .store(cache_mgr.data().last_volume, Ordering::Release);

        let mut last_err = None;
        let data_plane = match LibVlcDataPlane::load(
            vlc_dir,
            Arc::clone(&metrics),
            Arc::clone(&end_reached_pending),
        ) {
            Ok(dp) => Some(dp),
            Err(e) => {
                last_err = Some(e.to_string());
                None
            }
        };

        Self {
            metrics,
            end_reached_pending,
            playlist: Mutex::new(PlaylistEngine::default()),
            cache: Mutex::new(cache_mgr),
            subtitles: Mutex::new(Vec::new()),
            last_error: Mutex::new(last_err),
            scheduler: TaskScheduler::new(),
            data_plane: Mutex::new(data_plane),
            frame_store: Arc::new(VideoFrameStore::new()),
            pending_hwnd: Mutex::new(None),
        }
    }

    fn set_error(&self, err: &MiError) {
        if let Ok(mut guard) = self.last_error.lock() {
            *guard = Some(err.to_string());
        }
    }

    fn clear_error(&self) {
        if let Ok(mut guard) = self.last_error.lock() {
            *guard = None;
        }
    }

    pub fn open_and_play_uri(&self, uri: &str, add_to_playlist: bool) -> MiResult<()> {
        if add_to_playlist {
            if let Ok(mut pl) = self.playlist.lock() {
                let idx = pl.add(uri.to_string(), None, 0);
                pl.jump_to(idx);
            }
        }
        self.start_uri_on_data_plane(uri)
    }

    fn start_uri_on_data_plane(&self, uri: &str) -> MiResult<()> {
        self.clear_error();
        self.metrics.reset_media_metrics();
        self.metrics.set_state(PlaybackState::Opening);
        if let Ok(mut subs) = self.subtitles.lock() {
            subs.clear();
        }

        let dp_guard = self
            .data_plane
            .lock()
            .map_err(|_| MiError::InvalidState("Data plane lock poisoned".into()))?;
        let dp = dp_guard.as_ref().ok_or_else(|| {
            MiError::EngineNotLoaded("LibVLC runtime DLL not found or failed to initialize".into())
        })?;

        if self.frame_store.is_enabled() {
            let opaque = Arc::as_ptr(&self.frame_store) as *mut c_void;
            let _ = dp.set_hwnd(std::ptr::null_mut());
            let _ = dp.set_video_callbacks(
                Some(vlc_video_lock_cb),
                Some(vlc_video_unlock_cb),
                Some(vlc_video_display_cb),
                opaque,
                Some(vlc_video_format_cb),
                Some(vlc_video_cleanup_cb),
            );
        } else if let Ok(hwnd_guard) = self.pending_hwnd.lock() {
            if let Some(addr) = *hwnd_guard {
                let _ = dp.set_hwnd(addr as *mut c_void);
            }
        }

        let target_vol = self.metrics.volume.load(Ordering::Acquire);
        let _ = dp.set_volume(target_vol);
        let target_rate = self.metrics.rate_milli.load(Ordering::Acquire) as f32 / 1000.0;
        let _ = dp.set_rate(target_rate);

        dp.open_and_play(uri)?;

        // Persist recent media asynchronously via Rust TaskScheduler
        let uri_owned = uri.to_string();
        let title = PlaylistEngine::derive_title(uri);
        if let Ok(mut cache) = self.cache.lock() {
            cache.record_recent(uri_owned, title, 0, 0);
            let snapshot_data = cache.data().clone();
            let cache_path = CacheManager::default_cache_path();
            self.scheduler.spawn(move || {
                let _ = crate::cache::save_json_atomic(&cache_path, &snapshot_data);
            });
        }
        Ok(())
    }

    pub fn tick(&self) {
        if let Ok(dp_guard) = self.data_plane.lock() {
            if let Some(dp) = dp_guard.as_ref() {
                dp.sync_metrics(&self.metrics);
            }
        }

        let duration_ms = self.metrics.duration_ms.load(Ordering::Acquire);
        if duration_ms > 0 {
            if let Ok(mut pl) = self.playlist.lock() {
                if let Some(uri) = pl.current_item().map(|i| i.uri.clone()) {
                    pl.update_duration_for_uri(&uri, duration_ms);
                }
            }
        }

        // Safely handle playlist auto-advance outside of LibVLC event callback thread
        if self.end_reached_pending.swap(false, Ordering::AcqRel) {
            let next_uri = if let Ok(mut pl) = self.playlist.lock() {
                pl.advance_next(true).map(|item| item.uri.clone())
            } else {
                None
            };
            if let Some(uri) = next_uri {
                if let Err(e) = self.start_uri_on_data_plane(&uri) {
                    self.set_error(&e);
                    self.metrics.set_state(PlaybackState::Error);
                }
            }
        }
    }

    pub fn snapshot(&self) -> MiPlayerSnapshot {
        let (pl_idx, pl_count, repeat_mode, shuffle) = if let Ok(pl) = self.playlist.lock() {
            (
                pl.current_index().map(|i| i as i32).unwrap_or(-1),
                pl.items().len() as i32,
                pl.repeat_mode() as u8,
                u8::from(pl.is_shuffle()),
            )
        } else {
            (-1, 0, 0, 0)
        };

        let w = self.metrics.video_width.load(Ordering::Acquire);
        let h = self.metrics.video_height.load(Ordering::Acquire);

        MiPlayerSnapshot {
            state: self.metrics.state.load(Ordering::Acquire),
            is_muted: u8::from(self.metrics.is_muted.load(Ordering::Acquire)),
            is_seekable: u8::from(self.metrics.is_seekable.load(Ordering::Acquire)),
            has_video: u8::from(w > 0 && h > 0),
            volume: self.metrics.volume.load(Ordering::Acquire),
            rate: self.metrics.rate_milli.load(Ordering::Acquire) as f32 / 1000.0,
            position: self.metrics.get_position(),
            buffering_pct: self.metrics.buffering_pct.load(Ordering::Acquire) as f32 / 100.0,
            time_ms: self.metrics.time_ms.load(Ordering::Acquire),
            duration_ms: self.metrics.duration_ms.load(Ordering::Acquire),
            video_width: w,
            video_height: h,
            subtitle_delay_ms: self.metrics.subtitle_delay_ms.load(Ordering::Acquire),
            audio_delay_ms: self.metrics.audio_delay_ms.load(Ordering::Acquire),
            playlist_index: pl_idx,
            playlist_count: pl_count,
            repeat_mode,
            shuffle,
            spu_count: self.metrics.spu_count.load(Ordering::Acquire),
            audio_track_count: self.metrics.audio_track_count.load(Ordering::Acquire),
        }
    }
}

unsafe fn cstr_to_string(ptr: *const c_char) -> MiResult<String> {
    if ptr.is_null() {
        return Err(MiError::NullPointer("string pointer"));
    }
    // SAFETY: Caller guarantees valid null-terminated C string.
    let cstr = unsafe { CStr::from_ptr(ptr) };
    cstr.to_str()
        .map(|s| s.to_string())
        .map_err(|e| MiError::InvalidUtf8(e.to_string()))
}

fn string_to_cstr(s: &str) -> *mut c_char {
    CString::new(s)
        .map(CString::into_raw)
        .unwrap_or_else(|_| CString::new("").unwrap().into_raw())
}

unsafe fn run_with_handle<F>(handle: *mut MiPlayerController, op: F) -> i32
where
    F: FnOnce(&MiPlayerController) -> MiResult<()>,
{
    if handle.is_null() {
        return StatusCode::NullPointer as i32;
    }
    // SAFETY: Handle must be a valid pointer created by miplayer_create.
    let ctrl = unsafe { &*handle };
    match op(ctrl) {
        Ok(()) => StatusCode::Ok as i32,
        Err(e) => {
            ctrl.set_error(&e);
            e.code() as i32
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_create(vlc_dir_utf8: *const c_char) -> *mut MiPlayerController {
    let dir_opt = if vlc_dir_utf8.is_null() {
        None
    } else {
        unsafe { cstr_to_string(vlc_dir_utf8) }
            .ok()
            .filter(|s| !s.is_empty())
    };
    let ctrl = Box::new(MiPlayerController::new(dir_opt.as_deref().map(Path::new)));
    Box::into_raw(ctrl)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_destroy(handle: *mut MiPlayerController) {
    if !handle.is_null() {
        // SAFETY: Reclaims Box created by miplayer_create exactly once.
        unsafe {
            drop(Box::from_raw(handle));
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: Reclaims CString created by CString::into_raw in this library.
        unsafe {
            drop(CString::from_raw(s));
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_is_engine_ready(handle: *mut MiPlayerController) -> i32 {
    if handle.is_null() {
        return 0;
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    i32::from(
        ctrl.data_plane
            .lock()
            .map(|g| g.is_some())
            .unwrap_or(false),
    )
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_engine_version(handle: *mut MiPlayerController) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let ver = ctrl
        .data_plane
        .lock()
        .ok()
        .and_then(|g| g.as_ref().map(|dp| dp.version().to_string()))
        .unwrap_or_else(|| String::from("unavailable"));
    string_to_cstr(&ver)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_last_error(handle: *mut MiPlayerController) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("Null controller handle");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let msg = ctrl
        .last_error
        .lock()
        .ok()
        .and_then(|g| g.clone())
        .unwrap_or_default();
    string_to_cstr(&msg)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_video_hwnd(
    handle: *mut MiPlayerController,
    hwnd: *mut c_void,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(mut pending) = ctrl.pending_hwnd.lock() {
                *pending = if hwnd.is_null() {
                    None
                } else {
                    Some(hwnd as usize)
                };
            }
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_hwnd(hwnd)?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_open_uri(
    handle: *mut MiPlayerController,
    uri_utf8: *const c_char,
    add_to_playlist: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let uri = cstr_to_string(uri_utf8)?;
            ctrl.open_and_play_uri(&uri, add_to_playlist != 0)
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_play(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.play()
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_pause(handle: *mut MiPlayerController, paused: i32) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.set_pause(paused != 0)
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_toggle_play_pause(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let state = ctrl.metrics.get_state();
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            match state {
                PlaybackState::Playing => dp.set_pause(true),
                PlaybackState::Paused => dp.set_pause(false),
                PlaybackState::Stopped | PlaybackState::Ended => dp.play(),
                _ => {
                    drop(dp_guard);
                    let current_uri = ctrl
                        .playlist
                        .lock()
                        .ok()
                        .and_then(|pl| pl.current_item().map(|i| i.uri.clone()));
                    if let Some(uri) = current_uri {
                        ctrl.start_uri_on_data_plane(&uri)
                    } else {
                        Ok(())
                    }
                }
            }
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_stop(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.stop()?;
                }
            }
            ctrl.metrics.set_state(PlaybackState::Stopped);
            ctrl.metrics.time_ms.store(0, Ordering::Release);
            ctrl.metrics.set_position(0.0);
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_seek_time_ms(
    handle: *mut MiPlayerController,
    time_ms: i64,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let clamped = time_ms.max(0);
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.set_time_ms(clamped)?;
            ctrl.metrics.time_ms.store(clamped, Ordering::Release);
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_seek_position(
    handle: *mut MiPlayerController,
    pos: c_float,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.set_position(pos)?;
            ctrl.metrics.set_position(pos);
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_volume(
    handle: *mut MiPlayerController,
    volume: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let clamped = volume.clamp(0, 200);
            ctrl.metrics.volume.store(clamped, Ordering::Release);
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_volume(clamped)?;
                }
            }
            if let Ok(mut cache) = ctrl.cache.lock() {
                cache.set_last_volume(clamped);
                let data = cache.data().clone();
                let p = CacheManager::default_cache_path();
                ctrl.scheduler.spawn(move || {
                    let _ = crate::cache::save_json_atomic(&p, &data);
                });
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_mute(handle: *mut MiPlayerController, muted: i32) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let is_muted = muted != 0;
            ctrl.metrics.is_muted.store(is_muted, Ordering::Release);
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_mute(is_muted)?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_rate(
    handle: *mut MiPlayerController,
    rate: c_float,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let clamped = rate.clamp(0.25, 4.0);
            ctrl.metrics
                .rate_milli
                .store((clamped * 1000.0).round() as i32, Ordering::Release);
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_rate(clamped)?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_aspect_ratio(
    handle: *mut MiPlayerController,
    ratio_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let ratio = if ratio_utf8.is_null() {
                None
            } else {
                Some(cstr_to_string(ratio_utf8)?)
            };
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            if let Some(dp) = dp_guard.as_ref() {
                dp.set_aspect_ratio(ratio.as_deref())?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_load_subtitle_file(
    handle: *mut MiPlayerController,
    path_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let path_str = cstr_to_string(path_utf8)?;
            let content = fs::read_to_string(&path_str)
                .map_err(|e| MiError::IoError(format!("Cannot read subtitle '{path_str}': {e}")))?;
            let parsed = parse_subtitles(&content);
            if let Ok(mut subs) = ctrl.subtitles.lock() {
                *subs = parsed;
            }
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_subtitle_file(&path_str)?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_subtitle_delay_ms(
    handle: *mut MiPlayerController,
    delay_ms: i64,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            ctrl.metrics
                .subtitle_delay_ms
                .store(delay_ms, Ordering::Release);
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    dp.set_spu_delay_ms(delay_ms)?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_active_subtitle_text(
    handle: *mut MiPlayerController,
) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let t = ctrl.metrics.time_ms.load(Ordering::Acquire);
    let delay = ctrl.metrics.subtitle_delay_ms.load(Ordering::Acquire);
    let text = ctrl
        .subtitles
        .lock()
        .ok()
        .and_then(|subs| find_active_cue(&subs, t, delay).map(|c| c.text.clone()))
        .unwrap_or_default();
    string_to_cstr(&text)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_equalizer_preset(
    handle: *mut MiPlayerController,
    preset_index: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.set_equalizer_preset(preset_index)
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_take_snapshot(
    handle: *mut MiPlayerController,
    out_path_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let out_path = cstr_to_string(out_path_utf8)?;
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            let dp = dp_guard
                .as_ref()
                .ok_or_else(|| MiError::EngineNotLoaded("Data plane unavailable".into()))?;
            dp.take_snapshot(&out_path)
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_tick(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            ctrl.tick();
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_snapshot(
    handle: *mut MiPlayerController,
    out_snapshot: *mut MiPlayerSnapshot,
) -> i32 {
    if handle.is_null() || out_snapshot.is_null() {
        return StatusCode::NullPointer as i32;
    }
    // SAFETY: Non-null valid pointers guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let snap = ctrl.snapshot();
    unsafe {
        *out_snapshot = snap;
    }
    StatusCode::Ok as i32
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_add(
    handle: *mut MiPlayerController,
    uri_utf8: *const c_char,
    title_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let uri = cstr_to_string(uri_utf8)?;
            let title = if title_utf8.is_null() {
                None
            } else {
                cstr_to_string(title_utf8).ok().filter(|s| !s.is_empty())
            };
            if let Ok(mut pl) = ctrl.playlist.lock() {
                pl.add(uri, title, 0);
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_load_m3u(
    handle: *mut MiPlayerController,
    m3u_path_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let path_str = cstr_to_string(m3u_path_utf8)?;
            let content = fs::read_to_string(&path_str)
                .map_err(|e| MiError::IoError(format!("Cannot read M3U '{path_str}': {e}")))?;
            let base_dir = Path::new(&path_str).parent();
            let entries = parse_m3u_content(&content, base_dir);
            if let Ok(mut pl) = ctrl.playlist.lock() {
                for e in entries {
                    pl.add(e.uri, Some(e.title), e.duration_ms);
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_remove(
    handle: *mut MiPlayerController,
    index: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if index < 0 {
                return Err(MiError::InvalidState("Negative playlist index".into()));
            }
            if let Ok(mut pl) = ctrl.playlist.lock() {
                pl.remove(index as usize);
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_clear(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(mut pl) = ctrl.playlist.lock() {
                pl.clear();
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_play_index(
    handle: *mut MiPlayerController,
    index: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if index < 0 {
                return Err(MiError::InvalidState("Negative playlist index".into()));
            }
            let target_uri = ctrl
                .playlist
                .lock()
                .ok()
                .and_then(|mut pl| pl.jump_to(index as usize).map(|i| i.uri.clone()))
                .ok_or_else(|| MiError::InvalidState(format!("Index {index} out of bounds")))?;
            ctrl.start_uri_on_data_plane(&target_uri)
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_next(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let next_uri = ctrl
                .playlist
                .lock()
                .ok()
                .and_then(|mut pl| pl.advance_next(false).map(|i| i.uri.clone()));
            if let Some(uri) = next_uri {
                ctrl.start_uri_on_data_plane(&uri)?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_prev(handle: *mut MiPlayerController) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let prev_uri = ctrl
                .playlist
                .lock()
                .ok()
                .and_then(|mut pl| pl.step_prev().map(|i| i.uri.clone()));
            if let Some(uri) = prev_uri {
                ctrl.start_uri_on_data_plane(&uri)?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_set_repeat(
    handle: *mut MiPlayerController,
    mode: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(mut pl) = ctrl.playlist.lock() {
                pl.set_repeat_mode(RepeatMode::from_u8(mode.clamp(0, 2) as u8));
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_set_shuffle(
    handle: *mut MiPlayerController,
    shuffle: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(mut pl) = ctrl.playlist.lock() {
                pl.set_shuffle(shuffle != 0);
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_get_json(
    handle: *mut MiPlayerController,
) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("[]");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let json = ctrl
        .playlist
        .lock()
        .ok()
        .and_then(|pl| serde_json::to_string(pl.items()).ok())
        .unwrap_or_else(|| String::from("[]"));
    string_to_cstr(&json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_recent_json(handle: *mut MiPlayerController) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("[]");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let json = ctrl
        .cache
        .lock()
        .ok()
        .and_then(|c| serde_json::to_string(&c.data().recent_media).ok())
        .unwrap_or_else(|| String::from("[]"));
    string_to_cstr(&json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_get_tracks_json(handle: *mut MiPlayerController) -> *mut c_char {
    if handle.is_null() {
        return string_to_cstr("{}");
    }
    // SAFETY: Valid controller handle guaranteed by caller.
    let ctrl = unsafe { &*handle };
    let json = ctrl
        .data_plane
        .lock()
        .ok()
        .and_then(|g| g.as_ref().map(|dp| dp.query_tracks()))
        .and_then(|info| serde_json::to_string(&info).ok())
        .unwrap_or_else(|| String::from("{}"));
    string_to_cstr(&json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_audio_track(
    handle: *mut MiPlayerController,
    track_id: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            if let Some(dp) = dp_guard.as_ref() {
                dp.set_audio_track(track_id)?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_spu_track(
    handle: *mut MiPlayerController,
    track_id: i32,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            if let Some(dp) = dp_guard.as_ref() {
                dp.set_spu_track(track_id)?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_set_video_adjust(
    handle: *mut MiPlayerController,
    enabled: i32,
    contrast: c_float,
    brightness: c_float,
    saturation: c_float,
    gamma: c_float,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let dp_guard = ctrl
                .data_plane
                .lock()
                .map_err(|_| MiError::InvalidState("lock error".into()))?;
            if let Some(dp) = dp_guard.as_ref() {
                dp.set_video_adjust(enabled != 0, contrast, brightness, saturation, gamma)?;
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_playlist_save_m3u(
    handle: *mut MiPlayerController,
    out_path_utf8: *const c_char,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            let path_str = cstr_to_string(out_path_utf8)?;
            let items = ctrl
                .playlist
                .lock()
                .map_err(|_| MiError::InvalidState("playlist lock error".into()))?
                .items()
                .to_vec();

            let mut out = String::from("#EXTM3U\n");
            for item in items {
                let secs = if item.duration_ms > 0 {
                    item.duration_ms / 1000
                } else {
                    -1
                };
                out.push_str(&format!("#EXTINF:{secs},{}\n{}\n", item.title, item.uri));
            }

            let target = Path::new(&path_str);
            let tmp_path = target.with_file_name(format!(
                "{}.tmp_{}",
                target
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or("playlist"),
                std::process::id()
            ));
            fs::write(&tmp_path, out.as_bytes())
                .map_err(|e| MiError::IoError(format!("Failed writing M3U temp file: {e}")))?;
            if target.exists() {
                let _ = fs::remove_file(target);
            }
            fs::rename(&tmp_path, target)
                .map_err(|e| MiError::IoError(format!("Failed saving M3U: {e}")))?;
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_enable_frame_buffer(
    handle: *mut MiPlayerController,
    notify_cb: Option<FrameNotifyFn>,
    user_data: *mut c_void,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            ctrl.frame_store.set_notify_callback(notify_cb, user_data);
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    let opaque = Arc::as_ptr(&ctrl.frame_store) as *mut c_void;
                    let _ = dp.set_hwnd(std::ptr::null_mut());
                    dp.set_video_callbacks(
                        Some(vlc_video_lock_cb),
                        Some(vlc_video_unlock_cb),
                        Some(vlc_video_display_cb),
                        opaque,
                        Some(vlc_video_format_cb),
                        Some(vlc_video_cleanup_cb),
                    )?;
                }
            }
            Ok(())
        })
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_disable_frame_buffer(
    handle: *mut MiPlayerController,
) -> i32 {
    unsafe {
        run_with_handle(handle, |ctrl| {
            if let Ok(dp_guard) = ctrl.data_plane.lock() {
                if let Some(dp) = dp_guard.as_ref() {
                    let _ = dp.set_video_callbacks(
                        None,
                        None,
                        None,
                        std::ptr::null_mut(),
                        None,
                        None,
                    );
                }
            }
            ctrl.frame_store.clear_notify_callback();
            Ok(())
        })
    }
}

/// Acquires latest RGBA8888 frame for Flutter Desktop PixelBuffer texture rendering.
/// Returns 1 if a frame is available (caller must later call `miplayer_release_frame`),
/// 0 if no frame is available yet, or negative status code on invalid handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_acquire_latest_frame(
    handle: *mut MiPlayerController,
    out_pixels: *mut *const u8,
    out_width: *mut u32,
    out_height: *mut u32,
    out_release_ctx: *mut *mut c_void,
) -> i32 {
    if handle.is_null()
        || out_pixels.is_null()
        || out_width.is_null()
        || out_height.is_null()
        || out_release_ctx.is_null()
    {
        return StatusCode::NullPointer as i32;
    }
    let ctrl = unsafe { &*handle };
    let Some(frame_arc) = ctrl.frame_store.acquire_latest_frame() else {
        unsafe {
            *out_pixels = std::ptr::null();
            *out_width = 0;
            *out_height = 0;
            *out_release_ctx = std::ptr::null_mut();
        }
        return 0;
    };
    let pixels_ptr = frame_arc.pixels.as_ptr();
    let w = frame_arc.width;
    let h = frame_arc.height;
    let raw_arc = Arc::into_raw(frame_arc) as *mut c_void;
    unsafe {
        *out_pixels = pixels_ptr;
        *out_width = w;
        *out_height = h;
        *out_release_ctx = raw_arc;
    }
    1
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn miplayer_release_frame(release_ctx: *mut c_void) {
    if release_ctx.is_null() {
        return;
    }
    unsafe {
        drop(Arc::from_raw(release_ctx as *const VideoFrameData));
    }
}
