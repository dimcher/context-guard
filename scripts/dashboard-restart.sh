#!/usr/bin/env bash
DASHBOARD_PORT=${DASHBOARD_PORT:-8765}
DASHBOARD_WAS_RUNNING=false
DASHBOARD_LEFT_STOPPED=false

dashboard_stop_marker() {
    echo "$HOME/.claude/context-guard/dashboard-stopped"
}

dashboard_stopped_on_purpose() {
    [ -e "$(dashboard_stop_marker)" ]
}

dashboard_on_windows() {
    [ "$(uname -s 2>/dev/null)" = "Windows_NT" ] || [ -n "${MSYSTEM:-}" ]
}

# The pid on the first netstat -ano row that listens on the port; a listening row
# has no remote peer (:0), which holds in every Windows language.
dashboard_netstat_pid() {
    netstat -ano -p TCP 2>/dev/null |
        awk -v s=":$1" 'toupper($1) ~ /^TCP/ && $2 ~ s"$" && $3 ~ /:0$/ { print $NF; exit }'
}

dashboard_listener_pid() {
    if dashboard_on_windows; then
        dashboard_netstat_pid "$1"
        return 0
    fi
    command -v lsof >/dev/null 2>&1 || return 1
    lsof -nP "-iTCP:$1" -sTCP:LISTEN -t 2>/dev/null | head -n 1
}

dashboard_process_command() {
    if dashboard_on_windows; then
        # UTF-8 output: PowerShell's default UTF-16LE would mangle non-ASCII
        # home names (ü, ...) into bytes bash cannot match against $HOME.
        powershell -NoProfile -NonInteractive -Command \
            "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; (Get-CimInstance Win32_Process -Filter 'ProcessId=$1').CommandLine" 2>/dev/null
        return 0
    fi
    ps -p "$1" -o command= 2>/dev/null
}

