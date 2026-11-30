//! Unified error handling and C ABI status codes for MiPlayer Rust Control Plane.

use std::fmt;

/// FFI status codes returned over C ABI.
#[repr(i32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StatusCode {
    Ok = 0,
    NullPointer = -1,
    EngineNotLoaded = -2,
    MediaLoadFailed = -3,
    InvalidUtf8 = -4,
    InvalidState = -5,
    IoError = -6,
    ParseError = -7,
}

/// Internal domain error type with rich diagnostic context.
#[derive(Debug, Clone)]
pub enum MiError {
    NullPointer(&'static str),
    EngineNotLoaded(String),
    MediaLoadFailed(String),
    InvalidUtf8(String),
    InvalidState(String),
    IoError(String),
    ParseError(String),
}

impl MiError {
    /// Maps domain error to stable C ABI status code.
    pub fn code(&self) -> StatusCode {
        match self {
            Self::NullPointer(_) => StatusCode::NullPointer,
            Self::EngineNotLoaded(_) => StatusCode::EngineNotLoaded,
            Self::MediaLoadFailed(_) => StatusCode::MediaLoadFailed,
            Self::InvalidUtf8(_) => StatusCode::InvalidUtf8,
            Self::InvalidState(_) => StatusCode::InvalidState,
            Self::IoError(_) => StatusCode::IoError,
            Self::ParseError(_) => StatusCode::ParseError,
        }
    }
}

impl fmt::Display for MiError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NullPointer(ctx) => write!(f, "Null pointer passed for {ctx}"),
            Self::EngineNotLoaded(msg) => write!(f, "LibVLC data plane not loaded: {msg}"),
            Self::MediaLoadFailed(msg) => write!(f, "Failed to load media: {msg}"),
            Self::InvalidUtf8(msg) => write!(f, "Invalid UTF-8 string: {msg}"),
            Self::InvalidState(msg) => write!(f, "Invalid player state: {msg}"),
            Self::IoError(msg) => write!(f, "I/O failure: {msg}"),
            Self::ParseError(msg) => write!(f, "Parser failure: {msg}"),
        }
    }
}

impl std::error::Error for MiError {}

pub type MiResult<T> = Result<T, MiError>;
