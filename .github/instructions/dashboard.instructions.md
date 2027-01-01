---
applyTo: "dashboard/**"
---

# Dashboard (`dashboard/`)

- npm app, dependabot-managed. Do not commit `dashboard/node_modules/`
  (gitignored).
- The dashboard is a TypeScript npm app (`dashboard/src/*.ts`, built with
  `vp build` into `dashboard/dist/main.js`). It is served by
  `dashboard/server.py` (Python) and by the Rust twin `rust/ctx-guard-dashboard`;
  keep the two servers in sync. `health-dashboard` is a separate hook, not
  part of the dashboard build.
- Run the dashboard tests via `scripts/run-tests.py` (fast set) or
  `scripts/run-tests.py --all` — `tests/test_dashboard*.py` covers install,
  restart, and control behaviour.
