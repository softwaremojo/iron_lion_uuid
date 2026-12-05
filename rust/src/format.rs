use std::collections::HashSet;

use serde::{de::DeserializeOwned, Deserialize, Deserializer};
use serde_json::value::RawValue;

use crate::spatial::Spatial;
use crate::Error;

pub(crate) const PAYLOAD_BITS: u8 = 122;
pub(crate) const VERSION: u8 = 8;

/// A validated, ordered IronLion layout. Load it once and reuse it across IDs.
#[derive(Debug, Clone)]
pub struct Format {
    pub(crate) fields: Vec<Field>,
}

#[derive(Debug, Clone)]
pub(crate) struct Field {
    pub(crate) name: String,
    pub(crate) kind: Kind,
    pub(crate) bits: u8,
    pub(crate) shift: u8,
}

#[derive(Debug, Clone, Copy)]
pub(crate) enum Kind {
    Time { epoch_ms: i128 },
    Value,
    Counter,
    Random,
    Text { chars: u8 },
    Spatial(Spatial),
}

#[derive(Deserialize)]
struct Spec<'a> {
    spec_version: u64,
    version: u8,
    payload_bits: u8,
    #[serde(borrow)]
    fields: Vec<&'a RawValue>,
}

#[derive(Deserialize)]
struct FieldSpec<'a> {
    name: String,
    kind: String,
    bits: u8,
    offset: u8,
    #[serde(borrow, default, deserialize_with = "present_option")]
    epoch_ms: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present_option")]
    resolution: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present_option")]
    chars: Option<&'a RawValue>,
}

impl FieldSpec<'_> {
    fn validate_options(&self) -> Result<(), Error> {
        for (key, option, allowed) in [
            ("epoch_ms", self.epoch_ms, &["time"][..]),
            ("resolution", self.resolution, &["h3"][..]),
            ("chars", self.chars, &["text", "geohash"][..]),
        ] {
            if option.is_some() && !allowed.contains(&self.kind.as_str()) {
                return Err(Error(format!(
                    "{}: {} field does not accept {key} (only for {})",
                    self.name,
                    self.kind,
                    allowed.join(" or ")
                )));
            }
        }
        Ok(())
    }

    fn parse_option<T: DeserializeOwned>(
        &self,
        key: &str,
        option: Option<&RawValue>,
    ) -> Result<Option<T>, Error> {
        let Some(raw) = option else {
            return Ok(None);
        };
        serde_json::from_str(raw.get())
            .map_err(|err| Error(format!("{}: invalid {key}: {err}", self.name)))
    }
}

impl Format {
    /// Load v1 JSON as authored directly or exported by Ruby's `Format#to_h`.
    /// Known layout settings are valid only on their corresponding kinds.
    /// Ruby lookup metadata and unknown keys are ignored.
    /// `epoch_ms` must fit in `i128`, even if the field can encode offsets
    /// that represent timestamps above `i128::MAX`.
    pub fn from_json(json: &str) -> Result<Self, Error> {
        require_object(json, "format")?;
        let spec: Spec<'_> = serde_json::from_str(json).map_err(json_error)?;
        if spec.spec_version != 1 {
            return Err(Error(format!(
                "unsupported spec_version: {}",
                spec.spec_version
            )));
        }
        if spec.version != VERSION || spec.payload_bits != PAYLOAD_BITS {
            return Err(Error(
                "format requires version 8 and payload_bits 122".into(),
            ));
        }
        let fields = spec
            .fields
            .into_iter()
            .map(|raw| parse_field(raw.get()))
            .collect::<Result<_, _>>()?;
        Self::from_fields(fields)
    }

