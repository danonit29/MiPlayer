//! Atomic file cache manager and lightweight background task scheduler.

use crate::error::{MiError, MiResult};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Sender};
use std::thread::{self, JoinHandle};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct RecentMediaEntry {
    pub uri: String,
    pub title: String,
    pub last_position_ms: i64,
    pub duration_ms: i64,
    pub last_played_epoch: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PlayerCacheData {
    pub last_volume: i32,
    pub recent_media: Vec<RecentMediaEntry>,
}

impl Default for PlayerCacheData {
    fn default() -> Self {
        Self {
            last_volume: 100,
            recent_media: Vec::new(),
        }
    }
}

/// Manages persistent history and settings using crash-safe atomic write (.tmp + rename).
pub struct CacheManager {
    cache_path: PathBuf,
    data: PlayerCacheData,
}

impl CacheManager {
    pub fn default_cache_path() -> PathBuf {
        if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
            return PathBuf::from(local_app_data)
                .join("MiPlayer")
                .join("cache.json");
        }
        std::env::temp_dir().join("MiPlayer").join("cache.json")
    }

    pub fn load_from(path: PathBuf) -> Self {
        let data = fs::read_to_string(&path)
            .ok()
            .and_then(|raw| serde_json::from_str::<PlayerCacheData>(&raw).ok())
            .unwrap_or_default();
        Self {
            cache_path: path,
            data,
        }
    }

    pub fn data(&self) -> &PlayerCacheData {
        &self.data
    }

    pub fn record_recent(&mut self, uri: String, title: String, pos_ms: i64, duration_ms: i64) {
        let epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);

        self.data.recent_media.retain(|e| e.uri != uri);
        self.data.recent_media.insert(
            0,
            RecentMediaEntry {
                uri,
                title,
                last_position_ms: pos_ms.max(0),
                duration_ms: duration_ms.max(0),
                last_played_epoch: epoch,
            },
        );
        self.data.recent_media.truncate(20);
    }

    pub fn set_last_volume(&mut self, volume: i32) {
        self.data.last_volume = volume.clamp(0, 200);
    }

    /// Atomic write pattern: write to `.tmp` sibling then atomically rename to target.
    pub fn save_atomic(&self) -> MiResult<()> {
        save_json_atomic(&self.cache_path, &self.data)
    }
}

pub fn save_json_atomic<T: Serialize>(target: &Path, payload: &T) -> MiResult<()> {
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| MiError::IoError(format!("Failed to create cache dir: {e}")))?;
    }
    let json = serde_json::to_vec_pretty(payload)
        .map_err(|e| MiError::IoError(format!("Serialize error: {e}")))?;

    let tmp_name = format!(
        "{}.tmp_{}",
        target
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("cache"),
        std::process::id()
    );
    let tmp_path = target.with_file_name(tmp_name);

    let write_res = fs::write(&tmp_path, &json);
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(MiError::IoError(format!("Write tmp error: {e}")));
    }

    // Replace existing target safely on Windows & Unix
    if target.exists() {
        let _ = fs::remove_file(target);
    }
    if let Err(e) = fs::rename(&tmp_path, target) {
        let _ = fs::remove_file(&tmp_path);
        return Err(MiError::IoError(format!("Atomic rename failed: {e}")));
    }
    Ok(())
}

/// Non-blocking single-worker background task scheduler for I/O and cache persistence.
pub struct TaskScheduler {
    tx: Option<Sender<Box<dyn FnOnce() + Send + 'static>>>,
    worker: Option<JoinHandle<()>>,
}

impl TaskScheduler {
    pub fn new() -> Self {
        let (tx, rx) = mpsc::channel::<Box<dyn FnOnce() + Send + 'static>>();
        let worker = thread::Builder::new()
            .name("miplayer-rust-scheduler".into())
            .spawn(move || {
                while let Ok(task) = rx.recv() {
                    task();
                }
            })
            .ok();
        Self {
            tx: Some(tx),
            worker,
        }
    }

    pub fn spawn<F>(&self, task: F)
    where
        F: FnOnce() + Send + 'static,
    {
        if let Some(tx) = &self.tx {
            let _ = tx.send(Box::new(task));
        }
    }
}

impl Default for TaskScheduler {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for TaskScheduler {
    fn drop(&mut self) {
        // Drop sender first so worker loop exits cleanly
        drop(self.tx.take());
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_atomic_cache_roundtrip() {
        let dir = std::env::temp_dir().join(format!("miplayer_test_{}", std::process::id()));
        let cache_file = dir.join("cache.json");
        let mut mgr = CacheManager::load_from(cache_file.clone());
        mgr.set_last_volume(85);
        mgr.record_recent("C:\\movie.mkv".into(), "movie.mkv".into(), 5000, 120_000);
        mgr.save_atomic().expect("atomic save must succeed");

        let reloaded = CacheManager::load_from(cache_file.clone());
        assert_eq!(reloaded.data().last_volume, 85);
        assert_eq!(reloaded.data().recent_media.len(), 1);
        assert_eq!(reloaded.data().recent_media[0].title, "movie.mkv");

        let _ = fs::remove_dir_all(&dir);
    }
}
