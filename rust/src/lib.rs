#![doc = include_str!("../README.md")]

mod codec;
mod format;
mod generator;
mod spatial;
mod text;

pub use codec::FieldValue;
pub use format::Format;
pub use generator::Generator;
pub use uuid::Uuid;

/// A format, codec, or minting error.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error(String);

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for Error {}
