#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_relay_tests.py — the relay suite's gate (native target).

The relay (S2-2) is native-only (``supported_targets = "-all+native"`` in
``cmd/relay``), so its tests never run under the default wasm-gc ``moon test``
and are not part of the 61-test count asserted by ``check_consistency.py``.
This script is the relay's counterpart of that gate: it runs the suite on the
native target and asserts the summary line, because — as measured for
``moon test`` (README §4.7) — a green exit code is not evidence that the
suite ran.

Usage::

    python3 tools/check_relay_tests.py                    # run the suite itself
    python3 tools/check_relay_tests.py --test-log PATH    # check a saved log

Exit codes::

    0  all relay tests ran and passed
    2  the environment is unusable (e.g. `moon` is not installed)
    3  a consistency failure — the diagnostic is printed on stderr
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

# The single source of truth for how many tests the relay suite has.
RELAY_EXPECTED_TESTS = 12

# "Total tests: 12, passed: 12, failed: 0." — the way `moon test` declares one.
SUMMARY_RE = re.compile(r"Total tests:\s*(\d+), passed:\s*(\d+), failed:\s*(\d+)")

RELAY_TEST_CMD = ["moon", "test", "--target", "native", "cmd/relay/core"]


def project_root() -> Path:
    return Path(__file__).resolve().parent.parent


def run_relay_tests() -> tuple[str, int]:
    try:
        proc = subprocess.run(
            RELAY_TEST_CMD,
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


def check(text: str, moon_exit: int) -> int:
    matches = SUMMARY_RE.findall(text)
    if not matches:
        print(
            "error: no 'Total tests: …' summary line in the relay suite output "
            f"(moon exited {moon_exit}). A suite that never ran looks exactly "
            "like this.",
            file=sys.stderr,
        )
        return 3
    total, passed, failed = (int(n) for n in matches[-1])
    if total != RELAY_EXPECTED_TESTS:
        print(
            f"error: the relay suite ran {total} tests but "
            f"{RELAY_EXPECTED_TESTS} are declared. Update "
            "RELAY_EXPECTED_TESTS in this file only together with the relay "
            "test sources.",
            file=sys.stderr,
        )
        return 3
    if passed != total or failed != 0:
        print(
            f"error: relay suite: {passed}/{total} passed, {failed} failed.",
            file=sys.stderr,
        )
        return 3
    print(f"[relay] {total} tests, {passed} passed, 0 failed (native target)")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run the native relay suite and assert its count."
    )
    parser.add_argument(
        "--test-log",
        default=None,
        help="file holding the `moon test --target native cmd/relay/core` output",
    )
    args = parser.parse_args(argv)

    if args.test_log:
        path = Path(args.test_log)
        if not path.is_file():
            print(f"error: test log {path} does not exist.", file=sys.stderr)
            return 2
        text = path.read_text(encoding="utf-8", errors="replace")
        moon_exit = 0
    else:
        text, moon_exit = run_relay_tests()
    return check(text, moon_exit)


if __name__ == "__main__":
    sys.exit(main())
