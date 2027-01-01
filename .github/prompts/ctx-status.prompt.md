---
mode: agent
description: Report the live context-guard state on this machine (context size, hook health, version)
---

Run the installed context-guard tools and report what they say, without
changing anything. On Windows the binaries are `.exe` files
(`ctx-guard-cli.exe`, `ctx-status.exe`).

1. Run `~/.claude/scripts/bin/ctx-guard-cli status` — it feeds the
   `/ctx-status` payload to the hook itself, so it reports without any
   input. If `ctx-guard-cli` is missing, pipe the payload into the hook
   directly instead: `printf '{"prompt": "/ctx-status"}' | ~/.claude/scripts/bin/ctx-status`
   (a bare `ctx-status` with no stdin prints nothing).
2. Summarize: context size in tokens, hook health, version, and any warning
   about the window filling up. If a tool is missing or exits non-zero,
   say so plainly and suggest reinstalling with `install.ps1` / `install.sh`.

Do not edit files, do not run `gh pr merge`, and do not change settings.
This is a read-only status check.
