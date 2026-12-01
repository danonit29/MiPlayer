//! Dynamic Dual-ABI C/C++ Data Plane bridge for LibVLC (supports both LibVLC 3.x and 4.x).
//! All unsafe FFI interactions with LibVLC native libraries are isolated inside this module.

use crate::error::{MiError, MiResult};
use crate::state::{AtomicPlaybackMetrics, PlaybackState};
use libloading::Library;
use serde::Serialize;
use std::ffi::{c_char, c_float, c_int, c_uint, c_void, CStr, CString};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

// LibVLC event type constants (verified against libvlc_event_type_name across 3.x / 4.x)
const LIBVLC_MEDIA_PLAYER_OPENING: c_int = 0x102;
const LIBVLC_MEDIA_PLAYER_BUFFERING: c_int = 0x103;
const LIBVLC_MEDIA_PLAYER_PLAYING: c_int = 0x104;
const LIBVLC_MEDIA_PLAYER_PAUSED: c_int = 0x105;
const LIBVLC_MEDIA_PLAYER_STOPPED: c_int = 0x106;
const LIBVLC_MEDIA_PLAYER_END_REACHED: c_int = 0x109;
const LIBVLC_MEDIA_PLAYER_ENCOUNTERED_ERROR: c_int = 0x10A;
const LIBVLC_MEDIA_PLAYER_TIME_CHANGED: c_int = 0x10B;
const LIBVLC_MEDIA_PLAYER_POSITION_CHANGED: c_int = 0x10C;
const LIBVLC_MEDIA_PLAYER_SEEKABLE_CHANGED: c_int = 0x10D;
const LIBVLC_MEDIA_PLAYER_LENGTH_CHANGED: c_int = 0x111;

#[repr(C)]
#[derive(Copy, Clone)]
struct LibVlcEventBuffering {
    new_cache: c_float,
}

#[repr(C)]
#[derive(Copy, Clone)]
struct LibVlcEventTimeChanged {
    new_time: i64,
}

#[repr(C)]
#[derive(Copy, Clone)]
struct LibVlcEventPositionChanged {
    new_position: c_float,
}

#[repr(C)]
#[derive(Copy, Clone)]
struct LibVlcEventSeekableChanged {
    new_seekable: c_int,
}

#[repr(C)]
#[derive(Copy, Clone)]
struct LibVlcEventLengthChanged {
    new_length: i64,
}

#[repr(C)]
#[derive(Copy, Clone)]
union LibVlcEventUnion {
    buffering: LibVlcEventBuffering,
    time_changed: LibVlcEventTimeChanged,
    position_changed: LibVlcEventPositionChanged,
    seekable_changed: LibVlcEventSeekableChanged,
    length_changed: LibVlcEventLengthChanged,
    _padding: [u64; 4],
}

#[repr(C)]
pub struct LibVlcEvent {
    pub event_type: c_int,
    pub p_obj: *mut c_void,
    u: LibVlcEventUnion,
}

#[repr(C)]
pub struct LibVlcTrackDescription {
    pub i_id: c_int,
    pub psz_name: *mut c_char,
    pub p_next: *mut LibVlcTrackDescription,
}

