use std::{
    collections::BTreeMap,
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};

use crate::{
    format::{mask, Kind},
    Error, FieldValue, Format, Uuid,
};

/// A single minting sequence. Share this instance by reference or with `Arc`.
#[derive(Debug)]
pub struct Generator {
    format: Format,
    counter_index: usize,
    last: Mutex<Option<(i128, i128)>>,
}

impl Generator {
    /// Start a fresh sequence. Automatic minting requires a counter field.
    pub fn new(format: Format) -> Result<Self, Error> {
        let counter_index = format
            .fields
            .iter()
            .position(|field| matches!(field.kind, Kind::Counter))
            .ok_or_else(|| Error("automatic minting requires a counter field".into()))?;
        Ok(Self {
            format,
            counter_index,
            last: Mutex::new(None),
        })
    }

    /// Mint one UUID using the system clock and caller-supplied application fields.
    pub fn mint(&self, values: &BTreeMap<String, FieldValue>) -> Result<Uuid, Error> {
        self.mint_at(values, unix_millis(SystemTime::now()))
    }

    fn mint_at(&self, values: &BTreeMap<String, FieldValue>, wall_ms: i128) -> Result<Uuid, Error> {
        let mut last = self
            .last
            .lock()
            .map_err(|_| Error("generator state lock is poisoned".into()))?;
        let (timestamp, sequence) = match *last {
            Some((timestamp, sequence)) if wall_ms <= timestamp => {
                if sequence < mask(self.format.fields[self.counter_index].bits) {
                    (timestamp, sequence + 1)
                } else {
                    let next = timestamp.checked_add(1).ok_or_else(|| {
                        Error("logical timestamp is outside the representable range".into())
                    })?;
                    (next, 0)
                }
            }
            _ => (wall_ms, 0),
        };
        let mut resolved = values.clone();
        resolved.insert(
            self.format.fields[0].name.clone(),
            FieldValue::Integer(timestamp),
        );
        resolved.insert(
            self.format.fields[self.counter_index].name.clone(),
            FieldValue::Integer(sequence),
        );
        let uuid = self.format.encode(&resolved)?;
        *last = Some((timestamp, sequence));
        Ok(uuid)
    }
}

fn unix_millis(time: SystemTime) -> i128 {
    match time.duration_since(UNIX_EPOCH) {
        Ok(duration) => duration.as_millis() as i128,
        Err(error) => -(error.duration().as_nanos().div_ceil(1_000_000) as i128),
    }
}

#[cfg(test)]
mod tests;
