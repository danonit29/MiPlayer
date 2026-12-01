#![deny(unsafe_op_in_unsafe_fn)]

//! MiPlayer Rust Control Plane
//!
//! Coordinates playback state, deterministic playlist engine, memory-safe parsers,
//! crash-safe atomic cache management, and dynamic LibVLC Data Plane bindings.

pub mod cache;
pub mod error;
pub mod ffi;
pub mod libvlc_bridge;
pub mod parser;
pub mod playlist;
pub mod state;
pub mod video_buffer;
