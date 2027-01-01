//! Claude Code statusLine: one line showing context usage, e.g. `ctx 42% · 84k/200k`.
//!
//! Rust port of hooks/ctx-statusline (Python). Reads the statusLine JSON on
//! stdin. Prefers the context_window figures Claude Code supplies; falls
//! back to the last assistant usage in the transcript. Fail-open: prints
//! nothing and exits 0 on any problem, so the footer never breaks.

use ctx_guard_common::crash::guard;
use ctx_guard_common::pyjson::{parse, Value};
use std::io::{self, Read, Write};

const HOOK: &str = "ctx-statusline";

/// `human(n)`: 1_000_000+ gets an `M` suffix, 1_000+ a `k` suffix, else the
/// plain number. The scaled value is rounded to one decimal, then trailing
/// zeros and a bare dot are trimmed, as Python's `f"{x:.1f}".rstrip("0").rstrip(".")`.
fn human(n: i128) -> String {
    if n >= 1_000_000 {
        format!("{}M", scaled(n as f64 / 1_000_000.0))
    } else if n >= 1_000 {
        format!("{}k", scaled(n as f64 / 1_000.0))
    } else {
        n.to_string()
    }
}

fn scaled(value: f64) -> String {
    format!("{value:.1}")
        .trim_end_matches('0')
        .trim_end_matches('.')
        .to_string()
}

/// Python's `isinstance(x, int)`: JSON ints, and bools (a subclass of int).
fn as_py_int(value: &Value) -> Option<i128> {
    match value {
        Value::Int(digits) => digits.parse().ok(),
        Value::Bool(flag) => Some(i128::from(*flag)),
        _ => None,
    }
}

/// `window.get(first) or window.get(second)`: the first truthy value, if any.
fn first_truthy<'v>(window: &'v Value, first: &str, second: &str) -> Option<&'v Value> {
    let candidate = window.get(first).filter(|value| value.truthy());
    candidate.or_else(|| window.get(second).filter(|value| value.truthy()))
}

fn from_context_window(payload: &Value) -> Option<(i128, i128)> {
    let window = payload.get("context_window")?;
    if !matches!(window, Value::Dict(_)) {
        return None;
    }
    let size = first_truthy(window, "context_window_size", "max_tokens")?;
    let used = first_truthy(window, "total_input_tokens", "used_tokens")?;
    let size = as_py_int(size)?;
    let used = as_py_int(used)?;
    if size <= 0 {
        return None;
    }
    Some((used, size))
}

/// Tokens in the last assistant message: input + cache reads + cache writes.
/// A line that is not JSON, or an entry without an assistant usage, is
/// skipped; a usage value that is not an int counts as 0 (fail-open).
fn from_transcript(path: &str) -> Option<(i128, i128)> {
    let text = String::from_utf8_lossy(&std::fs::read(path).ok()?).into_owned();
    for line in text.lines().rev() {
        let Ok(entry) = parse(line) else {
            continue;
        };
        let Some(message) = entry.get("message") else {
            continue;
        };
        if !matches!(message, Value::Dict(_)) {
            continue;
        }
        if message.get("role") != Some(&Value::Str("assistant".to_string())) {
            continue;
        }
        let Some(usage) = message.get("usage") else {
            continue;
        };
        if !matches!(usage, Value::Dict(_)) {
            continue;
        }
        let used: i128 = [
            "input_tokens",
            "cache_read_input_tokens",
            "cache_creation_input_tokens",
        ]
        .iter()
        .filter_map(|key| usage.get(key).and_then(as_py_int))
        .sum();
        if used != 0 {
            return Some((used, 0));
        }
    }
    None
}

fn run() {
    let mut input = Vec::new();
    if io::stdin().read_to_end(&mut input).is_err() {
        return;
    }
    let Ok(payload) = parse(&String::from_utf8_lossy(&input)) else {
        return;
    };
    if !matches!(payload, Value::Dict(_)) {
        return;
    }
    let mut found = from_context_window(&payload);
    if found.is_none() {
        if let Some(Value::Str(transcript)) = payload.get("transcript_path") {
            if std::fs::metadata(transcript).is_ok_and(|meta| meta.is_file()) {
                found = from_transcript(transcript);
            }
        }
    }
    let Some((used, size)) = found else {
        return;
    };
    let line = if size != 0 {
        format!(
            "ctx {}% · {}/{}",
            used.saturating_mul(100).div_euclid(size),
            human(used),
            human(size)
        )
    } else {
        format!("ctx {}", human(used))
    };
    let _ = io::stdout().write_all(line.as_bytes());
    let _ = io::stdout().write_all(b"\n");
}

fn main() {
    guard(HOOK, run);
}

#[cfg(test)]
mod tests {
    use super::{from_context_window, human};
    use ctx_guard_common::pyjson::parse;

    #[test]
    fn human_scales_like_python() {
        assert_eq!(human(42), "42");
        assert_eq!(human(999), "999");
        assert_eq!(human(1_000), "1k");
        assert_eq!(human(84_000), "84k");
        assert_eq!(human(1_500), "1.5k");
        assert_eq!(human(1_250), "1.2k");
        assert_eq!(human(1_000_000), "1M");
        assert_eq!(human(2_500_000), "2.5M");
        assert_eq!(human(1_234_567), "1.2M");
    }

    #[test]
    fn context_window_prefers_supplied_figures() {
        let payload = parse(
            r#"{"context_window": {"context_window_size": 200000, "total_input_tokens": 84000}}"#,
        )
        .expect("valid JSON");
        assert_eq!(from_context_window(&payload), Some((84_000, 200_000)));
    }

    #[test]
    fn context_window_falls_back_to_max_tokens_and_used_tokens() {
        let payload = parse(r#"{"context_window": {"max_tokens": 100000, "used_tokens": 5000}}"#)
            .expect("valid JSON");
        assert_eq!(from_context_window(&payload), Some((5_000, 100_000)));
    }

    #[test]
    fn context_window_rejects_zero_size_and_non_ints() {
        let zero =
            parse(r#"{"context_window": {"context_window_size": 0, "total_input_tokens": 1}}"#)
                .expect("valid JSON");
        assert_eq!(from_context_window(&zero), None);
        let text = parse(
            r#"{"context_window": {"context_window_size": "200000", "total_input_tokens": 1}}"#,
        )
        .expect("valid JSON");
        assert_eq!(from_context_window(&text), None);
    }
}
