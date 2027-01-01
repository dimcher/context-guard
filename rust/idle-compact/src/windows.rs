//! Windows send path: no tty/ps, so find the session's terminal window and type /compact into it.
use ctx_guard_common::home_path;
use serde_json::Value;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

fn powershell_exe() -> &'static str {
    if std::process::Command::new("powershell")
        .arg("--version")
        .output()
        .is_ok()
    {
        "powershell"
    } else {
        "pwsh"
    }
}

fn run_powershell(script: &str) -> Option<String> {
    let output = Command::new(powershell_exe())
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&output.stdout).into_owned())
}

pub fn windows_terminal_handle(pid: i64) -> Option<i64> {
    let script = format!(
        "$p = Get-CimInstance Win32_Process -Filter \"ProcessId={pid}\"; \
         while ($p) {{ \
         $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue; \
         if ($proc -and $proc.MainWindowHandle -ne 0) {{ $proc.MainWindowHandle; break }} \
         $p = Get-CimInstance Win32_Process -Filter \"ProcessId=$($p.ParentProcessId)\" \
         }}"
    );
    run_powershell(&script)?
        .lines()
        .find_map(|line| line.trim().parse::<i64>().ok())
}

pub fn windows_send_compact(handle: i64) -> bool {
    let script = format!(
        "Add-Type -Namespace W -Name L -MemberDefinition \
         '[DllImport(\"user32.dll\")] public static extern bool SetForegroundWindow(IntPtr h);'; \
         [W.L]::SetForegroundWindow([IntPtr]{handle}) | Out-Null; \
         Start-Sleep -Milliseconds 300; \
         Add-Type -AssemblyName System.Windows.Forms; \
         [System.Windows.Forms.SendKeys]::SendWait('/compact'); \
         [System.Windows.Forms.SendKeys]::SendWait('{{ENTER}}')"
    );
    run_powershell(&script).is_some()
}

fn read_session_file(path: &std::path::Path) -> Option<Value> {
    let text = String::from_utf8(fs::read(path).ok()?).ok()?;
    let value: Value = serde_json::from_str(&text).ok()?;
    value.is_object().then_some(value)
}

fn session_files(session_id: &str) -> Vec<Value> {
    let Ok(entries) = fs::read_dir(home_path(".claude/sessions")) else {
        return Vec::new();
    };
    entries
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| path.extension().is_some_and(|ext| ext == "json"))
        .filter_map(|path| read_session_file(&path))
        .filter(|data| {
            data.get("sessionId").and_then(Value::as_str) == Some(session_id)
                || data
                    .get("formerNames")
                    .and_then(Value::as_array)
                    .is_some_and(|entries| {
                        entries.iter().any(|entry| {
                            entry.get("sessionId").and_then(Value::as_str) == Some(session_id)
                        })
                    })
        })
        .collect()
}

fn started_at(data: &Value) -> f64 {
    data.get("startedAt").and_then(Value::as_f64).unwrap_or(0.0)
}

pub fn windows_session_pid(session_id: &str) -> Option<i64> {
    let files = session_files(session_id);
    if files.is_empty() {
        return None;
    }
    let current: Vec<&Value> = files
        .iter()
        .filter(|data| data.get("sessionId").and_then(Value::as_str) == Some(session_id))
        .collect();
    let pool: Vec<&Value> = if current.is_empty() {
        files.iter().collect()
    } else {
        current
    };
    pool.into_iter()
        .max_by(|a, b| {
            started_at(a)
                .partial_cmp(&started_at(b))
                .unwrap_or(std::cmp::Ordering::Equal)
        })
        .and_then(|data| data.get("pid").and_then(Value::as_i64))
        .filter(|pid| *pid > 1)
}

pub fn windows_compact_session(session_id: &str) -> String {
    let Some(pid) = windows_session_pid(session_id) else {
        return "no-terminal".to_string();
    };
    let Some(handle) = windows_terminal_handle(pid) else {
        crate::log::log(
            serde_json::json!({"result": "windows-no-handle", "session_id": session_id, "pid": pid}),
        );
        return "no-terminal".to_string();
    };
    if windows_send_compact(handle) {
        "sent".to_string()
    } else {
        "send-failed".to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn powershell_exe_is_a_known_name() {
        assert!(matches!(powershell_exe(), "powershell" | "pwsh"));
    }
}
