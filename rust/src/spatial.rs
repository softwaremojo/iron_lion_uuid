use h3o::{CellIndex, Resolution};

use crate::{Error, FieldValue};

const GEOHASH_ALPHABET: &[u8; 32] = b"0123456789bcdefghjkmnpqrstuvwxyz";
const H3_DIGIT_BITS: u32 = 45;

#[derive(Debug, Clone, Copy)]
pub(crate) enum Spatial {
    H3(Resolution),
    Geohash(u8),
}

impl Spatial {
    pub(crate) fn h3(name: &str, bits: u8, resolution: Option<u8>) -> Result<Self, Error> {
        let resolution = resolution
            .and_then(|r| Resolution::try_from(r).ok())
            .ok_or_else(|| Error(format!("{name}: H3 resolution must be 0..=15")))?;
        check_width(name, bits, 7 + 3 * u8::from(resolution))?;
        Ok(Self::H3(resolution))
    }

    pub(crate) fn geohash(name: &str, bits: u8, chars: Option<u8>) -> Result<Self, Error> {
        let chars = chars
            .filter(|chars| (1..=24).contains(chars))
            .ok_or_else(|| Error(format!("{name}: geohash chars must be 1..=24")))?;
        check_width(name, bits, 5 * chars)?;
        Ok(Self::Geohash(chars))
    }

    pub(crate) fn encode(self, name: &str, value: &FieldValue) -> Result<u128, Error> {
        match self {
            Self::H3(resolution) => {
                let cell = h3_index(value)
                    .and_then(|index| CellIndex::try_from(index).ok())
                    .ok_or_else(|| {
                        Error(format!(
                            "{name}: expected a valid H3 cell (integer or hex string)"
                        ))
                    })?;
                let parent = cell.parent(resolution).ok_or_else(|| {
                    Error(format!(
                        "{name}: resolution {} cell is coarser than resolution {resolution}",
                        cell.resolution()
                    ))
                })?;
                // Only the base cell and used digits vary at a fixed resolution.
                let index = u64::from(parent);
                let shift = h3_digit_shift(resolution);
                let mask = (1 << (H3_DIGIT_BITS + 7)) - 1;
                Ok(u128::from((index & mask) >> shift))
            }
            Self::Geohash(chars) => encode_geohash(name, value, usize::from(chars)),
        }
    }

    pub(crate) fn decode(self, name: &str, raw: u128) -> Result<FieldValue, Error> {
        let text = match self {
            Self::H3(resolution) => {
                let shift = h3_digit_shift(resolution);
                let index = (1 << 59) // Cell mode.
                    | (u64::from(u8::from(resolution)) << 52)
                    | ((raw as u64) << shift)
                    | ((1 << shift) - 1); // Unused digits are all 7.
                CellIndex::try_from(index)
                    .map_err(|_| Error(format!("{name}: UUID contains an invalid H3 cell")))?
                    .to_string()
            }
            Self::Geohash(chars) => (0..chars)
                .rev()
                .map(|i| char::from(GEOHASH_ALPHABET[((raw >> (5 * i)) & 31) as usize]))
                .collect(),
        };
        Ok(FieldValue::Text(text))
    }
}

fn check_width(name: &str, actual: u8, expected: u8) -> Result<(), Error> {
    if actual != expected {
        return Err(Error(format!(
            "{name}: expected width {expected}, got {actual}"
        )));
    }
    Ok(())
}

fn h3_digit_shift(resolution: Resolution) -> u32 {
    H3_DIGIT_BITS - 3 * u32::from(u8::from(resolution))
}

fn h3_index(value: &FieldValue) -> Option<u64> {
    match value {
        FieldValue::Integer(value) => u64::try_from(*value).ok(),
        FieldValue::Text(text) => {
            let text = text.trim();
            let hex = text
                .strip_prefix("0x")
                .or_else(|| text.strip_prefix("0X"))
                .unwrap_or(text);
            if !(1..=16).contains(&hex.len()) || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
                return None;
            }
            u64::from_str_radix(hex, 16).ok()
        }
    }
}

fn encode_geohash(name: &str, value: &FieldValue, chars: usize) -> Result<u128, Error> {
    let invalid = || Error(format!("{name}: expected a valid geohash string"));
    let FieldValue::Text(text) = value else {
        return Err(invalid());
    };
    let text = text.trim();
    let mut raw = 0;
    for (i, byte) in text.bytes().enumerate() {
        let digit = GEOHASH_ALPHABET
            .iter()
            .position(|&letter| letter == byte.to_ascii_lowercase())
            .ok_or_else(invalid)?;
        // Even discarded suffix characters must be valid geohash digits.
        if i < chars {
            raw = (raw << 5) | digit as u128;
        }
    }
    if text.is_empty() {
        return Err(invalid());
    }
    if text.len() < chars {
        return Err(Error(format!(
            "{name}: expected at least {chars} geohash characters"
        )));
    }
    Ok(raw)
}