#[derive(Debug, Clone, Serialize)]
pub struct TrackInfo {
    pub id: i32,
    pub name: String,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct MediaTracksInfo {
    pub audio_tracks: Vec<TrackInfo>,
    pub subtitle_tracks: Vec<TrackInfo>,
    pub current_audio_id: i32,
    pub current_spu_id: i32,
}

type EventCallbackFn = unsafe extern "C" fn(*const LibVlcEvent, *mut c_void);

type FnGetVersion = unsafe extern "C" fn() -> *const c_char;
type FnErrmsg = unsafe extern "C" fn() -> *const c_char;
type FnNew = unsafe extern "C" fn(c_int, *const *const c_char) -> *mut c_void;
type FnRelease = unsafe extern "C" fn(*mut c_void);

type FnMediaNewPathV3 = unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_void;
type FnMediaNewLocV3 = unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_void;
type FnMediaNewPathV4 = unsafe extern "C" fn(*const c_char) -> *mut c_void;
type FnMediaNewLocV4 = unsafe extern "C" fn(*const c_char) -> *mut c_void;
type FnMediaRelease = unsafe extern "C" fn(*mut c_void);

type FnMediaPlayerNew = unsafe extern "C" fn(*mut c_void) -> *mut c_void;
type FnMediaPlayerRelease = unsafe extern "C" fn(*mut c_void);
type FnMediaPlayerSetMedia = unsafe extern "C" fn(*mut c_void, *mut c_void);
type FnMediaPlayerSetHwnd = unsafe extern "C" fn(*mut c_void, *mut c_void);
type FnMediaPlayerPlay = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnMediaPlayerSetPause = unsafe extern "C" fn(*mut c_void, c_int);
type FnMediaPlayerStop = unsafe extern "C" fn(*mut c_void);
type FnMediaPlayerStopAsyncV4 = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnMediaPlayerEventManager = unsafe extern "C" fn(*mut c_void) -> *mut c_void;

type FnMediaPlayerGetTime = unsafe extern "C" fn(*mut c_void) -> i64;
type FnMediaPlayerSetTimeV3 = unsafe extern "C" fn(*mut c_void, i64);
type FnMediaPlayerSetTimeV4 = unsafe extern "C" fn(*mut c_void, i64, bool) -> c_int;
type FnMediaPlayerGetLength = unsafe extern "C" fn(*mut c_void) -> i64;
type FnMediaPlayerGetPosition = unsafe extern "C" fn(*mut c_void) -> c_float;
type FnMediaPlayerSetPositionV3 = unsafe extern "C" fn(*mut c_void, c_float);
type FnMediaPlayerSetPositionV4 = unsafe extern "C" fn(*mut c_void, c_float, bool) -> c_int;
type FnMediaPlayerSetRate = unsafe extern "C" fn(*mut c_void, c_float) -> c_int;
type FnMediaPlayerIsSeekable = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnMediaPlayerGetState = unsafe extern "C" fn(*mut c_void) -> c_int;

type FnAudioGetVolume = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnAudioSetVolume = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
type FnAudioGetMute = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnAudioSetMute = unsafe extern "C" fn(*mut c_void, c_int);
type FnAudioGetTrack = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnAudioSetTrack = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
type FnAudioGetTrackDesc = unsafe extern "C" fn(*mut c_void) -> *mut LibVlcTrackDescription;
type FnTrackDescListRelease = unsafe extern "C" fn(*mut LibVlcTrackDescription);

type FnVideoGetSize = unsafe extern "C" fn(*mut c_void, c_uint, *mut c_uint, *mut c_uint) -> c_int;
type FnVideoSetAspectRatio = unsafe extern "C" fn(*mut c_void, *const c_char);
type FnVideoSetMouseInput = unsafe extern "C" fn(*mut c_void, c_uint);
type FnVideoSetKeyInput = unsafe extern "C" fn(*mut c_void, c_uint);
type FnVideoSetSpuDelay = unsafe extern "C" fn(*mut c_void, i64) -> c_int;
type FnVideoSetSubtitleFile = unsafe extern "C" fn(*mut c_void, *const c_char) -> c_int;
type FnVideoGetSpu = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnVideoSetSpu = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
type FnVideoGetSpuCount = unsafe extern "C" fn(*mut c_void) -> c_int;
type FnVideoGetSpuDesc = unsafe extern "C" fn(*mut c_void) -> *mut LibVlcTrackDescription;
type FnVideoTakeSnapshot = unsafe extern "C" fn(*mut c_void, c_uint, *const c_char, c_uint, c_uint) -> c_int;
type FnVideoSetAdjustInt = unsafe extern "C" fn(*mut c_void, c_uint, c_int);
type FnVideoSetAdjustFloat = unsafe extern "C" fn(*mut c_void, c_uint, c_float);

type FnAudioEqNewFromPreset = unsafe extern "C" fn(c_uint) -> *mut c_void;
type FnAudioEqRelease = unsafe extern "C" fn(*mut c_void);
type FnMediaPlayerSetEq = unsafe extern "C" fn(*mut c_void, *mut c_void) -> c_int;

type FnEventAttach = unsafe extern "C" fn(*mut c_void, c_int, EventCallbackFn, *mut c_void) -> c_int;
type FnEventDetach = unsafe extern "C" fn(*mut c_void, c_int, EventCallbackFn, *mut c_void);

pub type LibVlcVideoLockCb =
    unsafe extern "C" fn(opaque: *mut c_void, planes: *mut *mut c_void) -> *mut c_void;
pub type LibVlcVideoUnlockCb =
    unsafe extern "C" fn(opaque: *mut c_void, picture: *mut c_void, planes: *const *mut c_void);
pub type LibVlcVideoDisplayCb = unsafe extern "C" fn(opaque: *mut c_void, picture: *mut c_void);
pub type LibVlcVideoFormatCb = unsafe extern "C" fn(
    opaque: *mut *mut c_void,
    chroma: *mut c_char,
    width: *mut c_uint,
    height: *mut c_uint,
    pitches: *mut c_uint,
    lines: *mut c_uint,
) -> c_uint;
pub type LibVlcVideoCleanupCb = unsafe extern "C" fn(opaque: *mut c_void);

type FnVideoSetCallbacks = unsafe extern "C" fn(
    *mut c_void,
    Option<LibVlcVideoLockCb>,
    Option<LibVlcVideoUnlockCb>,
    Option<LibVlcVideoDisplayCb>,
    *mut c_void,
);
type FnVideoSetFormatCallbacks =
    unsafe extern "C" fn(*mut c_void, Option<LibVlcVideoFormatCb>, Option<LibVlcVideoCleanupCb>);

struct EventCallbackContext {
    metrics: Arc<AtomicPlaybackMetrics>,
    end_reached_pending: Arc<AtomicBool>,
}

unsafe extern "C" fn vlc_event_handler(event: *const LibVlcEvent, user_data: *mut c_void) {
    if event.is_null() || user_data.is_null() {
        return;
    }
    // SAFETY: user_data points to an EventCallbackContext valid until Drop detaches all events.
    let ctx = unsafe { &*(user_data as *const EventCallbackContext) };
    let ev = unsafe { &*event };

    match ev.event_type {
        LIBVLC_MEDIA_PLAYER_OPENING => {
            ctx.metrics.set_state(PlaybackState::Opening);
        }
        LIBVLC_MEDIA_PLAYER_BUFFERING => {
            let pct = unsafe { ev.u.buffering.new_cache };
            ctx.metrics
                .buffering_pct
                .store((pct.clamp(0.0, 100.0) * 100.0).round() as u32, Ordering::Release);
            let cur_state = ctx.metrics.get_state();
            if cur_state != PlaybackState::Paused {
                if pct < 99.5 {
                    ctx.metrics.set_state(PlaybackState::Buffering);
                } else if cur_state == PlaybackState::Buffering {
                    ctx.metrics.set_state(PlaybackState::Playing);
                }
            }
        }
        LIBVLC_MEDIA_PLAYER_PLAYING => {
            ctx.metrics.set_state(PlaybackState::Playing);
            ctx.metrics.buffering_pct.store(10000, Ordering::Release);
        }
        LIBVLC_MEDIA_PLAYER_PAUSED => {
            ctx.metrics.set_state(PlaybackState::Paused);
        }
        LIBVLC_MEDIA_PLAYER_STOPPED => {
            ctx.metrics.set_state(PlaybackState::Stopped);
        }
        LIBVLC_MEDIA_PLAYER_END_REACHED => {
            ctx.metrics.set_state(PlaybackState::Ended);
            ctx.end_reached_pending.store(true, Ordering::Release);
        }
        LIBVLC_MEDIA_PLAYER_ENCOUNTERED_ERROR => {
            ctx.metrics.set_state(PlaybackState::Error);
        }
        LIBVLC_MEDIA_PLAYER_TIME_CHANGED => {
            let t = unsafe { ev.u.time_changed.new_time };
            if t >= 0 {
                ctx.metrics.time_ms.store(t, Ordering::Release);
            }
        }
        LIBVLC_MEDIA_PLAYER_POSITION_CHANGED => {
            let p = unsafe { ev.u.position_changed.new_position };
            if p.is_finite() {
                ctx.metrics.set_position(p);
            }
        }
        LIBVLC_MEDIA_PLAYER_SEEKABLE_CHANGED => {
            let s = unsafe { ev.u.seekable_changed.new_seekable };
            ctx.metrics.is_seekable.store(s != 0, Ordering::Release);
        }
        LIBVLC_MEDIA_PLAYER_LENGTH_CHANGED => {
            let len = unsafe { ev.u.length_changed.new_length };
            if len >= 0 {
                ctx.metrics.duration_ms.store(len, Ordering::Release);
            }
        }
        _ => {}
    }
}

/// Owns the loaded LibVLC libraries, instance, media player, and event context.
pub struct LibVlcDataPlane {
    _core_lib: Option<Library>,
    lib: Library,
    instance: *mut c_void,
    player: *mut c_void,
    event_manager: *mut c_void,
    cb_ctx_ptr: *mut EventCallbackContext,
    version: String,
    is_v4: bool,
    attached_events: Vec<c_int>,
}

// SAFETY: LibVLC instance and player pointers are thread-safe according to LibVLC specification
// and guarded by the controller Mutex when performing control operations.
unsafe impl Send for LibVlcDataPlane {}
unsafe impl Sync for LibVlcDataPlane {}

impl LibVlcDataPlane {
    pub fn load(
        preferred_dir: Option<&Path>,
        metrics: Arc<AtomicPlaybackMetrics>,
        end_reached_pending: Arc<AtomicBool>,
    ) -> MiResult<Self> {
        let search_dirs = build_search_dirs(preferred_dir);
        let mut load_errors = Vec::new();

        for dir in &search_dirs {
            let libvlc_path = dir.join("libvlc.dll");
            if !libvlc_path.is_file() {
                continue;
            }
            let plugins_dir = dir.join("plugins");
            if plugins_dir.is_dir() && std::env::var_os("VLC_PLUGIN_PATH").is_none() {
                // SAFETY: Set during single-threaded engine bootstrap before libvlc_new.
                unsafe {
                    std::env::set_var("VLC_PLUGIN_PATH", &plugins_dir);
                }
            }

            let core_path = dir.join("libvlccore.dll");
            let core_lib = if core_path.is_file() {
                // SAFETY: Loading official libvlccore.dll alongside libvlc.dll.
                unsafe { Library::new(&core_path) }.ok()
            } else {
                None
            };

            // SAFETY: Loading official libvlc.dll from verified search directory.
            match unsafe { Library::new(&libvlc_path) } {
                Ok(lib) => {
                    return Self::init_with_library(lib, core_lib, metrics, end_reached_pending);
                }
                Err(e) => {
                    load_errors.push(format!("{}: {e}", libvlc_path.display()));
                }
            }
        }

        // Fallback: try system PATH lookup
        // SAFETY: Standard dynamic library lookup by name.
        match unsafe { Library::new("libvlc.dll") } {
            Ok(lib) => Self::init_with_library(lib, None, metrics, end_reached_pending),
            Err(e) => {
                load_errors.push(format!("PATH(libvlc.dll): {e}"));
                Err(MiError::EngineNotLoaded(load_errors.join(" | ")))
            }
        }
    }