    fn from_fields(specs: Vec<FieldSpec<'_>>) -> Result<Self, Error> {
        let mut names = HashSet::new();
        let mut fields = Vec::new();
        let mut used = 0;
        let mut has_counter = false;
        if specs.first().is_none_or(|field| field.kind != "time") {
            return Err(Error("format must have one leading time field".into()));
        }
        for spec in &specs {
            let name = &spec.name;
            if !valid_field_name(name) {
                return Err(Error(format!(
                    "invalid field name {name:?}: names must start with a lowercase ASCII letter or '_' \
                     and continue with lowercase ASCII letters, digits or '_'"
                )));
            }
            if !names.insert(name) {
                return Err(Error(format!("duplicate field: {name}")));
            }
            if !(1..=PAYLOAD_BITS).contains(&spec.bits) {
                return Err(Error(format!("{name}: width must be 1..={PAYLOAD_BITS}")));
            }
            if spec.offset != used {
                return Err(Error(format!(
                    "{name}: expected offset {used}, got {}",
                    spec.offset
                )));
            }
            used += spec.bits;
            if used > PAYLOAD_BITS {
                return Err(Error(format!("{name}: layout exceeds {PAYLOAD_BITS} bits")));
            }
            spec.validate_options()?;
            let kind = match spec.kind.as_str() {
                "time" if spec.offset != 0 => {
                    return Err(Error("format must have one leading time field".into()));
                }
                "time" => {
                    let epoch_ms = spec
                        .parse_option::<i128>("epoch_ms", spec.epoch_ms)?
                        .ok_or_else(|| Error(format!("{name}: missing epoch_ms")))?;
                    Kind::Time { epoch_ms }
                }
                // Model IDs are plain integers once resolved by the caller.
                "value" | "model" => Kind::Value,
                "counter" if has_counter => {
                    return Err(Error("format accepts at most one counter".into()))
                }
                "counter" => {
                    has_counter = true;
                    Kind::Counter
                }
                "random" => Kind::Random,
                "text" => Kind::Text {
                    chars: crate::text::precision(
                        name,
                        spec.parse_option("chars", spec.chars)?,
                        spec.bits,
                    )?,
                },
                "h3" => Kind::Spatial(Spatial::h3(
                    name,
                    spec.bits,
                    spec.parse_option("resolution", spec.resolution)?,
                )?),
                "geohash" => Kind::Spatial(Spatial::geohash(
                    name,
                    spec.bits,
                    spec.parse_option("chars", spec.chars)?,
                )?),
                kind => return Err(Error(format!("{name}: unsupported field kind {kind:?}"))),
            };
            fields.push(Field {
                name: name.clone(),
                kind,
                bits: spec.bits,
                shift: PAYLOAD_BITS - used,
            });
        }
        if used != PAYLOAD_BITS {
            return Err(Error(format!(
                "layout must fill {PAYLOAD_BITS} bits, got {used}"
            )));
        }
        Ok(Self { fields })
    }
}

pub(crate) fn mask(bits: u8) -> i128 {
    (1_i128 << bits) - 1
}

// The bit field can represent offsets whose absolute timestamps do not fit in i128.
pub(crate) fn last_representable_value(epoch: i128, bits: u8) -> i128 {
    epoch.saturating_add(mask(bits))
}

fn valid_field_name(name: &str) -> bool {
    let mut bytes = name.bytes();
    matches!(bytes.next(), Some(b'a'..=b'z' | b'_'))
        && bytes.all(|byte| matches!(byte, b'a'..=b'z' | b'0'..=b'9' | b'_'))
}

fn require_object(json: &str, what: &str) -> Result<(), Error> {
    // Derived serde structs also accept positional arrays. V1 requires objects.
    if !json.trim_start().starts_with('{') {
        return Err(Error(format!(
            "invalid format JSON: {what} must be an object"
        )));
    }
    Ok(())
}

fn parse_field(json: &str) -> Result<FieldSpec<'_>, Error> {
    require_object(json, "field")?;
    serde_json::from_str(json).map_err(json_error)
}

fn present_option<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<&'de RawValue>, D::Error> {
    // Keep explicit null distinct from an absent key until kind validation.
    <&RawValue>::deserialize(deserializer).map(Some)
}

fn json_error(err: serde_json::Error) -> Error {
    Error(format!("invalid format JSON: {err}"))
}
