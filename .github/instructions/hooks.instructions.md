---
applyTo: "hooks/**"
---

# Hooks (`hooks/`)

Each file here is a standalone script Claude Code runs as a hook event. It
reads one JSON payload on stdin and writes one JSON object on stdout.

- Never crash the session: parse stdin defensively, fail open (echo the
  payload back unchanged) on bad input, and log to the context-guard log
  instead of printing errors to stdout.
- Python files use the standard library only — no third-party imports.
- Keep behavior identical to the Rust twin in `rust/`; `tests/test_rust_parity_*`
  checks this. Change both, and add/extend the parity test in the same change.
  `ctx-statusline` is the one exception: it is Python-only (no compiled
  binary, and `merge_statusline` skips it when there is no Python), so it
  has no twin and no parity test.
- The canonical list of hook files is `scripts/hooks.list` (kept in sync with
  `Formula/context-guard.rb` by `tests/test_hook_list.py`). Adding or removing
  a hook means updating `hooks.list`, the formula, and the installer scripts.
- On Windows there is no exec bit: the installed `.exe` binaries in
  `~/.claude/scripts/bin/` are what actually run, and `settings.json` hook
  commands guard on `[ -x ... ]` under Git Bash. Keep the Python and Rust
  versions treating backslash and forward-slash paths the same.
- If a change alters a budget, threshold, or log event, update the matching
  `docs/*.md` page and the corresponding test in the same change.
