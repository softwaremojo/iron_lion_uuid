use std::collections::BTreeMap;

use crate::{
    format::{last_representable_value, mask, Field, Kind, VERSION},
    Error, Format, Uuid,
};

/// A fully resolved field value; the format determines which variant to use.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FieldValue {
    /// Signed Unix milliseconds for time; non-negative for other numeric fields.
    Integer(i128),
    /// A string for a text, H3 or geohash field; decoded in lowercase.
    Text(String),
}

const LOW_MASK: u128 = (1 << 62) - 1;
const MID_MASK: u128 = (1 << 12) - 1;
const VARIANT: u128 = 0b10;

impl Format {
    /// Encode exactly one value for each field, including counter and random
    /// fields when present. This method never reads the clock or draws entropy.
    pub fn encode(&self, values: &BTreeMap<String, FieldValue>) -> Result<Uuid, Error> {
        let mut payload = 0;
        for field in &self.fields {
            let value = values
                .get(&field.name)
                .ok_or_else(|| Error(format!("missing field {}", field.name)))?;
            payload |= field.encode(value)? << field.shift;
        }
        if values.len() != self.fields.len() {
            let unknown = values
                .keys()
                .find(|name| !self.fields.iter().any(|field| &field.name == *name));
            if let Some(name) = unknown {
                return Err(Error(format!("unknown field {name}")));
            }
        }
        // Copy the 48/12/62-bit payload runs around the UUID version and variant.
        let uuid = ((payload >> 74) << 80)
            | (u128::from(VERSION) << 76)
            | (((payload >> 62) & MID_MASK) << 64)
            | (VARIANT << 62)
            | (payload & LOW_MASK);
        Ok(Uuid::from_u128(uuid))
    }

    /// Decode a UUIDv8 with the RFC variant using this layout. UUIDs do not
    /// contain a format identifier, so the caller must choose the layout.
    /// Returns an error if the decoded timestamp does not fit in `i128`.
    pub fn decode(&self, uuid: Uuid) -> Result<BTreeMap<String, FieldValue>, Error> {
        let bits = uuid.as_u128();
        if (bits >> 76) & 0xf != u128::from(VERSION) || (bits >> 62) & 0b11 != VARIANT {
            return Err(Error(format!(
                "{uuid} is not a UUIDv8 with the RFC variant"
            )));
        }
        let payload = ((bits >> 80) << 74) | (((bits >> 64) & MID_MASK) << 62) | (bits & LOW_MASK);
        self.fields
            .iter()
            .map(|field| {
                let raw = (payload >> field.shift) as i128 & mask(field.bits);
                Ok((field.name.clone(), field.decode(raw)?))
            })
            .collect()
    }
}

impl Field {
    fn encode(&self, value: &FieldValue) -> Result<u128, Error> {
        let epoch = match self.kind {
            Kind::Time { epoch_ms } => epoch_ms,
            Kind::Value | Kind::Counter | Kind::Random => 0,
            Kind::Spatial(spatial) => return spatial.encode(&self.name, value),
            Kind::Text { chars } => return crate::text::encode(&self.name, chars, value),
        };
        let FieldValue::Integer(value) = *value else {
            return Err(Error(format!("{}: expected integer", self.name)));
        };
        let last = last_representable_value(epoch, self.bits);
        if !(epoch..=last).contains(&value) {
            return Err(Error(format!(
                "{}: {value} is outside the {}-bit range {epoch}..={last}",
                self.name, self.bits
            )));
        }
        Ok((value - epoch) as u128)
    }

    fn decode(&self, raw: i128) -> Result<FieldValue, Error> {
        Ok(FieldValue::Integer(match self.kind {
            Kind::Time { epoch_ms } => epoch_ms.checked_add(raw).ok_or_else(|| {
                Error(format!(
                    "{}: decoded Unix milliseconds exceed the i128 range",
                    self.name
                ))
            })?,
            Kind::Value | Kind::Counter | Kind::Random => raw,
            Kind::Spatial(spatial) => return spatial.decode(&self.name, raw as u128),
            Kind::Text { chars } => return Ok(crate::text::decode(raw as u128, chars)),
        }))
    }
}
