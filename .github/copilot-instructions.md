# Copilot instructions for context-guard

Smart auto-compaction hooks for Claude Code that keep context windows small
without harming active sessions. They cap big tool output before it enters
context, warn when the window is filling up, and compact when idle and safe.

The hooks are Claude Code hook events, so they only fire inside Claude Code.
Copilot gets the same guidance from this file (repo-wide) and from
`.github/instructions/*.instructions.md` (path-specific, applied by glob).
`AGENTS.md` at the root carries the same rules for the Copilot CLI.

## Layout

- `hooks/` — the hooks Claude Code runs. Each is a standalone script reading
  a JSON payload on stdin and writing JSON on stdout. The canonical list is
  `scripts/hooks.list` (kept in sync with `Formula/context-guard.rb` by
  `tests/test_hook_list.py`):
  - hooks: `idle-compact`, `context-guard`, `context-guard-filter`, `ctxwarn`,
    `bash-budget`, `output-budget`, `calibrate-thresholds`, `health-dashboard`,
    `context-base`, `ctx-status`, `ctx-statusline`, `session-snapshot`, `recall`
  - shared Python modules: `ctx_guard_*.py` (stdlib only)
- `rust/` — Rust workspace (`Cargo.toml` at the root, edition 2021, MSRV 1.89)
  with the compiled twins of the hooks plus `ctx-guard-common` shared code,
  the `recall-core` library the `recall` crate builds on, and the
  `ctx-guard-cli` / `ctx-guard-settings` / `ctx-guard-dashboard` /
  `context-guard-config` tools. `ctx-statusline` is the one hook with
  no Rust twin (Python-only). `desktop/src-tauri` is excluded from the
  workspace.
- `bin/` — helper scripts (`shrink`, `claude-roomy`, `ctx-guard`, `ctx-guard-no-python`).
- `scripts/` — install/update helpers, `scripts/run-tests.py`, and the
  `hooks.list` / `rust-binaries.list` manifests.
- `tests/` — Python `unittest` suite; runs with a temp `HOME` (and
  `USERPROFILE` on Windows, see below).
- `dashboard/` — npm app (dependabot-managed).
- `docs/` — per-feature docs; `docs/development.md` is the source of truth for
  testing, versioning and releasing.

## Build and test

```bash
cargo build --release          # build the Rust hooks first
scripts/run-tests.py           # fast Python test set
scripts/run-tests.py --all      # every module, one process each
cargo test --release --quiet   # Rust tests (CI also runs --workspace)
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
```

CI (`.github/workflows/test.yml`) runs the above plus cross-platform builds
(Linux musl, Windows MSVC) and the auto-release workflow on pushes to
`master`. Do not skip the fast test set after touching a hook.

## Conventions

- Hooks must never crash the session: read stdin defensively, fail open
  (pass the payload through unchanged) on bad input, and log to the
  context-guard log instead of printing errors to stdout.
- Keep hook behavior identical between the `hooks/` script and its Rust
  twin in `rust/` — `tests/test_rust_parity_*` checks this. Change both.
- Python: stdlib only in `hooks/` and `tests/`; no third-party imports.
- Rust: workspace lints via `clippy.toml`; keep `cargo fmt` clean.
- Every env var documented in `docs/configuration.md` must have a behaviour
  entry in `tests/test_shared_hook_rules.py` (`ENV_CHANGES`); the test fails
  otherwise.
- Versioning is derived from the squash-merge title on `master`
  (`feat:` bumps the middle number, `fix:` the last digit, `feat!:` major;
  `docs:`/`ci:`/`test:`/`chore:`/`style:` release nothing). See
  `docs/development.md#versioning`. Never push directly to `main`/`master`
  or merge PRs — work on a feature branch and open a PR. The user merges
  PRs manually; never run `gh pr merge` or enable auto-merge without asking.
- Add a `CHANGELOG.md` `[Unreleased]` entry for user-visible changes.

## Windows

- `expanduser("~")` reads `USERPROFILE`, not `HOME` — tests that isolate only
  `HOME` fail locally. `tests/isolated_home.py` sets both; keep it that way.
- There is no exec bit: hooks run through the installed `.exe` binaries in
  `~/.claude/scripts/bin/`, and `settings.json` hook commands guard on
  `[ -x ... ]` under Git Bash.
- `python3` is a WindowsApps stub — use the `py` launcher (`py -3.15`) or
  `python` (3.9 on this machine; the suite needs 3.10+).
- The gnu Rust toolchain's build scripts crash on this machine
  (`STATUS_ENTRYPOINT_NOT_FOUND`) — use the MSVC toolchain.
- `.gitattributes` forces `eol=lf`; keep it. MSYS prepends its own `PATH`,
  so prefer PowerShell for process-list work (see `scripts/windows-user-path.ps1`).

## When editing

- Prefer the smallest change that fixes the behavior; match the surrounding
  style (plain, terse comments, no new abstractions for one-off code).
- If a change alters a budget, threshold, or log event, update the matching
  `docs/*.md` page and the corresponding test in the same change.
- Do not commit generated artifacts (`target/`, `__pycache__/`,
  `dashboard/node_modules/` are gitignored).
