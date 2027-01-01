"""The Rust ctx-statusline must print exactly what the Python hook prints.

Both run on the same stdin payload under one temp HOME. The hook is fail-open:
bad input, a missing transcript, or no usable figures print nothing and
exit 0 on both sides.
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from rust_parity import (
    HOOKS_DIR,
    base_env,
    binary_path,
    same_line_ends,
    skip_without,
    utf8_python_env,
)

BINARY = "ctx-statusline"


def run(command, home, stdin, env=None):
    result = subprocess.run(
        command,
        input=stdin,
        capture_output=True,
        env=env or base_env(home),
        timeout=30,
    )
    return result.returncode, same_line_ends(result.stdout).decode()


def encoded(payload):
    return payload if isinstance(payload, bytes) else json.dumps(payload).encode()


@skip_without(BINARY)
class StatuslineParity(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="ctx-statusline-parity-"))
        self.home = self.root / "home"
        self.home.mkdir(parents=True)

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def both(self, payload):
        stdin = encoded(payload)
        # Windows Python writes stdout in the ANSI code page, so `·` would
        # come back as cp1252 byte 0xB7 instead of UTF-8.
        python_env = {**base_env(self.home), **utf8_python_env()}
        python = run([sys.executable, str(HOOKS_DIR / BINARY)], self.home, stdin, python_env)
        rust = run([str(binary_path(BINARY))], self.home, stdin)
        return python, rust

    def assert_same(self, payload):
        (python_code, python_out), (rust_code, rust_out) = self.both(payload)
        self.assertEqual(rust_code, 0)
        self.assertEqual(python_code, 0)
        self.assertEqual(rust_out, python_out)
        return python_out

    def assert_printed(self, payload, expected):
        self.assertEqual(self.assert_same(payload), expected + "\n")

    def assert_silent(self, payload):
        self.assertEqual(self.assert_same(payload), "")

    def transcript(self, rows, name="transcript.jsonl"):
        path = self.root / name
        path.write_text(
            "".join((r if isinstance(r, str) else json.dumps(r)) + "\n" for r in rows),
            encoding="utf-8",
        )
        return str(path)

    def test_context_window_figures(self):
        self.assert_printed(
            {
                "context_window": {
                    "context_window_size": 200000,
                    "total_input_tokens": 84000,
                }
            },
            "ctx 42% · 84k/200k",
        )

    def test_context_window_fallback_keys(self):
        self.assert_printed(
            {"context_window": {"max_tokens": 100000, "used_tokens": 5000}},
            "ctx 5% · 5k/100k",
        )

    def test_zero_size_falls_back_to_max_tokens(self):
        self.assert_printed(
            {
                "context_window": {
                    "context_window_size": 0,
                    "max_tokens": 100000,
                    "total_input_tokens": 2500,
                }
            },
            "ctx 2% · 2.5k/100k",
        )

    def test_non_int_figures_print_nothing(self):
        self.assert_silent(
            {
                "context_window": {
                    "context_window_size": "200000",
                    "total_input_tokens": 84000,
                }
            }
        )
        self.assert_silent(
            {"context_window": {"context_window_size": 200000, "total_input_tokens": 1.5}}
        )

    def test_transcript_fallback_sums_usage(self):
        path = self.transcript(
            [
                {"message": {"role": "user", "content": "hi"}},
                {
                    "message": {
                        "role": "assistant",
                        "usage": {
                            "input_tokens": 1000,
                            "cache_read_input_tokens": 2000,
                            "cache_creation_input_tokens": 500,
                        },
                    }
                },
            ]
        )
        self.assert_printed({"transcript_path": path}, "ctx 3.5k")

    def test_transcript_uses_the_last_assistant_message(self):
        path = self.transcript(
            [
                {"message": {"role": "assistant", "usage": {"input_tokens": 9000}}},
                {"message": {"role": "assistant", "usage": {"input_tokens": 100}}},
            ]
        )
        self.assert_printed({"transcript_path": path}, "ctx 100")

    def test_transcript_with_no_usable_usage_prints_nothing(self):
        path = self.transcript(
            [
                {"message": {"role": "assistant", "usage": {"input_tokens": 0}}},
                {"message": {"role": "user", "content": "hi"}},
            ]
        )
        self.assert_silent({"transcript_path": path})

    def test_missing_transcript_prints_nothing(self):
        self.assert_silent({"transcript_path": str(self.root / "nope.jsonl")})

    def test_bad_input_prints_nothing(self):
        for payload in (b"", b"not json", b"[1, 2]", b"42", b'{"context_window": 5}'):
            self.assert_silent(payload)


if __name__ == "__main__":
    unittest.main()
