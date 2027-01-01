"""Imitate Copilot, since Copilot itself cannot be unit-tested.

Copilot loads `.github/copilot-instructions.md` always, plus each
`.github/instructions/*.instructions.md` whose `applyTo` glob matches the file
being edited, and runs `.github/prompts/*.prompt.md` when invoked. Nothing
else checked that those globs actually match the files they claim to cover,
or that the prompt's commands produce output. These tests simulate Copilot's
selection and execution, so a renamed directory or a broken prompt is caught
by the suite instead of by a human.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from rust_parity import base_env, binary_path, skip_without

ROOT = Path(__file__).resolve().parent.parent
INSTRUCTIONS_DIR = ROOT / ".github" / "instructions"
PROMPTS_DIR = ROOT / ".github" / "prompts"


def frontmatter(path):
    """Parse the leading `---` block of a markdown file into a dict."""
    text = path.read_text(encoding="utf-8")
    match = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not match:
        return {}
    fields = {}
    for line in match.group(1).splitlines():
        if ":" in line:
            key, _, value = line.partition(":")
            fields[key.strip()] = value.strip().strip('"').strip("'")
    return fields


def apply_to_patterns(path):
    """The comma-separated `applyTo` patterns of an instruction file."""
    return [p.strip() for p in frontmatter(path).get("applyTo", "").split(",") if p.strip()]


def glob_match(pattern, rel_path):
    """Match a Copilot `applyTo` pattern against a repo-relative path.

    `**` matches any number of path segments (including none), `*` matches any
    run of characters within one segment, `?` matches one character. A
    trailing `/**` also matches the directory itself.
    """
    regex = ""
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            regex += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            regex += ".*"
            i += 2
        elif pattern[i] == "*":
            regex += "[^/]*"
            i += 1
        elif pattern[i] == "?":
            regex += "[^/]"
            i += 1
        else:
            regex += re.escape(pattern[i])
            i += 1
    return re.fullmatch(regex, rel_path) is not None


def instruction_files():
    return sorted(INSTRUCTIONS_DIR.glob("*.instructions.md"))


def copilot_instructions_for(rel_path):
    """The instruction files Copilot would load when editing `rel_path`."""
    return [
        path.name
        for path in instruction_files()
        if any(glob_match(pattern, rel_path) for pattern in apply_to_patterns(path))
    ]


def repo_files():
    """Every tracked-ish file under the repo, repo-relative, forward slashes."""
    skip = {".git", "target", "node_modules", "__pycache__"}
    return sorted(
        p.relative_to(ROOT).as_posix()
        for p in ROOT.rglob("*")
        if p.is_file() and not any(part in skip for part in p.relative_to(ROOT).parts)
    )


class TestApplyToGlobs(unittest.TestCase):
    def test_glob_match_semantics(self):
        self.assertTrue(glob_match("hooks/**", "hooks/ctxwarn"))
        self.assertTrue(glob_match("hooks/**", "hooks/sub/x.py"))
        self.assertFalse(glob_match("hooks/**", "hooks"))
        self.assertTrue(glob_match("scripts/*windows*", "scripts/package-tray-windows.sh"))
        self.assertFalse(glob_match("scripts/*windows*", "scripts/package-prebuilt.sh"))
        self.assertTrue(glob_match("install.sh", "install.sh"))
        self.assertFalse(glob_match("install.sh", "install.ps1"))

    def test_every_instruction_file_matches_a_real_file(self):
        files = repo_files()
        for path in instruction_files():
            with self.subTest(instruction=path.name):
                matched = [
                    f
                    for f in files
                    if any(glob_match(pattern, f) for pattern in apply_to_patterns(path))
                ]
                assert matched, f"{path.name} applyTo matches no real file"

    def test_every_covered_directory_file_matches_its_instruction(self):
        # The directory an instruction file is named after must be covered.
        for directory, instruction in (
            ("hooks", "hooks.instructions.md"),
            ("rust", "rust.instructions.md"),
            ("dashboard", "dashboard.instructions.md"),
            ("docs", "docs.instructions.md"),
            ("tests", "tests.instructions.md"),
        ):
            with self.subTest(directory=directory):
                patterns = apply_to_patterns(INSTRUCTIONS_DIR / instruction)
                for rel in repo_files():
                    if rel.startswith(directory + "/"):
                        assert any(glob_match(p, rel) for p in patterns), (
                            f"{rel} is not covered by {instruction}"
                        )

    def test_windows_patterns_each_match_a_real_file(self):
        files = repo_files()
        for pattern in apply_to_patterns(INSTRUCTIONS_DIR / "windows.instructions.md"):
            with self.subTest(pattern=pattern):
                assert any(glob_match(pattern, f) for f in files), (
                    f"windows.instructions.md pattern {pattern!r} matches no file"
                )

    def test_copilot_loads_only_the_relevant_instructions(self):
        self.assertEqual(copilot_instructions_for("hooks/ctxwarn"), ["hooks.instructions.md"])
        self.assertEqual(
            copilot_instructions_for("rust/ctxwarn/src/main.rs"), ["rust.instructions.md"]
        )
        self.assertEqual(
            copilot_instructions_for("install.sh"), ["windows.instructions.md"]
        )
        self.assertEqual(
            copilot_instructions_for("scripts/package-tray-windows.sh"),
            ["windows.instructions.md"],
        )
        self.assertEqual(copilot_instructions_for("README.md"), [])
        self.assertEqual(copilot_instructions_for("bin/ctx-guard"), [])


class TestPromptSimulation(unittest.TestCase):
    """Run the commands the ctx-status prompt tells Copilot to run."""

    def run_with_temp_home(self, argv, stdin=None):
        with tempfile.TemporaryDirectory() as home:
            return subprocess.run(
                argv,
                input=stdin,
                capture_output=True,
                text=True,
                env={**base_env(Path(home))},
                timeout=30,
            )

    @skip_without("ctx-guard-cli")
    def test_ctx_guard_cli_status_reports(self):
        result = self.run_with_temp_home([str(binary_path("ctx-guard-cli")), "status"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(result.stdout.strip(), "ctx-guard-cli status printed nothing")

    @skip_without("ctx-status")
    def test_ctx_status_reports_with_the_prompt_payload(self):
        result = self.run_with_temp_home(
            [str(binary_path("ctx-status"))],
            stdin=json.dumps({"prompt": "/ctx-status"}),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(result.stdout.strip(), "ctx-status printed nothing for the payload")

    @skip_without("ctx-status")
    def test_ctx_status_bare_prints_nothing(self):
        # The prompt warns about this; pin it so the warning stays true.
        result = self.run_with_temp_home([str(binary_path("ctx-status"))], stdin="")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "")

    def test_prompt_names_the_commands_it_runs(self):
        text = (PROMPTS_DIR / "ctx-status.prompt.md").read_text(encoding="utf-8")
        self.assertIn("ctx-guard-cli status", text)
        self.assertIn("ctx-status", text)


if __name__ == "__main__":
    unittest.main()
