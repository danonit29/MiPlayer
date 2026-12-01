//! Lock-free-friendly triple-buffered RGBA8888 PixelBuffer store for custom video renderers
//! (such as Flutter Desktop TextureRegistrar on Windows).
#![allow(clippy::missing_safety_doc)]

use std::collections::{HashMap, VecDeque};
use std::ffi::{c_char, c_uint, c_void};
use std::ptr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

pub type FrameNotifyFn = unsafe extern "C" fn(user_data: *mut c_void);

#[derive(Debug)]
pub struct VideoFrameData {
    pub pixels: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

struct FrameSlot {
    pixels: Vec<u8>,
    width: u32,
    height: u32,
    pitch: u32,
}

#[derive(Default)]
struct PoolState {
    width: u32,
    height: u32,
    pitch: u32,
    free_buffers: Vec<Vec<u8>>,
    locked_slots: HashMap<usize, FrameSlot>,
    unlocked_slots: HashMap<usize, FrameSlot>,
    unlocked_order: VecDeque<usize>,
    latest_frame: Option<Arc<VideoFrameData>>,
    frame_seq: u64,
}

/// Manages decoded RGBA8888 frames from LibVLC video memory callbacks.
pub struct VideoFrameStore {
    enabled: AtomicBool,
    state: Mutex<PoolState>,
    notify: Mutex<Option<(FrameNotifyFn, usize)>>,
}

impl Default for VideoFrameStore {
    fn default() -> Self {
        Self::new()
    }
}

impl VideoFrameStore {
    pub fn new() -> Self {
        Self {
            enabled: AtomicBool::new(false),
            state: Mutex::new(PoolState::default()),
            notify: Mutex::new(None),
        }
    }

    pub fn is_enabled(&self) -> bool {
        self.enabled.load(Ordering::Acquire)
    }

    pub fn set_notify_callback(&self, cb: Option<FrameNotifyFn>, user_data: *mut c_void) {
        self.enabled.store(true, Ordering::Release);
        if let Ok(mut guard) = self.notify.lock() {
            *guard = cb.map(|f| (f, user_data as usize));
        }
    }

    pub fn clear_notify_callback(&self) {
        self.enabled.store(false, Ordering::Release);
        if let Ok(mut guard) = self.notify.lock() {
            *guard = None;
        }
        self.reset();
    }

    pub fn reset(&self) {
        if let Ok(mut st) = self.state.lock() {
            st.free_buffers.clear();
            st.locked_slots.clear();
            st.unlocked_slots.clear();
            st.unlocked_order.clear();
            st.latest_frame = None;
        }
    }

    /// Configures RGBA format with 32-byte aligned scanline pitch as recommended by LibVLC.
    pub fn configure_format(&self, width: u32, height: u32) -> (u32, u32, u32) {
        let w = width.clamp(1, 7680);
        let h = height.clamp(1, 4320);
        let pitch = ((w * 4) + 31) & !31;

        if let Ok(mut st) = self.state.lock() {
            st.width = w;
            st.height = h;
            st.pitch = pitch;
            st.free_buffers.clear();
            st.locked_slots.clear();
            st.unlocked_slots.clear();
            st.unlocked_order.clear();

            let needed = (pitch as usize) * (h as usize);
            for _ in 0..3 {
                st.free_buffers.push(vec![0u8; needed]);
            }
        }
        (w, h, pitch)
    }

    /// Borrows a pixel buffer for LibVLC decoding; returns pointer handle identifying the slot.
    pub fn lock_buffer(&self) -> *mut c_void {
        let Ok(mut st) = self.state.lock() else {
            return ptr::null_mut();
        };
        if st.width == 0 || st.height == 0 || st.pitch == 0 {
            return ptr::null_mut();
        }
        let needed = (st.pitch as usize) * (st.height as usize);
        let mut buf = st
            .free_buffers
            .pop()
            .unwrap_or_else(|| Vec::with_capacity(needed));
        if buf.len() != needed {
            buf.resize(needed, 0);
        }
        let ptr_addr = buf.as_mut_ptr() as usize;
        let slot = FrameSlot {
            pixels: buf,
            width: st.width,
            height: st.height,
            pitch: st.pitch,
        };
        st.locked_slots.insert(ptr_addr, slot);
        ptr_addr as *mut c_void
    }

