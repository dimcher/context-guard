---
applyTo: "dashboard/**"
---

# Dashboard (`dashboard/`)

- npm app, dependabot-managed. Do not commit `dashboard/node_modules/`
  (gitignored).
- The dashboard is built from the Rust crates in `rust/` (`ctx-guard-dashboard`,
  `health-dashboard`); keep the dashboard and its Rust twin in sync.
- Run the dashboard tests via `scripts/run-tests.py` (fast set) or
  `scripts/run-tests.py --all` — `tests/test_dashboard*.py` covers install,
  restart, and control behaviour.
