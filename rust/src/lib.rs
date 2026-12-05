#![doc = include_str!("../README.md")]

mod codec;
mod format;
mod spatial;
mod text;

pub use codec::FieldValue;
pub use format::Format;
pub use uuid::Uuid;

/// An invalid format, field value, or UUID.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error(String);

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for Error {}
