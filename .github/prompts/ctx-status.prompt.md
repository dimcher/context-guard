---
mode: agent
description: Report the live context-guard state on this machine (context size, hook health, version)
---

Run the installed context-guard tools and report what they say, without
changing anything:

1. Run `~/.claude/scripts/bin/ctx-status` (fall back to
   `~/.claude/scripts/bin/ctx-guard-cli status` if `ctx-status` is missing).
2. Run `~/.claude/scripts/bin/ctx-guard-cli status` as well if step 1 used
   `ctx-status`.
3. Summarize: context size in tokens, hook health, version, and any warning
   about the window filling up. If a tool is missing or exits non-zero,
   say so plainly and suggest reinstalling with `install.ps1` / `install.sh`.

Do not edit files, do not run `gh pr merge`, and do not change settings.
This is a read-only status check.
