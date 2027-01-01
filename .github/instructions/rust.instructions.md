---
applyTo: "rust/**"
---

# Rust workspace (`rust/`)

- Workspace root is `Cargo.toml` at the repo root: edition 2021, MSRV 1.89.
  `desktop/src-tauri` is excluded from the workspace.
- Each crate under `rust/` is the compiled twin of a `hooks/` script (plus
  `ctx-guard-common` shared code, the `recall-core` library the `recall`
  crate builds on, and the `ctx-guard-cli` / `ctx-guard-settings` /
  `ctx-guard-dashboard` tools). `ctx-statusline` is the one hook with no
  twin: it is Python-only. Keep behavior identical to the `hooks/`
  version — `tests/test_rust_parity_*` checks this. Change both.
- Workspace lints come from `clippy.toml`; keep `cargo fmt` clean.
- Build the hooks first (`cargo build --release`) before running the Python
  parity tests, so they run against fresh binaries.
- On Windows use the MSVC toolchain: the gnu toolchain's build scripts crash
  on this machine (`STATUS_ENTRYPOINT_NOT_FOUND`).
- Run `cargo test --release --quiet` (CI also runs `--workspace`),
  `cargo fmt --all -- --check`, and
  `cargo clippy --workspace --all-targets -- -D warnings`.
