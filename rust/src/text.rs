use crate::{Error, FieldValue};

const DIGITS: &[u8; 36] = b"0123456789abcdefghijklmnopqrstuvwxyz";
const RADIX: u128 = DIGITS.len() as u128;

pub(crate) fn precision(name: &str, chars: Option<u8>, bits: u8) -> Result<u8, Error> {
    let chars = chars
        .filter(|chars| (1..=23).contains(chars))
        .ok_or_else(|| Error(format!("{name}: chars must be 1..=23")))?;
    // The largest encoding has `chars` digits, all with bijective value 36.
    let max = (0..chars).fold(0, |n, _| n * RADIX + RADIX);
    let expected = u128::BITS - max.leading_zeros();
    if u32::from(bits) != expected {
        return Err(Error(format!(
            "{name}: {chars} chars require a width of {expected} bits, got {bits}"
        )));
    }
    Ok(chars)
}

pub(crate) fn encode(name: &str, chars: u8, value: &FieldValue) -> Result<u128, Error> {
    let FieldValue::Text(text) = value else {
        return Err(Error(format!("{name}: expected text")));
    };
    if text.is_empty() {
        return Err(Error(format!("{name}: text is blank")));
    }
    let limit = usize::from(chars);
    if text.chars().take(limit + 1).count() > limit {
        return Err(Error(format!(
            "{name}: text is longer than {chars} characters"
        )));
    }
    text.bytes().try_fold(0, |number, byte| {
        let digit = match byte.to_ascii_lowercase() {
            digit @ b'0'..=b'9' => digit - b'0' + 1,
            digit @ b'a'..=b'z' => digit - b'a' + 11,
            _ => {
                return Err(Error(format!(
                    "{name}: text may only contain ASCII letters and digits"
                )))
            }
        };
        Ok(number * RADIX + u128::from(digit))
    })
}

pub(crate) fn decode(mut number: u128, chars: u8) -> FieldValue {
    let mut reversed = Vec::with_capacity(usize::from(chars));
    while number != 0 {
        number -= 1;
        reversed.push(DIGITS[(number % RADIX) as usize]);
        number /= RADIX;
    }
    reversed.reverse();
    FieldValue::Text(String::from_utf8(reversed).expect("base-36 digits are ASCII"))
}