dashboard_process_cwd() {
    if dashboard_on_windows; then
        # No lsof on Windows: read the PEB's ProcessParameters CurrentDirectory.
        # NtReadVirtualMemory + ReadInt64: the PEB/params pointers are 64-bit,
        # and ReadProcessMemory on a 32-bit target returned ERROR_PARTIAL_COPY.
        CTX_GUARD_CWD_PID="$1" powershell -NoProfile -NonInteractive -Command '
            Add-Type -TypeDefinition @"
            using System;
            using System.Runtime.InteropServices;
            public class P {
              [DllImport("ntdll.dll")] public static extern int NtQueryInformationProcess(IntPtr h, int cls, IntPtr info, int len, out int ret);
              [DllImport("ntdll.dll")] public static extern int NtReadVirtualMemory(IntPtr h, IntPtr addr, IntPtr buf, int size, out int read);
              [DllImport("kernel32.dll", SetLastError=true)] public static extern IntPtr OpenProcess(int access, bool inherit, int pid);
            }
"@
            $h = [P]::OpenProcess(0x1FFFFF, $false, [int]$env:CTX_GUARD_CWD_PID)
            if ($h -eq [IntPtr]::Zero) { exit 1 }
            $buf = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(48)
            $ret = 0
            [void][P]::NtQueryInformationProcess($h, 0, $buf, 48, [ref]$ret)
            $peb = [System.IntPtr]([System.Runtime.InteropServices.Marshal]::ReadInt64([System.IntPtr]::Add($buf, 0x08)))
            $tmp = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(8)
            $read = 0
            [void][P]::NtReadVirtualMemory($h, [System.IntPtr]::Add($peb, 0x20), $tmp, 8, [ref]$read)
            $pp = [System.Runtime.InteropServices.Marshal]::ReadInt64($tmp)
            $tmp2 = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(256)
            $read2 = 0
            [void][P]::NtReadVirtualMemory($h, [System.IntPtr]$pp, $tmp2, 256, [ref]$read2)
            if ($read2 -ge 0x80) {
              $len = [System.Runtime.InteropServices.Marshal]::ReadInt16([System.IntPtr]::Add($tmp2, 0x38))
              $ptr = [System.Runtime.InteropServices.Marshal]::ReadInt64([System.IntPtr]::Add($tmp2, 0x40))
              if ($len -gt 0 -and $ptr -ne 0) {
                $buf2 = [System.Runtime.InteropServices.Marshal]::AllocHGlobal($len)
                $read3 = 0
                [void][P]::NtReadVirtualMemory($h, [System.IntPtr]$ptr, $buf2, $len, [ref]$read3)
                [System.Runtime.InteropServices.Marshal]::PtrToStringUni($buf2, $len / 2)
                [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buf2)
              }
            }
            [System.Runtime.InteropServices.Marshal]::FreeHGlobal($tmp2)
            [System.Runtime.InteropServices.Marshal]::FreeHGlobal($tmp)
            [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
        ' 2>/dev/null
        return 0
    fi
    command -v lsof >/dev/null 2>&1 || return 0
    lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1
}

# Lower-case with builtins only: ${w,,} needs bash 4, but macOS ships bash 3.2.
dashboard_lower() {
    local s=$1 out="" i c prefix
    local upper='ABCDEFGHIJKLMNOPQRSTUVWXYZ'
    local lower='abcdefghijklmnopqrstuvwxyz'
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case $upper in
            *"$c"*)
                prefix=${upper%%"$c"*}
                out+=${lower:${#prefix}:1}
                ;;
            *) out+=$c ;;
        esac
    done
    printf '%s' "$out"
}

# A command word as a lower-case path with / separators and no .exe suffix, so
# Windows backslash paths read like the POSIX ones.
dashboard_path_word() {
    # Builtins only: this runs once per candidate word, so a tr subprocess
    # per call made a long command line take minutes on Windows.
    local w=${1//\\//}
    w=${w#?:}  # drop a Windows drive letter: C:/x and /x are the same file here
    w=$(dashboard_lower "$w")
    w=${w%.exe}
    printf '%s' "$w"
}

dashboard_install_root() {
    # Cached: dashboard_command_is_ours asks for it once per command word,
    # and re-running cygpath per word made a 300-word command line take
    # minutes on Windows. Keyed on $HOME so a changed HOME never reads stale.
    if [ "${CTX_GUARD_INSTALL_ROOT_HOME:-}" = "$HOME" ] && [ -n "${CTX_GUARD_INSTALL_ROOT_CACHE:-}" ]; then
        printf '%s' "$CTX_GUARD_INSTALL_ROOT_CACHE"
        return 0
    fi
    local root="$HOME/.claude/scripts"
    if dashboard_on_windows && command -v cygpath >/dev/null 2>&1; then
        root=$(cygpath -m "$root")
    fi
    CTX_GUARD_INSTALL_ROOT_HOME=$HOME
    CTX_GUARD_INSTALL_ROOT_CACHE=$root
    printf '%s' "$root"
}

# This install's folder as lower-case path words, once as written and once with symlinks
# resolved, one per line. Only servers under it belong to this HOME.
# Cached in a global: dashboard_command_is_ours asks for it once per command
# word, and re-running cygpath/pwd -P per word made a 300-word command line
# take minutes on Windows. Keyed on $HOME so a changed HOME never reads stale.
dashboard_install_roots() {
    if [ "${CTX_GUARD_INSTALL_ROOTS_HOME:-}" = "$HOME" ] && [ -n "${CTX_GUARD_INSTALL_ROOTS_CACHE:-}" ]; then
        printf '%s' "$CTX_GUARD_INSTALL_ROOTS_CACHE"
        return 0
    fi
    local root real out
    root=$(dashboard_install_root)
    out=$(dashboard_path_word "${root%/}")
    out="$out"$'\n'
    real=$(cd "$root" 2>/dev/null && pwd -P) || { CTX_GUARD_INSTALL_ROOTS_HOME=$HOME; CTX_GUARD_INSTALL_ROOTS_CACHE=$out; printf '%s' "$out"; return 0; }
    if [ "$real" != "$root" ]; then
        out="$out$(dashboard_path_word "${real%/}")"$'\n'
    fi
    CTX_GUARD_INSTALL_ROOTS_HOME=$HOME
    CTX_GUARD_INSTALL_ROOTS_CACHE=$out
    printf '%s' "$out"
}

dashboard_resolved_path() {
    case "$1" in
        /*) ;;
        *) return 1 ;;
    esac
    if command -v realpath >/dev/null 2>&1; then
        realpath "$1" 2>/dev/null
    else
        readlink -f "$1" 2>/dev/null
    fi
}

# The command word as a path word, then its symlink-resolved form when it has one.
dashboard_word_forms() {
    local resolved
    dashboard_path_word "$1"
    echo
    resolved=$(dashboard_resolved_path "$1") || return 0
    [ -n "$resolved" ] || return 0
    dashboard_path_word "$resolved"
    echo
}

dashboard_form_under_roots() {
    local form=$1 root
    # Populate the cache in this shell once; process substitution would
    # lose the assignment, so read the cached global instead.
    if [ "${CTX_GUARD_INSTALL_ROOTS_HOME:-}" != "$HOME" ] || [ -z "${CTX_GUARD_INSTALL_ROOTS_CACHE:-}" ]; then
        dashboard_install_roots >/dev/null
    fi
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        case "$form" in "$root"/*) return 0 ;; esac
    done <<EOF
$CTX_GUARD_INSTALL_ROOTS_CACHE
EOF
    return 1
}

dashboard_word_under_install() {
    local form
    while IFS= read -r form; do
        [ -n "$form" ] || continue
        dashboard_form_under_roots "$form" && return 0
    done < <(dashboard_word_forms "$1")
    return 1
}

dashboard_word_is_compiled() {
    # Inline the path-word spelling: a $(dashboard_path_word) subshell per
    # word cost ~24ms each on Windows, so a 300-word command line took minutes.
    local w=${1//\\//}
    w=${w#?:}  # drop a Windows drive letter: C:/x and /x are the same file here
    w=$(dashboard_lower "$w")
    w=${w%.exe}
    case "$w" in
        */ctx-guard-dashboard) dashboard_word_under_install "$1" ;;
        *) return 1 ;;
    esac
}

dashboard_word_is_python() {
    local w=${1//\\//}
    w=${w#?:}
    w=$(dashboard_lower "$w")
    w=${w%.exe}
    case "$w" in
        */dashboard/server.py) dashboard_word_under_install "$1" ;;
        *) return 1 ;;
    esac
}

dashboard_word_is_relative_script() {
    case "$1" in
        server.py | ./server.py) return 0 ;;
        *) return 1 ;;
    esac
}