    /// Marks a locked frame as decoded; prevents slot buildup if display is skipped.
    pub fn unlock_buffer(&self, picture: *mut c_void) {
        if picture.is_null() {
            return;
        }
        let key = picture as usize;
        let Ok(mut st) = self.state.lock() else {
            return;
        };
        if let Some(slot) = st.locked_slots.remove(&key) {
            st.unlocked_slots.insert(key, slot);
            st.unlocked_order.push_back(key);
            while st.unlocked_order.len() > 4 {
                if let Some(oldest_key) = st.unlocked_order.pop_front() {
                    if let Some(mut dropped) = st.unlocked_slots.remove(&oldest_key) {
                        if dropped.width == st.width
                            && dropped.height == st.height
                            && st.free_buffers.len() < 4
                        {
                            dropped.pixels.clear();
                            st.free_buffers.push(dropped.pixels);
                        }
                    }
                }
            }
        }
    }

    /// Promotes a decoded frame to latest_frame and triggers host notification callback.
    pub fn display_buffer(&self, picture: *mut c_void) {
        if picture.is_null() {
            return;
        }
        let key = picture as usize;
        let slot_opt = {
            let Ok(mut st) = self.state.lock() else {
                return;
            };
            st.unlocked_order.retain(|&k| k != key);
            st.unlocked_slots
                .remove(&key)
                .or_else(|| st.locked_slots.remove(&key))
        };

        let Some(mut slot) = slot_opt else {
            return;
        };

        let tight_row = (slot.width as usize) * 4;
        let tight_len = tight_row * (slot.height as usize);
        let pitch_usize = slot.pitch as usize;

        let frame_arc = if pitch_usize == tight_row {
            slot.pixels.truncate(tight_len);
            Arc::new(VideoFrameData {
                pixels: slot.pixels,
                width: slot.width,
                height: slot.height,
            })
        } else {
            let mut tight = vec![0u8; tight_len];
            for row in 0..(slot.height as usize) {
                let src_start = row * pitch_usize;
                let dst_start = row * tight_row;
                if src_start + tight_row <= slot.pixels.len() && dst_start + tight_row <= tight.len()
                {
                    tight[dst_start..dst_start + tight_row]
                        .copy_from_slice(&slot.pixels[src_start..src_start + tight_row]);
                }
            }
            if let Ok(mut st) = self.state.lock() {
                if slot.width == st.width && slot.height == st.height && st.free_buffers.len() < 4
                {
                    st.free_buffers.push(slot.pixels);
                }
            }
            Arc::new(VideoFrameData {
                pixels: tight,
                width: slot.width,
                height: slot.height,
            })
        };

        if let Ok(mut st) = self.state.lock() {
            let prev = st.latest_frame.replace(frame_arc);
            st.frame_seq = st.frame_seq.wrapping_add(1);
            if let Some(old_arc) = prev {
                if let Ok(old_data) = Arc::try_unwrap(old_arc) {
                    if old_data.width == st.width
                        && old_data.height == st.height
                        && st.free_buffers.len() < 4
                    {
                        st.free_buffers.push(old_data.pixels);
                    }
                }
            }
        }

        let notify_target = self.notify.lock().ok().and_then(|g| *g);
        if let Some((cb, user_data)) = notify_target {
            // SAFETY: user_data and cb were provided by the native host runner until cleared/destroyed.
            unsafe { cb(user_data as *mut c_void) };
        }
    }

    pub fn acquire_latest_frame(&self) -> Option<Arc<VideoFrameData>> {
        self.state.lock().ok().and_then(|st| st.latest_frame.clone())
    }