    fn init_with_library(
        lib: Library,
        core_lib: Option<Library>,
        metrics: Arc<AtomicPlaybackMetrics>,
        end_reached_pending: Arc<AtomicBool>,
    ) -> MiResult<Self> {
        // SAFETY: Resolving version symbol from loaded libvlc.dll.
        let version = unsafe {
            let get_ver: libloading::Symbol<FnGetVersion> = lib
                .get(b"libvlc_get_version\0")
                .map_err(|e| MiError::EngineNotLoaded(format!("Missing libvlc_get_version: {e}")))?;
            let ptr = get_ver();
            if ptr.is_null() {
                String::from("unknown")
            } else {
                CStr::from_ptr(ptr).to_string_lossy().into_owned()
            }
        };
        let is_v4 = version.trim_start().starts_with('4');

        let args_c = [
            CString::new("--no-video-title-show").unwrap(),
            CString::new("--quiet").unwrap(),
            CString::new("--no-osd").unwrap(),
        ];
        let arg_ptrs: Vec<*const c_char> = args_c.iter().map(|s| s.as_ptr()).collect();

        // SAFETY: Creating LibVLC instance and media player.
        let instance = unsafe {
            let vlc_new: libloading::Symbol<FnNew> = lib
                .get(b"libvlc_new\0")
                .map_err(|e| MiError::EngineNotLoaded(format!("Missing libvlc_new: {e}")))?;
            vlc_new(arg_ptrs.len() as c_int, arg_ptrs.as_ptr())
        };
        if instance.is_null() {
            let err_detail = Self::read_errmsg(&lib);
            return Err(MiError::EngineNotLoaded(format!(
                "libvlc_new returned null ({err_detail})"
            )));
        }

        // SAFETY: Creating media player from valid instance.
        let player = unsafe {
            let mp_new: libloading::Symbol<FnMediaPlayerNew> = lib
                .get(b"libvlc_media_player_new\0")
                .map_err(|e| MiError::EngineNotLoaded(format!("Missing libvlc_media_player_new: {e}")))?;
            mp_new(instance)
        };
        if player.is_null() {
            unsafe {
                if let Ok(rel) = lib.get::<FnRelease>(b"libvlc_release\0") {
                    rel(instance);
                }
            }
            return Err(MiError::EngineNotLoaded(
                "libvlc_media_player_new returned null".into(),
            ));
        }

        // Disable native VLC mouse/key hijacking so Avalonia UI handles DoubleClick, Space, Scroll cleanly
        unsafe {
            if let Ok(f) = lib.get::<FnVideoSetMouseInput>(b"libvlc_video_set_mouse_input\0") {
                f(player, 0);
            }
            if let Ok(f) = lib.get::<FnVideoSetKeyInput>(b"libvlc_video_set_key_input\0") {
                f(player, 0);
            }
        }

        // SAFETY: Obtaining event manager for valid player.
        let event_manager = unsafe {
            let em_fn: libloading::Symbol<FnMediaPlayerEventManager> = lib
                .get(b"libvlc_media_player_event_manager\0")
                .map_err(|e| {
                    MiError::EngineNotLoaded(format!(
                        "Missing libvlc_media_player_event_manager: {e}"
                    ))
                })?;
            em_fn(player)
        };

        let cb_ctx = Box::new(EventCallbackContext {
            metrics,
            end_reached_pending,
        });
        let cb_ctx_ptr = Box::into_raw(cb_ctx);

        let events_to_attach = [
            LIBVLC_MEDIA_PLAYER_OPENING,
            LIBVLC_MEDIA_PLAYER_BUFFERING,
            LIBVLC_MEDIA_PLAYER_PLAYING,
            LIBVLC_MEDIA_PLAYER_PAUSED,
            LIBVLC_MEDIA_PLAYER_STOPPED,
            LIBVLC_MEDIA_PLAYER_END_REACHED,
            LIBVLC_MEDIA_PLAYER_ENCOUNTERED_ERROR,
            LIBVLC_MEDIA_PLAYER_TIME_CHANGED,
            LIBVLC_MEDIA_PLAYER_POSITION_CHANGED,
            LIBVLC_MEDIA_PLAYER_SEEKABLE_CHANGED,
            LIBVLC_MEDIA_PLAYER_LENGTH_CHANGED,
        ];

        let mut attached_events = Vec::new();
        if !event_manager.is_null() {
            if let Ok(attach_fn) = unsafe { lib.get::<FnEventAttach>(b"libvlc_event_attach\0") } {
                for ev_id in events_to_attach {
                    let rc = unsafe {
                        attach_fn(
                            event_manager,
                            ev_id,
                            vlc_event_handler,
                            cb_ctx_ptr as *mut c_void,
                        )
                    };
                    if rc == 0 {
                        attached_events.push(ev_id);
                    }
                }
            }
        }

        Ok(Self {
            _core_lib: core_lib,
            lib,
            instance,
            player,
            event_manager,
            cb_ctx_ptr,
            version,
            is_v4,
            attached_events,
        })
    }

