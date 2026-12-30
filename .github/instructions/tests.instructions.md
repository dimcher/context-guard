---
applyTo: "tests/**"
---

# Tests (`tests/`)

- Python `unittest` suite, stdlib only. Run with `scripts/run-tests.py`
  (fast set) or `scripts/run-tests.py --all` (every module, one process each).
  Build the Rust hooks first (`cargo build --release`) so parity tests run
  against fresh binaries.
- Tests run with a temp `HOME`. On Windows `expanduser("~")` reads
  `USERPROFILE`, not `HOME` — `tests/isolated_home.py` sets both. Never
  isolate only `HOME`; a test that passes on Linux can fail locally.
- `python3` is a WindowsApps stub on this machine; use the `py` launcher
  (`py -3.15`) or `python`. The suite needs Python 3.10+.
- Every env var documented in `docs/configuration.md` must have a behaviour
  entry in `tests/test_shared_hook_rules.py` (`ENV_CHANGES`); the test fails
  otherwise. Add the entry in the same change that documents the variable.
- `tests/test_hook_list.py` keeps `scripts/hooks.list` and
  `Formula/context-guard.rb` in sync — update both when adding a hook.
- `tests/test_rust_parity_*` checks the `hooks/` script and its Rust twin
  behave identically. Change both sides in the same commit.
