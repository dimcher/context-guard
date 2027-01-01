use recall_core::db::{connected, usable_tokenizer};
use recall_core::error::RecallError;
use recall_core::search::query;
use recall_core::text::{format_snippets, Hit};
use serde_json::json;

use crate::settings::Config;
use crate::state::{int, State};
use crate::{log_event, Event};

fn window_open(state: &State, prompts: i64) -> bool {
    state.since_compact().is_some_and(|since| since < prompts)
}

/// Past-reference cues for `recall_smart`: words that reach back into compacted
/// history, plus a quoted term, a file path or an error string.
fn smart_cue(prompt: &str) -> bool {
    let lower = prompt.to_lowercase();
    const WORDS: &[&str] = &[
        "remember",
        "earlier",
        "before",
        "last time",
        "previously",
        "previous",
        "beforehand",
        "again",
        "as before",
        "did we",
        "what did we",
        "last session",
        "previous session",
        "after the compact",
        "before the compact",
    ];
    if WORDS.iter().any(|word| lower.contains(word)) {
        return true;
    }
    if lower.contains("we fixed")
        || lower.contains("we discussed")
        || lower.contains("we decided")
        || lower.contains("we tried")
        || lower.contains("we changed")
        || lower.contains("we used")
        || lower.contains("we looked")
        || lower.contains("we found")
    {
        return true;
    }
    if prompt.contains('`') && prompt.matches('`').count() >= 2 {
        return true;
    }
    // A file path or an error string: a dotted extension or an ALL_CAPS token.
    prompt.split_whitespace().any(|token| {
        let clean = token.trim_matches(|c: char| c.is_ascii_punctuation());
        clean.contains('.')
            && clean.rsplit('.').next().is_some_and(|ext| {
                !ext.is_empty() && ext.len() <= 5 && ext.chars().all(|c| c.is_ascii_alphanumeric())
            })
            || clean.len() >= 4
                && clean
                    .chars()
                    .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_')
    })
}

fn run_query(
    event: &Event,
    prompt: &str,
    config: &Config,
    project: Option<&str>,
) -> Result<Vec<Hit>, RecallError> {
    let tokenizer = usable_tokenizer(Some(&config.tokenizer));
    connected(Some(tokenizer), |conn| {
        query(
            conn,
            &event.session_id,
            prompt,
            config.max_snippets,
            project,
        )
    })
}

fn lookup(event: &Event, prompt: &str, config: &Config, project: Option<&str>) -> Option<Vec<Hit>> {
    match run_query(event, prompt, config, project) {
        Ok(hits) => Some(hits),
        Err(error) => {
            let detail = json!({
                "session_id": event.session_id,
                "stage": "lookup",
                "error": error.class_name(),
            });
            log_event("recall_error", detail);
            None
        }
    }
}

fn rounded_score(score: f64) -> f64 {
    format!("{score:.6}").parse().unwrap_or(score)
}

fn log_injection(event: &Event, hits: &[Hit], text: &str) {
    let excerpts: Vec<serde_json::Value> = hits
        .iter()
        .map(|hit| json!({"chunk": hit.rowid, "terms": hit.matched}))
        .collect();
    let detail = json!({
        "session_id": event.session_id,
        "snippets": hits.len(),
        "chars": text.chars().count(),
        "top_score": rounded_score(hits[0].score),
        "excerpts": excerpts,
    });
    log_event("recall_inject", detail);
}

fn injection_for(
    event: &Event,
    prompt: &str,
    config: &Config,
    project: Option<&str>,
) -> Option<String> {
    let hits = lookup(event, prompt, config, project)?;
    let text = if hits.is_empty() {
        String::new()
    } else {
        format_snippets(&hits, config.max_chars, Some(&event.session_id))
    };
    if text.is_empty() {
        log_event("recall_miss", json!({"session_id": event.session_id}));
        return None;
    }
    log_injection(event, &hits, &text);
    Some(text)
}

fn count_prompt(state: &mut State) {
    if state.has_pending() {
        return;
    }
    let counted = state.int_field("since_compact") + 1;
    state.set("since_compact", int(counted));
}

fn scope_project(state: &State, config: &Config) -> Option<String> {
    if !config.project_scope {
        return None;
    }
    Some(state.project()).filter(|name| !name.is_empty())
}

pub fn window_is_open(state: &State, config: &Config) -> bool {
    window_open(state, config.prompts)
}

/// Run the lookup when the window is open; the state comes back with this prompt counted.
pub fn lookup_in_window(
    event: &Event,
    mut state: State,
    config: &Config,
) -> (Option<String>, State) {
    let Some(prompt) = event.prompt.as_deref() else {
        return (None, state);
    };
    if !window_open(&state, config.prompts) {
        return (None, state);
    }
    if config.smart && !smart_cue(prompt) {
        count_prompt(&mut state);
        return (None, state);
    }
    let project = scope_project(&state, config);
    let text = injection_for(event, prompt, config, project.as_deref());
    count_prompt(&mut state);
    (text, state)
}