    fn read_errmsg(lib: &Library) -> String {
        // SAFETY: libvlc_errmsg returns static or thread-local C string.
        unsafe {
            if let Ok(f) = lib.get::<FnErrmsg>(b"libvlc_errmsg\0") {
                let p = f();
                if !p.is_null() {
                    return CStr::from_ptr(p).to_string_lossy().into_owned();
                }
            }
        }
        String::from("no detailed error")
    }

    pub fn version(&self) -> &str {
        &self.version
    }

    pub fn set_hwnd(&self, hwnd: *mut c_void) -> MiResult<()> {
        // SAFETY: player is valid; hwnd may be null to detach drawable.
        unsafe {
            let f: libloading::Symbol<FnMediaPlayerSetHwnd> = self
                .lib
                .get(b"libvlc_media_player_set_hwnd\0")
                .map_err(|e| MiError::EngineNotLoaded(format!("set_hwnd symbol missing: {e}")))?;
            f(self.player, hwnd);
        }
        Ok(())
    }

    pub fn set_video_callbacks(
        &self,
        lock_cb: Option<LibVlcVideoLockCb>,
        unlock_cb: Option<LibVlcVideoUnlockCb>,
        display_cb: Option<LibVlcVideoDisplayCb>,
        opaque: *mut c_void,
        format_cb: Option<LibVlcVideoFormatCb>,
        cleanup_cb: Option<LibVlcVideoCleanupCb>,
    ) -> MiResult<()> {
        // SAFETY: player pointer is valid; callbacks live at least as long as active playback.
        unsafe {
            let set_cb: libloading::Symbol<FnVideoSetCallbacks> = self
                .lib
                .get(b"libvlc_video_set_callbacks\0")
                .map_err(|e| {
                    MiError::EngineNotLoaded(format!("libvlc_video_set_callbacks missing: {e}"))
                })?;
            let set_fmt: libloading::Symbol<FnVideoSetFormatCallbacks> = self
                .lib
                .get(b"libvlc_video_set_format_callbacks\0")
                .map_err(|e| {
                    MiError::EngineNotLoaded(format!(
                        "libvlc_video_set_format_callbacks missing: {e}"
                    ))
                })?;
            set_cb(self.player, lock_cb, unlock_cb, display_cb, opaque);
            set_fmt(self.player, format_cb, cleanup_cb);
        }
        Ok(())
    }

