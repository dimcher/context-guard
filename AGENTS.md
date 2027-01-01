# context-guard — agent instructions

Smart auto-compaction hooks for Claude Code that keep context windows small
without harming active sessions. They cap big tool output before it enters
context, warn when the window is filling up, and compact when idle and safe.

The hooks are Claude Code hook events, so they only fire inside Claude Code.
Copilot gets the same guidance from `.github/copilot-instructions.md` (repo-wide)
and `.github/instructions/*.instructions.md` (path-specific, applied by glob).
This file carries the essentials for the Copilot CLI.

## Layout

- `hooks/` — the hooks Claude Code runs (canonical list: `scripts/hooks.list`).
  Each is a standalone script reading a JSON payload on stdin.
- `rust/` — Rust workspace (edition 2021, MSRV 1.89) with the compiled twins
  of the hooks plus `ctx-guard-common`. `desktop/src-tauri` is excluded.
- `bin/` — helper scripts (`shrink`, `claude-roomy`, `ctx-guard`,
  `ctx-guard-no-python`).
- `scripts/` — install/update helpers and `scripts/run-tests.py`.
- `tests/` — Python `unittest` suite; runs with a temp `HOME`.
- `dashboard/` — npm app (dependabot-managed).
- `docs/` — per-feature docs; `docs/development.md` is the source of truth
  for testing, versioning and releasing.

## Build and test

```bash
cargo build --release          # build the Rust hooks first
scripts/run-tests.py           # fast Python test set
scripts/run-tests.py --all    # every module, one process each
cargo test --release --quiet   # Rust tests (CI also runs --workspace)
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
```

## Rules

- Hooks must never crash the session: read stdin defensively, fail open
  (pass the payload through unchanged) on bad input, and log to the
  context-guard log instead of printing errors to stdout.
- Keep hook behavior identical between the `hooks/` script and its Rust
  twin in `rust/` — `tests/test_rust_parity_*` checks this. Change both.
- Python: stdlib only in `hooks/` and `tests/`; no third-party imports.
- Rust: workspace lints via `clippy.toml`; keep `cargo fmt` clean.
- Every env var documented in `docs/configuration.md` must have a behaviour
  entry in `tests/test_shared_hook_rules.py` (`ENV_CHANGES`).
- Versioning is derived from the squash-merge title on `master`
  (`feat:` bumps the middle number, `fix:` the last digit, `feat!:` major;
  `docs:`/`ci:`/`test:`/`chore:`/`style:` release nothing). Never push
  directly to `main`/`master` or merge PRs — work on a feature branch and
  open a PR. The user merges PRs manually; never run `gh pr merge` or enable
  auto-merge without asking.
- Add a `CHANGELOG.md` `[Unreleased]` entry for user-visible changes.
- Prefer the smallest change that fixes the behavior; match the surrounding
  style. If a change alters a budget, threshold, or log event, update the
  matching `docs/*.md` page and the corresponding test in the same change.
- Do not commit generated artifacts (`target/`, `__pycache__/`,
  `dashboard/node_modules/` are gitignored).

## Windows

- `expanduser("~")` reads `USERPROFILE`, not `HOME` — isolate both
  (`tests/isolated_home.py` does this).
- No exec bit: installed hooks are `.exe` binaries in `~/.claude/scripts/bin/`,
  guarded by `[ -x ... ]` under Git Bash.
- `python3` is a WindowsApps stub — use the `py` launcher (`py -3.15`).
- The gnu Rust toolchain's build scripts crash on this machine
  (`STATUS_ENTRYPOINT_NOT_FOUND`) — use the MSVC toolchain.
- `.gitattributes` forces `eol=lf`; keep it.
