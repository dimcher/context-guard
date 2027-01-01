"""The agent-facing docs must describe the repo as it is.

`.github/copilot-instructions.md`, `.github/instructions/*.instructions.md`,
`.github/prompts/ctx-status.prompt.md`, `AGENTS.md` and
`skills/ctxGuard/SKILL.md` are what Copilot and Claude read before acting.
Nothing else tested them, so they drifted: the prompt ran `ctx-status` with
no stdin (it prints nothing without a `/ctx-status` payload), the dashboard
instructions claimed the dashboard was built from Rust crates, and
`ctx-statusline` was the one hook with no Rust twin. These tests pin the
facts those files state.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COPILOT = ROOT / ".github" / "copilot-instructions.md"
AGENTS = ROOT / "AGENTS.md"
PROMPT = ROOT / ".github" / "prompts" / "ctx-status.prompt.md"
SKILL = ROOT / "skills" / "ctxGuard" / "SKILL.md"
HOOKS_LIST = ROOT / "scripts" / "hooks.list"
CARGO = ROOT / "Cargo.toml"


def read(path):
    return path.read_text(encoding="utf-8")


def listed_hooks():
    names = []
    for line in HOOKS_LIST.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            kind, name = line.split()
            if kind == "hook":
                names.append(name)
    return names


def workspace_members():
    match = re.search(r"members\s*=\s*\[(.*?)\]", CARGO.read_text(encoding="utf-8"), re.S)
    assert match, "Cargo.toml has no members list"
    return re.findall(r'"rust/([^"]+)"', match.group(1))


class TestCopilotInstructions(unittest.TestCase):
    def test_every_hook_is_named(self):
        text = read(COPILOT)
        for name in listed_hooks():
            with self.subTest(hook=name):
                assert name in text, f"{name} missing from copilot-instructions.md"

    def test_every_workspace_crate_is_named(self):
        text = read(COPILOT)
        for crate in workspace_members():
            with self.subTest(crate=crate):
                assert crate in text, f"{crate} missing from copilot-instructions.md"

    def test_statusline_has_a_twin(self):
        # Every hook has a Rust twin now; the docs must not claim an exception.
        assert "ctx-statusline" in read(COPILOT)
        assert "no Rust twin" not in read(COPILOT)
        assert "ctx-statusline" in (ROOT / "scripts" / "rust-binaries.list").read_text(
            encoding="utf-8"
        )


class TestAgentsLayout(unittest.TestCase):
    def test_every_bin_helper_is_named(self):
        text = read(AGENTS)
        for helper in sorted(p.name for p in (ROOT / "bin").iterdir() if p.is_file()):
            with self.subTest(helper=helper):
                assert helper in text, f"bin/{helper} missing from AGENTS.md"


class TestStatusPrompt(unittest.TestCase):
    def test_prompt_feeds_the_status_payload(self):
        # `ctx-status` prints nothing on empty stdin; it only reports when
        # fed {"prompt": "/ctx-status"}. `ctx-guard-cli status` synthesizes
        # that payload itself, so the prompt must use it (or pipe the JSON).
        text = read(PROMPT)
        assert "ctx-guard-cli status" in text
        assert '{"prompt": "/ctx-status"}' in text

    def test_prompt_mentions_the_windows_exe_suffix(self):
        assert ".exe" in read(PROMPT)


class TestPathInstructions(unittest.TestCase):
    def test_hooks_instructions_name_the_twin_rule(self):
        text = read(ROOT / ".github" / "instructions" / "hooks.instructions.md")
        assert "Rust twin" in text
        assert "no twin" not in text

    def test_rust_instructions_name_the_twin_rule(self):
        text = read(ROOT / ".github" / "instructions" / "rust.instructions.md")
        assert "Rust twin" in text or "compiled twin" in text
        assert "no twin" not in text

    def test_dashboard_instructions_name_the_real_servers(self):
        text = read(ROOT / ".github" / "instructions" / "dashboard.instructions.md")
        assert "dashboard/server.py" in text
        assert "ctx-guard-dashboard" in text
        assert "built from the Rust crates" not in text


class TestSkillDiscovery(unittest.TestCase):
    def test_skill_checks_the_compiled_bin_dir(self):
        text = read(SKILL)
        assert "scripts/bin" in text
        assert ".exe" in text


if __name__ == "__main__":
    unittest.main()