    pub fn open_and_play(&self, uri: &str) -> MiResult<()> {
        let c_uri = CString::new(uri).map_err(|_| MiError::InvalidUtf8(uri.to_string()))?;
        let is_url = uri.contains("://");

        // SAFETY: Creating media via v3 or v4 signature, setting on player, and releasing media ref.
        let media = unsafe {
            if self.is_v4 {
                if is_url {
                    let f: libloading::Symbol<FnMediaNewLocV4> = self
                        .lib
                        .get(b"libvlc_media_new_location\0")
                        .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
                    f(c_uri.as_ptr())
                } else {
                    let f: libloading::Symbol<FnMediaNewPathV4> = self
                        .lib
                        .get(b"libvlc_media_new_path\0")
                        .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
                    f(c_uri.as_ptr())
                }
            } else if is_url {
                let f: libloading::Symbol<FnMediaNewLocV3> = self
                    .lib
                    .get(b"libvlc_media_new_location\0")
                    .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
                f(self.instance, c_uri.as_ptr())
            } else {
                let f: libloading::Symbol<FnMediaNewPathV3> = self
                    .lib
                    .get(b"libvlc_media_new_path\0")
                    .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
                f(self.instance, c_uri.as_ptr())
            }
        };

        if media.is_null() {
            return Err(MiError::MediaLoadFailed(format!(
                "Cannot open media '{uri}': {}",
                Self::read_errmsg(&self.lib)
            )));
        }

        // SAFETY: Attach media to player, release local ref, then invoke play.
        unsafe {
            let set_media: libloading::Symbol<FnMediaPlayerSetMedia> = self
                .lib
                .get(b"libvlc_media_player_set_media\0")
                .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
            set_media(self.player, media);

            let rel_media: libloading::Symbol<FnMediaRelease> = self
                .lib
                .get(b"libvlc_media_release\0")
                .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
            rel_media(media);

            let play_fn: libloading::Symbol<FnMediaPlayerPlay> = self
                .lib
                .get(b"libvlc_media_player_play\0")
                .map_err(|e| MiError::MediaLoadFailed(e.to_string()))?;
            if play_fn(self.player) != 0 {
                return Err(MiError::MediaLoadFailed(format!(
                    "libvlc_media_player_play failed: {}",
                    Self::read_errmsg(&self.lib)
                )));
            }
        }
        Ok(())
    }