    pub fn frame_sequence(&self) -> u64 {
        self.state.lock().map(|st| st.frame_seq).unwrap_or(0)
    }
}

/// LibVLC format callback requesting packed 4-channel RGBA (`"RGBA"`).
pub unsafe extern "C" fn vlc_video_format_cb(
    opaque: *mut *mut c_void,
    chroma: *mut c_char,
    width: *mut c_uint,
    height: *mut c_uint,
    pitches: *mut c_uint,
    lines: *mut c_uint,
) -> c_uint {
    if opaque.is_null() || unsafe { (*opaque).is_null() } {
        return 0;
    }
    if chroma.is_null() || width.is_null() || height.is_null() || pitches.is_null() || lines.is_null()
    {
        return 0;
    }
    // SAFETY: opaque points to VideoFrameStore owned by MiPlayerController.
    let store = unsafe { &*(*opaque as *const VideoFrameStore) };
    let (w, h, pitch) = unsafe { store.configure_format(*width, *height) };

    // SAFETY: chroma points to at least 4 bytes allocated by LibVLC; request "RGBA".
    unsafe {
        let chroma_bytes = std::slice::from_raw_parts_mut(chroma as *mut u8, 4);
        chroma_bytes.copy_from_slice(b"RGBA");
        *width = w;
        *height = h;
        *pitches = pitch;
        *lines = h;
    }
    1
}

pub unsafe extern "C" fn vlc_video_cleanup_cb(opaque: *mut c_void) {
    if opaque.is_null() {
        return;
    }
    // SAFETY: opaque points to VideoFrameStore owned by MiPlayerController.
    let store = unsafe { &*(opaque as *const VideoFrameStore) };
    store.reset();
}

pub unsafe extern "C" fn vlc_video_lock_cb(
    opaque: *mut c_void,
    planes: *mut *mut c_void,
) -> *mut c_void {
    if opaque.is_null() || planes.is_null() {
        return ptr::null_mut();
    }
    // SAFETY: opaque points to VideoFrameStore owned by MiPlayerController.
    let store = unsafe { &*(opaque as *const VideoFrameStore) };
    let buf_ptr = store.lock_buffer();
    unsafe {
        *planes = buf_ptr;
    }
    buf_ptr
}

pub unsafe extern "C" fn vlc_video_unlock_cb(
    opaque: *mut c_void,
    picture: *mut c_void,
    _planes: *const *mut c_void,
) {
    if opaque.is_null() {
        return;
    }
    // SAFETY: opaque points to VideoFrameStore owned by MiPlayerController.
    let store = unsafe { &*(opaque as *const VideoFrameStore) };
    store.unlock_buffer(picture);
}

pub unsafe extern "C" fn vlc_video_display_cb(opaque: *mut c_void, picture: *mut c_void) {
    if opaque.is_null() {
        return;
    }
    // SAFETY: opaque points to VideoFrameStore owned by MiPlayerController.
    let store = unsafe { &*(opaque as *const VideoFrameStore) };
    store.display_buffer(picture);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;

    static NOTIFY_HITS: AtomicUsize = AtomicUsize::new(0);

    unsafe extern "C" fn test_notify(_ctx: *mut c_void) {
        NOTIFY_HITS.fetch_add(1, Ordering::SeqCst);
    }

    #[test]
    fn tight_rgba_frame_roundtrip_and_zero_copy_acquire() {
        let store = VideoFrameStore::new();
        NOTIFY_HITS.store(0, Ordering::SeqCst);
        store.set_notify_callback(Some(test_notify), ptr::null_mut());

        let (w, h, pitch) = store.configure_format(640, 360);
        assert_eq!((w, h, pitch), (640, 360, 2560));

        let pic = store.lock_buffer();
        assert!(!pic.is_null());
        unsafe {
            std::ptr::write_bytes(pic as *mut u8, 0xAB, (pitch * h) as usize);
        }
        store.unlock_buffer(pic);
        store.display_buffer(pic);

        assert_eq!(NOTIFY_HITS.load(Ordering::SeqCst), 1);
        assert_eq!(store.frame_sequence(), 1);
        let frame = store.acquire_latest_frame().expect("latest frame must exist");
        assert_eq!(frame.width, 640);
        assert_eq!(frame.height, 360);
        assert_eq!(frame.pixels.len(), 640 * 360 * 4);
        assert_eq!(frame.pixels[0], 0xAB);
    }

    #[test]
    fn non_multiple_of_8_width_repacks_to_tight_pixel_buffer() {
        let store = VideoFrameStore::new();
        let (w, h, pitch) = store.configure_format(854, 4);
        assert_eq!(w, 854);
        assert_eq!(h, 4);
        assert_eq!(pitch, 3424);

        let pic = store.lock_buffer();
        assert!(!pic.is_null());
        unsafe {
            let slice = std::slice::from_raw_parts_mut(pic as *mut u8, (pitch * h) as usize);
            for row in 0..4usize {
                slice[row * (pitch as usize)] = (row as u8) + 10;
            }
        }
        store.unlock_buffer(pic);
        store.display_buffer(pic);

        let frame = store.acquire_latest_frame().expect("frame present");
        assert_eq!(frame.pixels.len(), 854 * 4 * 4);
        assert_eq!(frame.pixels[0], 10);
        assert_eq!(frame.pixels[854 * 4], 11);
        assert_eq!(frame.pixels[2 * 854 * 4], 12);
    }

    #[test]
    fn skipped_display_frames_do_not_accumulate_unbounded() {
        let store = VideoFrameStore::new();
        store.configure_format(64, 64);

        for _ in 0..20 {
            let pic = store.lock_buffer();
            store.unlock_buffer(pic);
        }
        let st = store.state.lock().unwrap();
        assert!(st.unlocked_slots.len() <= 4);
    }
}