dashboard_command_has_relative_script() {
    local word
    set -f
    for word in $1; do
        if dashboard_word_is_relative_script "$word"; then
            set +f
            return 0
        fi
    done
    set +f
    return 1
}

dashboard_cwd_is_install_dashboard() {
    local cwd root
    # The PEB CurrentDirectory ends in a backslash; strip both separators
    # before the path-word spelling, or the trailing one survives as /.
    cwd=$(dashboard_path_word "${1%/}")
    cwd=${cwd%/}
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        [ "$cwd" = "$root/dashboard" ] && return 0
    done < <(dashboard_install_roots)
    return 1
}

dashboard_word_starts_a_path() {
    case "$1" in
        /* | [A-Za-z]:*) return 0 ;;
    esac
    return 1
}

dashboard_path_candidates() {
    local IFS=' '
    local -a words
    local start end last candidate
    read -r -a words <<<"$1"
    [ "${#words[@]}" -gt 0 ] || return 0
    # Windows command lines quote paths with spaces; the quotes are not part of the path.
    words=("${words[@]//\"/}")
    printf '%s\n' "${words[@]}"
    for ((start = 0; start < ${#words[@]}; start++)); do
        dashboard_word_starts_a_path "${words[start]}" || continue
        last=$((start + 8))
        [ "$last" -le "${#words[@]}" ] || last=${#words[@]}
        for ((end = start + 1; end < last; end++)); do
            candidate="${words[*]:start:end-start+1}"
            [ -f "$candidate" ] && printf '%s\n' "$candidate"
        done
    done
    return 0
}

dashboard_command_is_ours() {
    local word cwd=${2:-}
    while IFS= read -r word; do
        if dashboard_word_is_compiled "$word" || dashboard_word_is_python "$word"; then
            return 0
        fi
    done < <(dashboard_path_candidates "$1")
    dashboard_command_has_relative_script "$1" || return 1
    dashboard_cwd_is_install_dashboard "$cwd"
}

dashboard_pid_is_ours() {
    local pid=$1 command=$2 cwd=
    if dashboard_command_has_relative_script "$command"; then
        cwd=$(dashboard_process_cwd "$pid")
    fi
    dashboard_command_is_ours "$command" "$cwd"
}

dashboard_our_pid() {
    local pid command
    pid=$(dashboard_listener_pid "$1") || return 1
    [ -n "$pid" ] || return 1
    command=$(dashboard_process_command "$pid") || return 1
    dashboard_pid_is_ours "$pid" "$command" || return 1
    echo "$pid"
}

dashboard_pid_alive() {
    if dashboard_on_windows; then
        # MSYS_NO_PATHCONV keeps Git Bash from turning /NH into a path.
        MSYS_NO_PATHCONV=1 tasklist /NH /FO CSV /FI "PID eq $1" 2>/dev/null |
            grep -q "\"$1\"" && return 0
        return 1
    fi
    # A zombie still answers kill -0, so check its state too: a listener
    # started by the test process is its child until reaped.
    if [ -r "/proc/$1/stat" ]; then
        [ "$(sed -n 's/.*) \([A-Z]\).*/\1/p' "/proc/$1/stat" 2>/dev/null)" = "Z" ] && return 1
    else
        case "$(ps -o stat= -p "$1" 2>/dev/null)" in
            *Z*) return 1 ;;
        esac
    fi
    kill -0 "$1" 2>/dev/null
}

