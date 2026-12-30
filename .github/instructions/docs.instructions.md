---
applyTo: "docs/**"
---

# Docs (`docs/`)

- `docs/development.md` is the source of truth for testing, versioning and
  releasing. `docs/configuration.md` is the reference for every env var.
- If a change alters a budget, threshold, or log event, update the matching
  `docs/*.md` page and the corresponding test in the same change.
- Every env var added to `docs/configuration.md` must get a behaviour entry in
  `tests/test_shared_hook_rules.py` (`ENV_CHANGES`) — the test enforces it.
- Versioning is derived from the squash-merge title on `master`
  (`feat:` bumps the middle number, `fix:` the last digit, `feat!:` major;
  `docs:`/`ci:`/`test:`/`chore:`/`style:` release nothing). See
  `docs/development.md#versioning`.