    pub fn play(&self) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnMediaPlayerPlay> = self
                .lib
                .get(b"libvlc_media_player_play\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            if f(self.player) != 0 {
                return Err(MiError::InvalidState(Self::read_errmsg(&self.lib)));
            }
        }
        Ok(())
    }

    pub fn set_pause(&self, paused: bool) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnMediaPlayerSetPause> = self
                .lib
                .get(b"libvlc_media_player_set_pause\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, if paused { 1 } else { 0 });
        }
        Ok(())
    }

    pub fn stop(&self) -> MiResult<()> {
        unsafe {
            if self.is_v4 {
                if let Ok(f) = self
                    .lib
                    .get::<FnMediaPlayerStopAsyncV4>(b"libvlc_media_player_stop_async\0")
                {
                    f(self.player);
                    return Ok(());
                }
            }
            let f: libloading::Symbol<FnMediaPlayerStop> = self
                .lib
                .get(b"libvlc_media_player_stop\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player);
        }
        Ok(())
    }

    pub fn set_time_ms(&self, time_ms: i64) -> MiResult<()> {
        unsafe {
            if self.is_v4 {
                let f: libloading::Symbol<FnMediaPlayerSetTimeV4> = self
                    .lib
                    .get(b"libvlc_media_player_set_time\0")
                    .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
                f(self.player, time_ms, false);
            } else {
                let f: libloading::Symbol<FnMediaPlayerSetTimeV3> = self
                    .lib
                    .get(b"libvlc_media_player_set_time\0")
                    .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
                f(self.player, time_ms);
            }
        }
        Ok(())
    }

    pub fn set_position(&self, pos: f32) -> MiResult<()> {
        let clamped = pos.clamp(0.0, 1.0);
        unsafe {
            if self.is_v4 {
                let f: libloading::Symbol<FnMediaPlayerSetPositionV4> = self
                    .lib
                    .get(b"libvlc_media_player_set_position\0")
                    .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
                f(self.player, clamped, false);
            } else {
                let f: libloading::Symbol<FnMediaPlayerSetPositionV3> = self
                    .lib
                    .get(b"libvlc_media_player_set_position\0")
                    .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
                f(self.player, clamped);
            }
        }
        Ok(())
    }

    pub fn set_volume(&self, volume: i32) -> MiResult<()> {
        let clamped = volume.clamp(0, 200);
        unsafe {
            let f: libloading::Symbol<FnAudioSetVolume> = self
                .lib
                .get(b"libvlc_audio_set_volume\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, clamped);
        }
        Ok(())
    }

    pub fn set_mute(&self, muted: bool) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnAudioSetMute> = self
                .lib
                .get(b"libvlc_audio_set_mute\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, if muted { 1 } else { 0 });
        }
        Ok(())
    }

    pub fn set_rate(&self, rate: f32) -> MiResult<()> {
        let clamped = rate.clamp(0.25, 4.0);
        unsafe {
            let f: libloading::Symbol<FnMediaPlayerSetRate> = self
                .lib
                .get(b"libvlc_media_player_set_rate\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, clamped);
        }
        Ok(())
    }

    pub fn set_aspect_ratio(&self, ratio: Option<&str>) -> MiResult<()> {
        let c_ratio = ratio
            .filter(|r| !r.trim().is_empty() && !r.eq_ignore_ascii_case("default"))
            .map(CString::new)
            .transpose()
            .map_err(|_| MiError::InvalidUtf8("aspect ratio".into()))?;
        let ptr = c_ratio.as_ref().map_or(std::ptr::null(), |s| s.as_ptr());
        unsafe {
            let f: libloading::Symbol<FnVideoSetAspectRatio> = self
                .lib
                .get(b"libvlc_video_set_aspect_ratio\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, ptr);
        }
        Ok(())
    }

    pub fn set_subtitle_file(&self, path: &str) -> MiResult<()> {
        let c_path = CString::new(path).map_err(|_| MiError::InvalidUtf8(path.to_string()))?;
        unsafe {
            let f: libloading::Symbol<FnVideoSetSubtitleFile> = self
                .lib
                .get(b"libvlc_video_set_subtitle_file\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, c_path.as_ptr());
        }
        Ok(())
    }

    pub fn set_spu_delay_ms(&self, delay_ms: i64) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnVideoSetSpuDelay> = self
                .lib
                .get(b"libvlc_video_set_spu_delay\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            // LibVLC expects delay in microseconds
            f(self.player, delay_ms * 1000);
        }
        Ok(())
    }

    pub fn set_equalizer_preset(&self, preset_index: i32) -> MiResult<()> {
        unsafe {
            let set_eq: libloading::Symbol<FnMediaPlayerSetEq> = self
                .lib
                .get(b"libvlc_media_player_set_equalizer\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            if preset_index < 0 {
                set_eq(self.player, std::ptr::null_mut());
                return Ok(());
            }
            let new_eq: libloading::Symbol<FnAudioEqNewFromPreset> = self
                .lib
                .get(b"libvlc_audio_equalizer_new_from_preset\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            let rel_eq: libloading::Symbol<FnAudioEqRelease> = self
                .lib
                .get(b"libvlc_audio_equalizer_release\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            let eq = new_eq(preset_index as c_uint);
            if eq.is_null() {
                return Err(MiError::InvalidState(format!(
                    "Invalid equalizer preset index {preset_index}"
                )));
            }
            set_eq(self.player, eq);
            rel_eq(eq);
        }
        Ok(())
    }

    pub fn set_video_adjust(
        &self,
        enabled: bool,
        contrast: f32,
        brightness: f32,
        saturation: f32,
        gamma: f32,
    ) -> MiResult<()> {
        unsafe {
            let set_int: libloading::Symbol<FnVideoSetAdjustInt> = self
                .lib
                .get(b"libvlc_video_set_adjust_int\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            let set_flt: libloading::Symbol<FnVideoSetAdjustFloat> = self
                .lib
                .get(b"libvlc_video_set_adjust_float\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;

            set_int(self.player, 0, i32::from(enabled));
            if enabled {
                set_flt(self.player, 1, contrast.clamp(0.0, 2.0));
                set_flt(self.player, 2, brightness.clamp(0.0, 2.0));
                set_flt(self.player, 4, saturation.clamp(0.0, 3.0));
                set_flt(self.player, 5, gamma.clamp(0.01, 10.0));
            }
        }
        Ok(())
    }

    pub fn take_snapshot(&self, output_path: &str) -> MiResult<()> {
        let c_path =
            CString::new(output_path).map_err(|_| MiError::InvalidUtf8(output_path.to_string()))?;
        unsafe {
            let f: libloading::Symbol<FnVideoTakeSnapshot> = self
                .lib
                .get(b"libvlc_video_take_snapshot\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            if f(self.player, 0, c_path.as_ptr(), 0, 0) != 0 {
                return Err(MiError::IoError(format!(
                    "Snapshot failed for '{output_path}'"
                )));
            }
        }
        Ok(())
    }

    pub fn set_audio_track(&self, track_id: i32) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnAudioSetTrack> = self
                .lib
                .get(b"libvlc_audio_set_track\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, track_id);
        }
        Ok(())
    }

    pub fn set_spu_track(&self, track_id: i32) -> MiResult<()> {
        unsafe {
            let f: libloading::Symbol<FnVideoSetSpu> = self
                .lib
                .get(b"libvlc_video_set_spu\0")
                .map_err(|e| MiError::EngineNotLoaded(e.to_string()))?;
            f(self.player, track_id);
        }
        Ok(())
    }

    pub fn query_tracks(&self) -> MediaTracksInfo {
        let mut info = MediaTracksInfo {
            current_audio_id: -1,
            current_spu_id: -1,
            ..Default::default()
        };
        unsafe {
            if let Ok(f) = self.lib.get::<FnAudioGetTrack>(b"libvlc_audio_get_track\0") {
                info.current_audio_id = f(self.player);
            }
            if let Ok(f) = self.lib.get::<FnVideoGetSpu>(b"libvlc_video_get_spu\0") {
                info.current_spu_id = f(self.player);
            }
            if let Ok(rel_desc) = self
                .lib
                .get::<FnTrackDescListRelease>(b"libvlc_track_description_list_release\0")
            {
                if let Ok(get_aud) = self
                    .lib
                    .get::<FnAudioGetTrackDesc>(b"libvlc_audio_get_track_description\0")
                {
                    let head = get_aud(self.player);
                    info.audio_tracks = collect_track_list(head);
                    if !head.is_null() {
                        rel_desc(head);
                    }
                }
                if let Ok(get_spu) = self
                    .lib
                    .get::<FnVideoGetSpuDesc>(b"libvlc_video_get_spu_description\0")
                {
                    let head = get_spu(self.player);
                    info.subtitle_tracks = collect_track_list(head);
                    if !head.is_null() {
                        rel_desc(head);
                    }
                }
            }
        }
        info
    }

    /// Synchronizes live counters (state, time, duration, video size, volume) from Data Plane into atomic snapshot.
    pub fn sync_metrics(&self, metrics: &AtomicPlaybackMetrics) {
        unsafe {
            if let Ok(f) = self
                .lib
                .get::<FnMediaPlayerGetState>(b"libvlc_media_player_get_state\0")
            {
                let st = f(self.player);
                if (3..=7).contains(&st) {
                    metrics.set_state(PlaybackState::from_u8(st as u8));
                }
            }
            if let Ok(f) = self
                .lib
                .get::<FnMediaPlayerGetTime>(b"libvlc_media_player_get_time\0")
            {
                let t = f(self.player);
                if t >= 0 {
                    metrics.time_ms.store(t, Ordering::Release);
                }
            }
            if let Ok(f) = self
                .lib
                .get::<FnMediaPlayerGetLength>(b"libvlc_media_player_get_length\0")
            {
                let len = f(self.player);
                if len >= 0 {
                    metrics.duration_ms.store(len, Ordering::Release);
                }
            }
            if let Ok(f) = self
                .lib
                .get::<FnMediaPlayerGetPosition>(b"libvlc_media_player_get_position\0")
            {
                let pos = f(self.player);
                if pos.is_finite() && pos >= 0.0 {
                    metrics.set_position(pos);
                }
            }
            if let Ok(f) = self
                .lib
                .get::<FnMediaPlayerIsSeekable>(b"libvlc_media_player_is_seekable\0")
            {
                metrics
                    .is_seekable
                    .store(f(self.player) != 0, Ordering::Release);
            }
            if let Ok(f) = self
                .lib
                .get::<FnAudioGetVolume>(b"libvlc_audio_get_volume\0")
            {
                let v = f(self.player);
                if v >= 0 {
                    metrics.volume.store(v, Ordering::Release);
                }
            }
            if let Ok(f) = self.lib.get::<FnAudioGetMute>(b"libvlc_audio_get_mute\0") {
                metrics.is_muted.store(f(self.player) != 0, Ordering::Release);
            }
            if let Ok(f) = self.lib.get::<FnVideoGetSize>(b"libvlc_video_get_size\0") {
                let mut w: c_uint = 0;
                let mut h: c_uint = 0;
                if f(self.player, 0, &mut w, &mut h) == 0 {
                    metrics.video_width.store(w, Ordering::Release);
                    metrics.video_height.store(h, Ordering::Release);
                } else {
                    metrics.video_width.store(0, Ordering::Release);
                    metrics.video_height.store(0, Ordering::Release);
                }
            }
            if let Ok(f) = self.lib.get::<FnVideoGetSpuCount>(b"libvlc_video_get_spu_count\0") {
                metrics.spu_count.store(f(self.player).max(0), Ordering::Release);
            }
        }
    }
}

impl Drop for LibVlcDataPlane {
    fn drop(&mut self) {
        // SAFETY: Always detach events before releasing player and callback context to avoid UAF.
        unsafe {
            if !self.event_manager.is_null() && !self.cb_ctx_ptr.is_null() {
                if let Ok(detach) = self.lib.get::<FnEventDetach>(b"libvlc_event_detach\0") {
                    for &ev_id in &self.attached_events {
                        detach(
                            self.event_manager,
                            ev_id,
                            vlc_event_handler,
                            self.cb_ctx_ptr as *mut c_void,
                        );
                    }
                }
            }
            if !self.player.is_null() {
                let _ = self.stop();
                if let Ok(rel_mp) = self
                    .lib
                    .get::<FnMediaPlayerRelease>(b"libvlc_media_player_release\0")
                {
                    rel_mp(self.player);
                }
                self.player = std::ptr::null_mut();
            }
            if !self.instance.is_null() {
                if let Ok(rel_inst) = self.lib.get::<FnRelease>(b"libvlc_release\0") {
                    rel_inst(self.instance);
                }
                self.instance = std::ptr::null_mut();
            }
            if !self.cb_ctx_ptr.is_null() {
                drop(Box::from_raw(self.cb_ctx_ptr));
                self.cb_ctx_ptr = std::ptr::null_mut();
            }
        }
    }
}

unsafe fn collect_track_list(mut head: *mut LibVlcTrackDescription) -> Vec<TrackInfo> {
    let mut out = Vec::new();
    while !head.is_null() {
        // SAFETY: caller guarantees valid linked list from LibVLC.
        let node = unsafe { &*head };
        let name = if node.psz_name.is_null() {
            format!("Track {}", node.i_id)
        } else {
            unsafe { CStr::from_ptr(node.psz_name) }
                .to_string_lossy()
                .into_owned()
        };
        out.push(TrackInfo {
            id: node.i_id,
            name,
        });
        head = node.p_next;
    }
    out
}

fn build_search_dirs(preferred_dir: Option<&Path>) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Some(p) = preferred_dir {
        dirs.push(p.to_path_buf());
    }
    if let Ok(exe_path) = std::env::current_exe() {
        if let Some(exe_dir) = exe_path.parent() {
            dirs.push(exe_dir.to_path_buf());
            dirs.push(exe_dir.join("vlc"));
        }
    }
    dirs.push(PathBuf::from(r"C:\Program Files\VideoLAN\VLC"));
    dirs.push(PathBuf::from(r"C:\Program Files (x86)\VideoLAN\VLC"));
    dirs
}