dashboard_wait_gone() {
    local waited=0
    while [ "$waited" -lt 50 ]; do
        dashboard_pid_alive "$1" || return 0
        sleep 0.1
        waited=$((waited + 1))
    done
    return 1
}

dashboard_stop_for_upgrade() {
    DASHBOARD_WAS_RUNNING=false
    DASHBOARD_LEFT_STOPPED=false
    if dashboard_stopped_on_purpose; then
        DASHBOARD_LEFT_STOPPED=true
        return 0
    fi
    local pid
    pid=$(dashboard_our_pid "$DASHBOARD_PORT") || return 0
    if dashboard_on_windows; then
        # A windowless console program ignores a polite taskkill, so there is no gentle form.
        MSYS_NO_PATHCONV=1 taskkill /PID "$pid" /T /F >/dev/null 2>&1 || true
    else
        kill -TERM "$pid" 2>/dev/null || true
    fi
    if dashboard_wait_gone "$pid"; then
        DASHBOARD_WAS_RUNNING=true
    else
        warn "dashboard server (pid $pid) did not stop; run 'ctx-guard dashboard restart' to load the new files"
    fi
}

idle_compact_command_is_worker() {
    # Compare in one spelling: Windows command lines use backslashes and a
    # drive letter, $HOME in bash is MSYS form (/tmp/...), so spell $HOME the
    # Windows way first, then lower-case both and use / separators.
    local cmd home
    cmd=${1//\\//}
    cmd=$(dashboard_lower "$cmd")
    if [ "${CTX_GUARD_IDLE_HOME:-}" != "$HOME" ] || [ -z "${CTX_GUARD_IDLE_HOME_WORD:-}" ]; then
        home=$HOME
        if command -v cygpath >/dev/null 2>&1; then
            home=$(cygpath -m "$HOME" 2>/dev/null) || home=$HOME
        fi
        home=${home//\\//}
        CTX_GUARD_IDLE_HOME=$HOME
        CTX_GUARD_IDLE_HOME_WORD=$(dashboard_lower "$home")
    fi
    home=$CTX_GUARD_IDLE_HOME_WORD
    case "$cmd" in
        "$home/.claude/scripts/"*/idle-compact" --worker "* | *" $home/.claude/scripts/"*/idle-compact" --worker "* | "$home/.claude/scripts/"*/idle-compact.exe" --worker "* | *" $home/.claude/scripts/"*/idle-compact.exe" --worker "*) return 0 ;;
        *) return 1 ;;
    esac
}

dashboard_stop_pid() {
    if dashboard_on_windows; then
        MSYS_NO_PATHCONV=1 taskkill /PID "$1" /T /F >/dev/null 2>&1 || true
    else
        kill -TERM "$1" 2>/dev/null || true
    fi
    dashboard_wait_gone "$1"
}

dashboard_stop_for_uninstall() {
    local pid
    pid=$(dashboard_our_pid "$DASHBOARD_PORT") || return 0
    dashboard_stop_pid "$pid" || warn "dashboard server (pid $pid) did not stop"
}

