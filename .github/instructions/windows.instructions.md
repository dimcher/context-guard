---
applyTo: "install.ps1,install.sh,scripts/*windows*,scripts/package-prebuilt-windows.sh,scripts/package-tray-windows.sh,.github/workflows/windows-probe.yml"
---

# Windows install and packaging

- `expanduser("~")` reads `USERPROFILE`, not `HOME` — set both when
  isolating a home directory (see `tests/isolated_home.py`).
- There is no exec bit: installed hooks are `.exe` binaries in
  `~/.claude/scripts/bin/`, and `settings.json` hook commands guard on
  `[ -x ... ]` under Git Bash.
- `python3` is a WindowsApps stub — use the `py` launcher (`py -3.15`) or
  `python`. The suite needs Python 3.10+.
- The gnu Rust toolchain's build scripts crash on this machine
  (`STATUS_ENTRYPOINT_NOT_FOUND`) — use the MSVC toolchain.
- MSYS prepends its own `PATH`; prefer PowerShell for process-list work
  (see `scripts/windows-user-path.ps1`).
- `.gitattributes` forces `eol=lf`; keep it.
- The Windows probe workflow (`.github/workflows/windows-probe.yml`) runs
  `install.ps1` from PowerShell 5.1, pwsh, and cmd, including an odd profile
  path (`C:\probe\Jöhn Smith`) — keep paths quoted and UTF-8 output intact.
