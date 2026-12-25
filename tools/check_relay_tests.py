#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_relay_tests.py — the native suites' gate.

The relay (S2-2), the joint-fault trace engine (G05) and the relay client's
state model (S2-3, gated since G04-C) are native-only
(``supported_targets = "-all+native"`` in their packages), so their tests
never run under the default wasm-gc ``moon test`` and are not part of the
count asserted by ``check_consistency.py``.  This script is their counterpart
of that gate: it runs a suite on the native target and asserts the summary
line, because — as measured for ``moon test`` (README §4.7) — a green exit
code is not evidence that the suite ran.

Usage::

    python3 tools/check_relay_tests.py                    # relay suite itself
    python3 tools/check_relay_tests.py --suite stress     # joint-fault engine
    python3 tools/check_relay_tests.py --suite relayclient  # relay client state
    python3 tools/check_relay_tests.py --test-log PATH    # check a saved log
    python3 tools/check_relay_tests.py --suite stress --test-log PATH
    python3 tools/check_relay_tests.py --suite relayclient --test-log PATH

Exit codes::

    0  the suite ran and passed
    2  the environment is unusable (e.g. `moon` is not installed)
    3  a consistency failure — the diagnostic is printed on stderr
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

# The single source of truth for how many tests each native suite has.
RELAY_EXPECTED_TESTS = 12
STRESS_EXPECTED_TESTS = 11
RELAYCLIENT_EXPECTED_TESTS = 11

# "Total tests: 12, passed: 12, failed: 0." — the way `moon test` declares one.
SUMMARY_RE = re.compile(r"Total tests:\s*(\d+),\s*passed:\s*(\d+),\s*failed:\s*(\d+)")

SUITES = {
    "relay": {
        "label": "relay",
        "expected": RELAY_EXPECTED_TESTS,
        "package": "cmd/relay/core",
        "constant": "RELAY_EXPECTED_TESTS",
    },
    "stress": {
        "label": "joint-fault engine",
        "expected": STRESS_EXPECTED_TESTS,
        "package": "cmd/stress/core",
        "constant": "STRESS_EXPECTED_TESTS",
    },
    "relayclient": {
        "label": "relay client",
        "expected": RELAYCLIENT_EXPECTED_TESTS,
        "package": "cmd/relayclient/core",
        "constant": "RELAYCLIENT_EXPECTED_TESTS",
    },
}
RELAY_TEST_CMD = ["moon", "test", "--target", "native", "cmd/relay/core"]


def suite_command(suite: dict) -> list:
    return ["moon", "test", "--target", "native", suite["package"]]


def project_root() -> Path:
    return Path(__file__).resolve().parent.parent


def run_suite(suite: dict) -> tuple[str, int]:
    try:
        proc = subprocess.run(
            suite_command(suite),
            cwd=project_root(),
            capture_output=True,
            text=True,
        )
    except FileNotFoundError:
        print(
            "error: 'moon' not found in PATH. install it with:\n"
            "  curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash\n"
            '  export PATH="$HOME/.moon/bin:$PATH"',
            file=sys.stderr,
        )
        sys.exit(2)
    return proc.stdout + proc.stderr, proc.returncode


def check(text: str, moon_exit: int, suite: dict) -> int:
    label, expected = suite["label"], suite["expected"]
    matches = SUMMARY_RE.findall(text)
    if not matches:
        print(
            f"error: no 'Total tests: …' summary line in the {label} suite output "
            f"(moon exited {moon_exit}). A suite that never ran looks exactly "
            "like this.",
            file=sys.stderr,
        )
        return 3
    total, passed, failed = (int(n) for n in matches[-1])
    if total != expected:
        print(
            f"error: the {label} suite ran {total} tests but "
            f"{expected} are declared. Update "
            f"{suite['constant']} in this file only together with the "
            f"{label} test sources.",
            file=sys.stderr,
        )
        return 3
    if passed != total or failed != 0:
        print(
            f"error: {label} suite: {passed}/{total} passed, {failed} failed.",
            file=sys.stderr,
        )
        return 3
    print(f"[{label}] {total} tests, {passed} passed, 0 failed (native target)")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run a native suite and assert its count."
    )
    parser.add_argument(
        "--suite",
        choices=sorted(SUITES),
        default="relay",
        help="which native suite (default: relay)",
    )
    parser.add_argument(
        "--test-log",
        default=None,
        help="file holding the `moon test --target native <package>` output",
    )
    args = parser.parse_args(argv)
    suite = SUITES[args.suite]

    if args.test_log:
        path = Path(args.test_log)
        if not path.is_file():
            print(f"error: test log {path} does not exist.", file=sys.stderr)
            return 2
        text = path.read_text(encoding="utf-8", errors="replace")
        moon_exit = 0
    else:
        text, moon_exit = run_suite(suite)
    return check(text, moon_exit, suite)


if __name__ == "__main__":
    sys.exit(main())