idle_compact_worker_pids() {
    if dashboard_on_windows; then
        # ps lists MSYS pids, which taskkill cannot use; ask Windows instead.
        powershell -NoProfile -NonInteractive -Command '
            [Console]::OutputEncoding=[System.Text.Encoding]::UTF8
            Get-CimInstance Win32_Process | ForEach-Object { "$($_.ProcessId)`t$($_.CommandLine)" }
        ' 2>/dev/null | while IFS=$'\t' read -r pid command; do
            if idle_compact_command_is_worker "$command"; then
                echo "$pid"
            fi
        done
        return 0
    fi
    ps -axo pid=,command= 2>/dev/null | while read -r pid command; do
        if idle_compact_command_is_worker "$command"; then
            echo "$pid"
        fi
    done
}

idle_compact_stop_workers() {
    local pid
    for pid in $(idle_compact_worker_pids); do
        dashboard_stop_pid "$pid" || warn "idle-compact worker (pid $pid) did not stop"
    done
}

dashboard_log_file() {
    echo "$HOME/.claude/context-guard/dashboard.log"
}

dashboard_spawn_detached() {
    local log
    log=$(dashboard_log_file)
    mkdir -p "$(dirname "$log")"
    ( nohup "$@" </dev/null >>"$log" 2>&1 & )
}

dashboard_wait_answers() {
    local waited=0
    while [ "$waited" -lt 50 ]; do
        dashboard_listener_pid "$DASHBOARD_PORT" >/dev/null && return 0
        sleep 0.2
        waited=$((waited + 1))
    done
    return 1
}

dashboard_developer_tools_missing() {
    command -v xcode-select >/dev/null 2>&1 || return 1
    local dir
    dir=$(xcode-select -p 2>/dev/null) || return 0
    [ -d "$dir" ] || return 0
    return 1
}

dashboard_real_python() {
    local py
    py=$(command -v "${PYTHON:-python3}") || return 1
    # The Windows Store alias is a 0-byte reparse point, not a real interpreter.
    if [ ! -s "$py" ] && [ "${PYTHON:-python3}" = python3 ]; then
        py=$(command -v python) || return 1
        [ -s "$py" ] || return 1
    fi
    if [ "$(dashboard_path_word "$py")" = "$(dashboard_path_word "${CTX_GUARD_MACOS_PYTHON_STUB:-/usr/bin/python3}")" ] && dashboard_developer_tools_missing; then
        return 1
    fi
    echo "$py"
}

dashboard_try_start() {
    local dir="$HOME/.claude/scripts/dashboard" py
    if [ "$1" = compiled ]; then
        dashboard_spawn_detached "$HOME/.claude/scripts/bin/ctx-guard-dashboard" --dir "$dir" --port "$DASHBOARD_PORT"
    else
        py=$(dashboard_real_python) || return 1
        dashboard_spawn_detached "$py" "$dir/server.py" --port "$DASHBOARD_PORT"
    fi
    dashboard_wait_answers
}

dashboard_start_in_background() {
    if [ -x "$HOME/.claude/scripts/bin/ctx-guard-dashboard" ] && dashboard_try_start compiled; then
        ok "dashboard server: restarted with the new files"
    elif [ -f "$HOME/.claude/scripts/dashboard/server.py" ] && dashboard_try_start python; then
        ok "dashboard server: restarted with the new files"
    else
        warn "dashboard server: stopped the old copy; run 'ctx-guard dashboard start' to start the new one"
    fi
}

dashboard_finish_restart() {
    if $DASHBOARD_LEFT_STOPPED; then
        ok "dashboard server: left stopped, as you stopped it ('ctx-guard dashboard start' starts it)"
        return 0
    fi
    if [ "$1" = true ] && ! $DASHBOARD_WAS_RUNNING; then
        # Fresh install: nothing was running, so the tray's wake loop would wait for a
        # session before starting the server. Start it now; the tray reuses it when
        # a session opens, and it keeps answering if none does.
        dashboard_start_in_background
        return 0
    fi
    $DASHBOARD_WAS_RUNNING || return 0
    if [ "$1" = true ]; then
        ok "dashboard server: stopped the old copy; the tray app starts the new one"
    else
        dashboard_start_in_background
    fi
}
