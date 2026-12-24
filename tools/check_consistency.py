#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_consistency.py — the one place that decides how many tests this project has.

Why
---
The fourth, fifth and sixth independent reviews all found the same *kind* of
gap in the verification chain: the suite, the README and the evidence script
each declared a test count, but nothing checked all three at once.  The script
and CI therefore drifted apart, and a green `moon test` was routinely mistaken
for "the suite ran".

This module is the single entry point that closes that gap.  It is called by

    * ``tools/regenerate_evidence.sh``  (the evidence run), and
    * ``.github/workflows/ci.yml``       (CI),

so the two can no longer assert different things.  It checks **three** numbers
against each other:

    1. the number of tests the suite actually ran (``moon test`` output),
    2. the number this module declares (``EXPECTED_TESTS``), and
    3. the number the README declares (every ``<N> tests`` it mentions).

Round seven of the independent review found that (3) could be satisfied by a
**fenced example block** instead of a real declaration: rewriting the one real
sentence to "38 cases" removed the only prose declaration, and the sample
output inside a ```` ``` ```` block still supplied "37 tests", so the gate
answered "README agrees".  The gate now therefore

    * ignores fenced code blocks when looking for the declaration,
    * requires at least one declaration **in the prose**, and
    * additionally cross-checks the README's benchmark and coverage numbers
      against the recorded evidence, and the evidence's code fingerprint
      against the current sources (a stale evidence set is a failure, not a
      detail), and
    * checks the G05 evidence the same way (``check_g05_evidence``): every file
      of evidence/g05/ present, its PROVENANCE.txt fingerprint the current
      one, SHA256SUMS matching the files, every fixed joint sample replayed
      by CI and agreeing in the recorded run, and the seven result tables of
      docs/G05_JOINT_RELIABILITY.md equal to what the evidence says.

Measured facts about ``moon test`` (MoonBit 0.1.20261119, verified on the
server — see ``README.md`` §4.7):

    * removing ``moon.pkg``            -> ``moon test`` exits **255**,
                                         ``moon check`` exits **255**;
    * removing the *test file* only    -> ``moon test`` exits **0** having
                                         found nothing at all;
    * a failing assertion              -> ``moon test`` exits non-zero **and**
                                         still prints the summary line.

Because the third case prints a summary and the second one does not, the
summary line is the only reliable signal — hence the explicit count assertion
below, and hence the readable diagnostics: a caller that only looks at the
exit code is told *what* went wrong, not just *that* something did.

Usage::

    python3 tools/check_consistency.py                     # run `moon test` itself
    python3 tools/check_consistency.py --test-log PATH     # check a saved log
    python3 tools/check_consistency.py --print-expected    # print the declared count

Exit codes::

    0  everything agrees
    2  the environment is unusable (e.g. `moon` is not installed)
    3  a consistency failure — the diagnostic is printed on stderr
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

# --------------------------------------------------------------------------
# The declared number of tests.  This constant is the single source of truth:
# the evidence script and CI both come here, so they cannot disagree with
# each other, and the README is cross-checked against it.
#
# The environment variable EXPECTED_TESTS overrides it, which is how the
# "what if the README and the suite drifted apart?" experiments are run.
# --------------------------------------------------------------------------
EXPECTED_TESTS = 117

# "37 tests", "37 tests." — the way the README declares a count.
README_COUNT_RE = re.compile(r"(\d+)\s+tests")

# "Total tests: 37, passed: 37, failed: 0." — the way `moon test` declares one.
TOTAL_RE = re.compile(r"Total tests:\s*(\d+)")
PASSED_RE = re.compile(r"passed:\s*(\d+)")
FAILED_RE = re.compile(r"failed:\s*(\d+)")

EXIT_OK = 0
EXIT_ENV = 2
EXIT_MISMATCH = 3

# --- round seven: the fingerprint and the evidence cross-checks -----------
# A benchmark line in `evidence/bench.log` and in the README:
#   "  57.37 µs ±   2.47 µs"   /   "57.37 µs ± 2.47 µs"
BENCH_RE = re.compile(r"([\d.]+)\s*(µs|ms)\s*±\s*([\d.]+)\s*(µs|ms)")

# A coverage figure in `evidence/coverage_report.log`:
#   "[lww]    node-decided conflicts   : 1956 / 2500 cases"
#   "[orset]  durable removals         : 5275"
# (the trailing " cases" is optional — three of the seven lines end in a
# bare number)
# Round eight (m4): the old pattern matched *any* "…: <number>" line, so a
# line such as "18,000 cases, 0 mismatches" could be read as a coverage
# figure.  A coverage row always starts with the family tag ("[lww]",
# "[orset]", "[values]"), so the tag is now required.
COVERAGE_RE = re.compile(
    r"^\[[a-z]+\]\s+[^:\n]*:\s*(\d+(?: / \d+)?)(?:\s+cases)?\s*$", re.M
)

# The fingerprint every evidence file carries in its header.
# ``environment.txt`` spells it "code-fp     : <hash>" (a key/value line,
# not a "# code fingerprint:" comment), so both spellings are accepted.
FP_RE = re.compile(r"(?:code fingerprint|code-fp)\s*:\s*([0-9a-f]{64})")

# The evidence files that must carry a fingerprint and must agree with the
# current sources.  ``environment.txt`` is included: it records the identity
# of the tree the run was made from.
EVIDENCE_FILES = (
    "bench.log",
    "coverage_report.log",
    "demo.log",
    "fault_injection.log",
    "fuzz_diff.seed20261124.log",
    "fuzz_diff.seed42.log",
    "fuzz_diff.seed777.log",
    "fuzz_diff.seed31337.log",
    "fuzz_summary.txt",
    "moon_check.log",
    "moon_test.log",
    # Round eight (m5): the comment above already claimed environment.txt was
    # included, but the tuple did not list it — so one of the twelve evidence
    # files was never checked for freshness.
    "environment.txt",
    # S2-2: the relay suite's native-target run (see tools/check_relay_tests.py).
    "relay_test.log",
)

# The README's test-suite breakdown.  It must add up to the declared count.
# NOTE: the breakdown itself has **no independent evidence** (the test log
# does not classify the tests), so only the sum is checkable — this check
# catches "15 + 10 + 13" but cannot catch "15 + 10 + 12".  The README says so
# explicitly, in §4.
#
# Round eight (m4): the old pattern accepted *any* three "number word" triples,
# so it also matched the prose phrase "18,000 cases, 0 mismatches" (it latched
# onto "1,000 cases, 0 mismatches") and reported a bogus breakdown of
# [1, 0, 0].  The category names are now an explicit whitelist and the
# numbers must be separated from them by whitespace — a thousands separator
# cannot satisfy that.
BREAKDOWN_CATEGORY = r"(?:unit|property|regression|tests?)"
# 第十二轮 m-6：类别名可以写成两词（`unit tests` / `property tests` /
# `regression tests`），只认单词会让这类分解**整条看不见**（第十二轮复评的
# 变异体 F 就是这一类）。
# NOTE: the whole phrase is wrapped in a non-capturing group: an alternation
# that is *not* grouped binds to the whole pattern, so `A|B` spliced into a
# longer regex silently turns the rest of the pattern into the second branch.
BREAKDOWN_CATEGORY_PHRASE = (
    r"((?:unit|property|regression)(?:\s+tests?)?|tests?)"
)
# 第十二轮 m-5/m-6：分解的**分隔符**与**类别名的写法**都不再决定判据能否命中。
# 第十六轮 m-6：分隔符集合**补齐**。
#
# 旧集合（`,` `+` `;` `、` `，` `and`）不含 `/`、`&`、破折号（– — ~），
# 于是「16 unit test cases / 11 property test cases / 11 regression test cases」
# 这类写法**整条不可见** ⇒ 一个和值矛盾的分解可以**整条逃逸**（实测门禁 exit 0）。
# 分隔符是「三元组能不能被看见」的**唯一入口**：入口不认，写法一改就看不见。
#
# `&` 排除 HTML 实体（`&mdash;` / `&#8212;` 之类），否则实体本身会被
# 当成分隔符，把无关的散文连成一个假的「三元组」。
BREAKDOWN_SEP = r"(?:,|\+|;|、|，|\band\b|/|&(?!#\d+;|[A-Za-z]+;)|–|—|~)"
# NOTE: every line below ends with an explicit "+".  Relying on Python's
# implicit adjacent-string concatenation across a line that ends in a
# string *expression* silently drops the following lines — that is how the
# first version of this pattern ended up matching only part of a triple
# (and how a negative test of the gate passed for the wrong reason).
BREAKDOWN_RE = re.compile(
    r"(?<![\d,])(\d+)\s+" + BREAKDOWN_CATEGORY_PHRASE + r"\b\s*" + BREAKDOWN_SEP + r"\s*"
    + r"(\d+)\s+" + BREAKDOWN_CATEGORY_PHRASE + r"\b\s*" + BREAKDOWN_SEP + r"\s*"
    + r"(\d+)\s+" + BREAKDOWN_CATEGORY_PHRASE + r"\b"
)
# Round nine (n1): the whitelist above means a **renamed** category makes
# BREAKDOWN_RE match nothing at all — the loop body then never runs and the
# check is **silently disabled** (it is not a failure, it is a no-op).
# Fix: **fail closed**.  A generic triple detector finds "N word, N word,
# N word" whatever the words are; if such a triple exists but the whitelist
# pattern matched none, the breakdown's categories are outside the whitelist
# and the sum is **not verified** — that must be reported, not ignored.
# The generic pattern keeps the same "no thousands separator" guard, so the
# prose "18,000 cases, 0 mismatches" still cannot trigger it.
# 第十一轮 m-8：分解的**句式是可改的**，判据不能依赖句式。
# 原文的分解是 `**37 tests in total** (16 unit, 10 property, 11 regression)`；
# 把括号内的分隔符改成 `+` / `;` / `and`，原判据就再也匹配不到 → 分解和完全不被校验。
# 因此：**锚定**在「N tests in total (...)」这句话上，从锚点里取三类数目再求和。
ANCHOR_BREAKDOWN_RE = re.compile(
    r"(?P<total>\d+)\s+tests?\s+in\s+total[\*\s:：]*\((?P<inner>[^)]*)\)",
    re.IGNORECASE,
)
# 锚点括号内：三个「数 + 类别名」（类别名允许拉丁字母或中文）
ANCHOR_ITEM_RE = re.compile(r"(\d+)\s*([A-Za-z\u4e00-\u9fff][\w\u4e00-\u9fff\-]*)")

# 第十六轮 m-5：类别名的**最后一个词**不得是功能词。
#
# 旧模式（最多三个词）是**贪婪**的，而三元组的**最后一项后面没有分隔符约束**
# （最后一项不需要分隔符），于是散文尾词被吞进类别名：
# 「… 1 test batch during development.」的第三个类别名被抽成
# 「test batch during」—— 诊断里把散文尾词当成了类别名。
#
# 修法：类别名的最后一个词若是功能词（介词 / 连词 / 助动词 / 代词 …），
# 贪婪匹配就回退一格，尾词留在三元组之外。功能词表是**封闭**的：
# 不在表里的词照旧可以当类别名（判据不因未登记的词而漏检）。
CATEGORY_WORD = r"[A-Za-z\u4e00-\u9fff][A-Za-z0-9_\u4e00-\u9fff-]*"
CATEGORY_STOPWORDS = (
    "a", "about", "above", "across", "after", "against", "along", "among",
    "and", "any", "are", "as", "at", "be", "been", "being", "below", "between",
    "both", "but", "by", "can", "could", "did", "do", "does", "during", "each",
    "either", "for", "from", "had", "has", "have", "he", "her", "here", "his",
    "how", "i", "if", "in", "including", "into", "is", "it", "its", "may",
    "might", "must", "neither", "no", "nor", "not", "of", "off", "on", "once",
    "only", "or", "other", "our", "out", "over", "own", "per", "rather",
    "same", "shall", "she", "should", "since", "so", "some", "such", "than",
    "that", "the", "their", "them", "then", "there", "these", "they", "this",
    "those", "through", "throughout", "to", "too", "under", "until", "up",
    "upon", "us", "very", "via", "was", "we", "were", "what", "when", "where",
    "which", "while", "who", "whom", "whose", "why", "will", "with", "within",
    "without", "would", "you", "your",
)
CATEGORY_NONSTOP_WORD = (
    r"(?!(?:" + "|".join(CATEGORY_STOPWORDS) + r")\b)" + CATEGORY_WORD
)
# 1–3 个词；**最后一个词**必须不是功能词。
GENERIC_CATEGORY_PHRASE = (
    r"(" + CATEGORY_WORD + r"(?:\s+" + CATEGORY_WORD + r"){0,1}\s+"
    + CATEGORY_NONSTOP_WORD + r"|" + CATEGORY_NONSTOP_WORD + r")"
)
GENERIC_BREAKDOWN_RE = re.compile(
    # 第十一轮 m-8：分隔符放宽到 `,` `+` `;` `and` `、` `，`（原来只认逗号），
    # 类别名允许拉丁字母或中文 —— 否则「改句式」就能让三元组整条漏检。
    # 第十二轮 m-6：类别名放宽到**最多两个词**（`unit tests` 这种写法），
    # 否则多词类别名的分解对两个探测都不可见。
    # 第十四轮 m-1：类别名放宽到**最多三个词**（`unit test cases` 这种写法）——
    # 两词放宽只是把盲区**推后一格**：三词类别名的分解对两个探测依然不可见，
    # 于是「改写一句自相矛盾的分解」仍然能整条逃逸。
    r"(?<![\d,])(\d+)\s+" + GENERIC_CATEGORY_PHRASE + r"\b\s*"
    + BREAKDOWN_SEP + r"\s*"
    r"(\d+)\s+" + GENERIC_CATEGORY_PHRASE + r"\b\s*"
    + BREAKDOWN_SEP + r"\s*"
    r"(\d+)\s+" + GENERIC_CATEGORY_PHRASE + r"\b"
)
# 第十四轮 m-1：**测试套件亲和性**。
#
# 「分解」是测试套件按类别的划分，所以它的类别名应当指向测试的一类
# （unit / property / regression / test / case）。纯散文里的三元组
# （"We ran 5 benchmarks, 3 suites and 2 oracles during development."、
# "The deployment uses 3 shards, 5 replicas and 2 zones."）没有这种类别名 ——
# 它们**不是**分解，不阻断。
#
# 这个判据是「和值级判据」的**作用域**：只有**亲和**的三元组才按
# 「和值 ≠ 已声明的测试数」报错（第十四轮 m-1 的兜底条件）；
# 不亲和的三元组仍然只在「同一句里声明了测试数」时才被追问 ——
# 那条老路子覆盖的是「同一句话自相矛盾」，与本条不重叠。
#
# 第十六轮 m-5：**「亲和」被推翻，判据改成「类别族」。**
#
# 第十四轮的判据只问「三个类别名里**有没有一个**含 unit/property/regression/
# test/case」，这是**词形**判据，于是下面这些**语义合法**的散文被当成了分解
# （实测门禁 exit 3）：
#   「3 case classes, 2 case groups and 1 case family」
#   「3 unit variants, 2 unit flavors and 1 unit image」
#   「3 regression jobs, 2 regression stages and 1 regression slot」
#   「3 单元测试, 2 单元测试 and 1 单元测试」
# 它们的共同点：**三个类别名同族**（case/case/case、unit/unit/unit、
# regression/regression/regression、unit/unit/unit）。分解的三类本来就是
# **三类不同的东西**，同族就不是分解。
#
# 新判据：每个类别名归约到一个**类别族标签**，三个标签**互不相同** ⇒ 是分解。
#   「16 unit test cases, 11 property test cases, 11 regression test cases」
#     → unit / property / regression ⇒ 三族互异 ⇒ 是分解 ⇒ 报（m-1 的鉴别力保住）；
#   「16 benchmarks, 11 suites and 11 oracles」→ 没有族标签 ⇒ 不是分解。
CATEGORY_KINDS = (
    ("unit", re.compile(r"\bunits?\b|单元", re.IGNORECASE)),
    ("property", re.compile(r"\bpropert(?:y|ies)\b|属性", re.IGNORECASE)),
    ("regression", re.compile(r"\bregressions?\b|回归", re.IGNORECASE)),
    ("test", re.compile(r"\btests?\b|测试", re.IGNORECASE)),
    ("case", re.compile(r"\bcases?\b|用例", re.IGNORECASE)),
)
# 第十四轮 m-2：这一条**不再**是判据的主条件，只在「同一句里声明了测试数」
# 时用于追问非分解的三元组（见上面 CATEGORY_KINDS 的说明）。
TEST_COUNT_DECL_RE = re.compile(r"\b\d+\s+tests?\b", re.IGNORECASE)


# --------------------------------------------------------------------------
# 第十四轮 m-3：诊断的**文案**与**判据身份**分离。
#
# 负向回归（tools/consistency_selftest.py）原来断言的是报错**文案**
# （一句固定的话）。于是任何一次无害的措辞重构都会让
# CI 与统一门禁变红 —— 而面对红色的最省事做法就是**把断言改松**
# （例如只断言「有 ≥1 条问题」），那正好把鉴别力重新抽掉：
# 这是第十二轮 M-2「恒真回归」的复发路径。
#
# 修法：每条诊断带一个**稳定的机器码**（`anchor-sum` / `anchor-missing` /
# `whitelist-sum` / `category-sum` / `declared-sum` / `breakdown-missing`），
# 自测按机器码判定，**不**按文案判定。文案可以自由改写。
#
# 第十六轮 m-7：**这条注释本身也不再是任何探针的锚点**。
# 第十四轮的措辞探针硬编码了一句报错文案，而同一句又写在这里的注释里 ——
# 于是「只改消息」会让探针空转却仍报 PASS，「连注释一起改」会让探针判 FAIL
# ⇒ CI 假红。第十六轮起，探针的锚点是**结构**（`problem(...)` 调用的位置、
# 注释 token、模块级常量），不是任何一句可编辑的文本：
# 所以「改文案」与「改注释」都**不会**让自测失败。
#
# `Problem` 是 `str` 的子类：现有的打印与比较代码一行都不用改，
# 而 `.code` 给出与文案无关的稳定句柄。
# --------------------------------------------------------------------------
class Problem(str):
    """一条诊断，外加一个稳定的机器码（``.code``）。"""

    __slots__ = ("code",)

    def __new__(cls, code: str, message: str) -> "Problem":
        obj = super().__new__(cls, message)
        obj.code = code
        return obj


def problem(code: str, message: str) -> Problem:
    """造一条带机器码的诊断（文案以机器码开头，日志里可以直接 grep）。"""
    return Problem(code, f"[{code}] {message}")


def project_root() -> Path:
    return Path(__file__).resolve().parent.parent


def expected_tests() -> int:
    raw = os.environ.get("EXPECTED_TESTS")
    if raw is None or raw.strip() == "":
        return EXPECTED_TESTS
    try:
        return int(raw.strip())
    except ValueError:
        print(
            f"error: EXPECTED_TESTS={raw!r} is not an integer.",
            file=sys.stderr,
        )
        raise SystemExit(EXIT_ENV)


def run_moon_test() -> tuple[str, int]:
    """Run `moon test` and return (combined output, exit code)."""
    try:
        proc = subprocess.run(
            ["moon", "test"],
            cwd=str(project_root()),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
    except FileNotFoundError:
        print(
            "error: 'moon' not found in PATH.\n"
            "       install it with:\n"
            "         curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash\n"
            "         export PATH=\"$HOME/.moon/bin:$PATH\"",
            file=sys.stderr,
        )
        raise SystemExit(EXIT_ENV)
    return proc.stdout, proc.returncode


def strip_code(text: str) -> str:
    """Return the text with every code block and every HTML comment removed.

    Round seven of the review showed that a fenced *example* can satisfy a
    naive "the README mentions N tests" scan, so a declaration inside a code
    block must not count as one.

    Round eight (m2) showed that stripping only ``` fences leaves three
    bypasses open, each of them measured to exit 0:

      * a ``~~~`` fence (CommonMark allows it as well as ```);
      * an **indented** code block (four spaces or a tab);
      * an **HTML comment** (``<!-- … -->``), which Markdown renders as
        nothing and which therefore must not count as prose either.

    All three are removed here.

    An **odd** number of fences means the document itself is malformed.  That
    is reported rather than papered over: dropping everything from the
    unpaired fence to the end of the file would silently hide the whole
    remainder of the README from every check.
    """
    for marker in ("```", "~~~"):
        if text.count(marker) % 2 != 0:
            raise ValueError(
                f"the document has an odd number of {marker} fences "
                f"({text.count(marker)}) — a code block is not closed, so the "
                "rest of the file cannot be read reliably")

    # HTML comments (possibly spanning several lines).
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)

    # Fenced blocks, both flavours.  The fence may be indented.
    text = re.sub(r"^[ \t]*(`{3,}|~{3,}).*?^\1[ \t]*$", "", text,
                  flags=re.S | re.M)

    # Indented code blocks.
    #
    # Only a *standalone* run of indented lines counts as one: in Markdown an
    # indented code block must not interrupt a paragraph and it ends at the
    # first blank line.  A list item's continuation lines are indented too,
    # but they follow the list marker rather than a blank line — stripping
    # them would silently delete real prose from the text every check reads.
    lines = text.split("\n")
    out: list[str] = []
    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]
        is_indented = line.startswith("    ") or line.startswith("\t")
        if not (is_indented and (not out or not out[-1].strip())):
            out.append(line)
            i += 1
            continue
        # a standalone indented block starts here — drop it entirely
        while i < n and (lines[i].startswith("    ") or lines[i].startswith("\t")
                         or not lines[i].strip()):
            i += 1
    return "\n".join(out)


# Backwards-compatible alias: the old name is used by other tooling.
strip_fenced = strip_code


def read_text_safe(path: Path) -> tuple[str | None, str | None]:
    """Read a text file.  Returns (text, error_message).

    Round seven: a README that is not valid UTF-8 used to raise an uncaught
    ``UnicodeDecodeError`` and dump a traceback — an environment problem
    dressed up as a consistency failure.  It now produces a readable
    diagnostic.
    """
    try:
        return path.read_text(encoding="utf-8"), None
    except FileNotFoundError:
        return None, f"{path} does not exist"
    except UnicodeDecodeError as exc:
        return None, (
            f"{path} is not valid UTF-8 ({exc.reason} at byte {exc.start}). "
            "The README must be UTF-8 text for the counts to be checkable."
        )
    except OSError as exc:
        return None, f"{path} could not be read: {exc}"


def current_fingerprint(root: Path) -> str | None:
    """The code fingerprint of the current tree, or None if it cannot be computed."""
    script = root / "tools" / "provenance.py"
    if not script.is_file():
        return None
    try:
        proc = subprocess.run(
            [sys.executable, str(script), "--quiet", "--root", str(root)],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        )
    except OSError:
        return None
    if proc.returncode != 0:
        return None
    token = proc.stdout.strip().splitlines()[-1].strip() if proc.stdout.strip() else ""
    return token if re.fullmatch(r"[0-9a-f]{64}", token) else None


def check_evidence_fingerprint(root: Path, evidence_dir: Path | None = None) -> list[str]:
    """The recorded evidence must have been produced by *this* source tree.

    Round seven of the review: the fingerprint was written into every log but
    never **checked**, so editing one line of ``world.mbt`` left every
    evidence file stale while all gates stayed green.
    """
    problems: list[str] = []
    evidence = evidence_dir if evidence_dir is not None else (root / "evidence")
    if not evidence.is_dir():
        return [f"{evidence} directory is missing — the recorded evidence cannot be checked."]

    current = current_fingerprint(root)
    if current is None:
        return ["could not compute the current code fingerprint (tools/provenance.py failed)"]

    for name in EVIDENCE_FILES:
        path = evidence / name
        if not path.is_file():
            problems.append(f"evidence/{name} is missing")
            continue
        text, err = read_text_safe(path)
        if text is None:
            problems.append(f"evidence/{name}: {err}")
            continue
        found = FP_RE.findall(text)
        if not found:
            problems.append(f"evidence/{name} carries no code fingerprint")
            continue
        stale = sorted({f for f in found if f != current})
        if stale:
            problems.append(
                f"evidence/{name} was produced by a different source tree "
                f"(recorded {stale[0][:12]}…, current {current[:12]}…) — "
                "the evidence is stale, re-run tools/regenerate_evidence.sh"
            )
    return problems


def check_evidence_manifest(evidence_dir: Path) -> list[str]:
    """``evidence/MANIFEST.sha256`` must match the files it lists.

    Round eight (m6): the README-vs-evidence cross-check can be defeated by
    changing the log **and** the README together — the gate then sees a
    perfectly self-consistent pair of wrong numbers.  What it can still catch
    is a change to a log that is not backed by the manifest.

    So every evidence file is listed in ``evidence/MANIFEST.sha256`` with its
    SHA-256, and the gate recomputes those digests.  Editing a log without
    updating the manifest is a failure.

    The limit is stated plainly rather than hidden: somebody who edits the
    log, the manifest *and* the README consistently can still get through.
    Nothing that compares numbers can rule that out — only re-running the
    harness can, and the benchmark figures are load-dependent (see §4.7).
    """
    problems: list[str] = []
    manifest = evidence_dir / "MANIFEST.sha256"
    if not manifest.is_file():
        return [
            f"{manifest.name} is missing — the evidence files are not protected "
            "against a log being edited without the manifest being updated"
        ]

    listed: dict[str, str] = {}
    for raw in manifest.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split(None, 1)
        if len(parts) != 2:
            problems.append(f"{manifest.name}: cannot parse the line {raw!r}")
            continue
        digest, name = parts[0].strip(), parts[1].strip().lstrip("*")
        listed[name] = digest

    for name in EVIDENCE_FILES:
        if name not in listed:
            problems.append(f"{manifest.name} does not list evidence/{name}")
            continue
        path = evidence_dir / name
        if not path.is_file():
            continue  # already reported by the freshness check
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != listed[name]:
            problems.append(
                f"evidence/{name} does not match {manifest.name} "
                f"(manifest {listed[name][:12]}…, actual {actual[:12]}…) — "
                "the log was changed without updating the manifest"
            )

    for name in listed:
        if name not in EVIDENCE_FILES:
            problems.append(f"{manifest.name} lists an unknown file: {name}")

    return problems


# --- G05: the joint-fault evidence ------------------------------------------
# The root evidence has been checked since rounds seven and eight (fingerprint,
# manifest, README numbers).  The G05 evidence written by
# tools/regenerate_g05_evidence.sh had no such check: a log could be edited, a
# fixed sample added without CI replaying it, or the JSON regenerated without
# the document's result tables following — and the gate stayed green.
G05_DIR = "evidence/g05"

# What the script writes besides PROVENANCE.txt and SHA256SUMS.  The three
# notes written by hand (generator_stall.txt, generator_memory_before_after.txt,
# long_first_run_aborted.txt) are historical records, not required here.
G05_FILES = (
    "fixed_samples.log", "stress_suite.log", "campaign_tombstones.txt",
    "ci.log", "ci.json", "medium.log", "medium.json",
    "long_n3.log", "long_n3.json", "long_n5.log", "long_n5.json",
    "long_n10.log", "long_n10.json", "run.log", "long_time.txt",
    "generator_sweep.log", "joint_hash_order.log", "joint_hash_order_layers.log",
    "joint_fault_injection.log", "v2_fault_injection.log",
    "sync_fault_injection.log", "compaction_fault_injection.log",
    "tombstone_growth.txt", "summary.md",
)


def check_g05_evidence(root: Path) -> list[str]:
    """evidence/g05/ must be complete, intact, of this tree, and in step with
    the document and the fixed samples.

    Every problem carries a machine code: ``g05-missing``, ``g05-stale``,
    ``g05-manifest``, ``g05-sample``, ``g05-doc-table``.
    """
    problems: list[str] = []
    directory = root / "evidence" / "g05"
    if not directory.is_dir():
        return [problem("g05-missing", f"{G05_DIR}/ is missing — the G05 evidence cannot be checked")]

    provenance = directory / "PROVENANCE.txt"
    if not provenance.is_file():
        return [problem("g05-missing", f"{G05_DIR}/PROVENANCE.txt is missing — run "
                       "bash tools/regenerate_g05_evidence.sh")]
    text, err = read_text_safe(provenance)
    if text is None:
        return [problem("g05-missing", f"{G05_DIR}/PROVENANCE.txt: {err}")]
    recorded = FP_RE.findall(text)
    current = current_fingerprint(root)
    if current is None:
        problems.append(problem("g05-stale", "could not compute the current code fingerprint "
                                 "(tools/provenance.py failed)"))
    elif not recorded:
        problems.append(problem("g05-stale", f"{G05_DIR}/PROVENANCE.txt carries no code fingerprint"))
    elif any(found != current for found in recorded):
        problems.append(problem(
            "g05-stale", f"{G05_DIR} was produced by a different source tree (recorded "
            f"{recorded[0][:12]}…, current {current[:12]}…) — the evidence is stale, run "
            "bash tools/regenerate_g05_evidence.sh"))

    for name in G05_FILES:
        if not (directory / name).is_file():
            problems.append(problem("g05-missing", f"{G05_DIR}/{name} is missing"))

    # SHA256SUMS: every file of the directory is listed, and listed means intact.
    manifest = directory / "SHA256SUMS"
    if not manifest.is_file():
        problems.append(problem("g05-manifest", f"{G05_DIR}/SHA256SUMS is missing — the "
                               "evidence files are not protected against being edited"))
    else:
        listed: dict[str, str] = {}
        for raw in manifest.read_text(encoding="utf-8").splitlines():
            parts = raw.split(None, 1)
            if len(parts) == 2:
                listed[parts[1].strip().lstrip("*")] = parts[0].strip()
        present = sorted(path.name for path in directory.iterdir()
                         if path.is_file() and path.name != "SHA256SUMS")
        for name in present:
            if name not in listed:
                problems.append(problem("g05-manifest", f"{G05_DIR}/SHA256SUMS does not list {name}"))
                continue
            actual = hashlib.sha256((directory / name).read_bytes()).hexdigest()
            if actual != listed[name]:
                problems.append(problem(
                    "g05-manifest", f"{G05_DIR}/{name} does not match SHA256SUMS (manifest "
                    f"{listed[name][:12]}…, actual {actual[:12]}…) — the file was changed "
                    "after the evidence was written"))
        for name in sorted(listed):
            if name not in present:
                problems.append(problem("g05-manifest", f"{G05_DIR}/SHA256SUMS lists a file "
                                       f"that is missing: {name}"))

    # Every fixed joint sample is replayed by CI and agrees in the recorded run.
    workflow = read_text_safe(root / ".github" / "workflows" / "ci.yml")[0] or ""
    replayed = read_text_safe(directory / "fixed_samples.log")[0] or ""
    for sample in sorted((root / "samples").glob("joint_v3_*.txt")):
        if f"--trace samples/{sample.name}" not in workflow:
            problems.append(problem("g05-sample", f"samples/{sample.name} is not replayed by "
                                   "the joint harness step of .github/workflows/ci.yml"))
        if f"[ok] samples/{sample.name}:" not in replayed:
            problems.append(problem("g05-sample", f"samples/{sample.name} is not an agreeing "
                                   f"line of {G05_DIR}/fixed_samples.log"))

    # The seven result tables of the document are the evidence's.
    sys.path.insert(0, str(root / "tools"))
    import joint_fill_doc  # noqa: E402  — the same check its --check runs

    problems += [problem("g05-doc-table", found)
                 for found in joint_fill_doc.problems(root)]
    return problems


def triple_signature(match: re.Match) -> tuple[str, ...]:
    """The **content** of a "N word, N word, N word" triple.

    Both the whitelist pattern and the generic pattern number their groups
    the same way (1/3/5 = the counts, 2/4/6 = the category names), so the
    signature of the same text is identical in both — that is what makes
    "is this generic triple covered by a whitelist triple?" decidable.
    """
    return tuple(match.group(i) for i in range(1, 7))


def sentence_around(text: str, start: int, end: int) -> str:
    """The sentence of ``text`` that contains the span ``[start, end)``.

    Sentences end at ``.`` / ``!`` / ``?``.  The span is deliberately taken
    on the raw text (not on a stripped copy) so that the offsets of a regex
    match stay valid.
    """
    s0, s1 = sentence_span(text, start, end)
    return text[s0:s1]


def sentence_span(text: str, start: int, end: int) -> tuple[int, int]:
    """The offsets ``(begin, stop)`` of the sentence containing ``[start, end)``."""
    left = -1
    for ch in ".!?":
        pos = text.rfind(ch, 0, start)
        if pos > left:
            left = pos
    right = len(text)
    for ch in ".!?":
        pos = text.find(ch, end)
        if pos != -1 and pos < right:
            right = pos
    return left + 1, right


def category_kinds(cats: list[str]) -> list[str | None]:
    """每个类别名归约到一个**类别族**标签；没有族标签的返回 ``None``。

    族标签按 `CATEGORY_KINDS` 的顺序取第一个命中的：
    unit → property → regression → test → case（中文：单元 / 属性 / 回归 /
    测试 / 用例）。于是「unit test cases」归到 unit，「case classes」归到 case。
    """
    out: list[str | None] = []
    for cat in cats:
        label = None
        for name, rx in CATEGORY_KINDS:
            if rx.search(cat):
                label = name
                break
        out.append(label)
    return out


def is_suite_breakdown(cats: list[str]) -> bool:
    """这三个类别名是不是**测试套件的分解**？

    判据（第十六轮 m-5）：三个类别名**各自**带一个类别族标签，且三个标签
    **互不相同** —— 分解的三类本来就是三类不同的东西。

    同族的三元组不是分解：
      「3 case classes, 2 case groups and 1 case family」  → case/case/case
      「3 unit variants, 2 unit flavors and 1 unit image」  → unit/unit/unit
      「3 单元测试, 2 单元测试 and 1 单元测试」              → unit/unit/unit
    没有族标签的三元组也不是分解：
      「16 benchmarks, 11 suites and 11 oracles」            → 无 / 无 / 无
    """
    kinds = category_kinds(cats)
    if any(k is None for k in kinds):
        return False
    return len(set(kinds)) == 3


def declares_test_count(text: str, match: re.Match) -> bool:
    """这句是否**在三元组之外**声明了测试数。

    第十六轮 m-5：分解自己的那几项也是「N test(s)」的写法
    （「3 test cases, 2 test suites and 1 test batch」）。把它们当成
    「这句声明了测试数」，就会把普通散文判成自相矛盾 ⇒ 误报。
    只有**三元组之外**的声明才算「这句声明了测试数」。
    """
    s0, s1 = sentence_span(text, match.start(), match.end())
    for decl in TEST_COUNT_DECL_RE.finditer(text, s0, s1):
        if match.start() <= decl.start() and decl.end() <= match.end():
            continue    # 这条声明就是分解自己的一项
        return True
    return False


def check_readme_numbers(readme_text: str, root: Path,
                         evidence_dir: Path | None = None,
                         skip_bench_cross_check: bool = False) -> list[str]:
    """The README's benchmark and coverage figures must match the evidence.

    Round seven of the review: changing a benchmark value in the README
    (e.g. "99.99 µs") or a coverage figure (e.g. "15 / 10 / 12") left every
    gate green, because nothing compared the prose with the logs.
    """
    problems: list[str] = []
    prose = strip_code(readme_text)
    evidence = evidence_dir if evidence_dir is not None else (root / "evidence")

    # --- benchmarks: the two sets must be equal, not merely overlapping ---
    #
    # Round eight (M1): a benchmark value depends on the machine's load, so
    # **re-running the evidence necessarily produces a different number**.
    # Comparing the freshly written benchmark against the README would make
    # the evidence script fail on a perfectly healthy tree — which is what
    # happened.  The comparison therefore belongs to the *clean-tree* check
    # (CI, on the committed evidence/), not to the regeneration run; the
    # regeneration run skips it via --skip-bench-cross-check and asks the
    # operator to sync the README instead.
    bench_path = evidence / "bench.log"
    if skip_bench_cross_check:
        pass
    elif bench_path.is_file():
        bench_text, err = read_text_safe(bench_path)
        if bench_text is None:
            problems.append(f"evidence/bench.log: {err}")
        else:
            def norms(text: str) -> set[str]:
                return {
                    f"{a} {u} ± {b} {v}"
                    for a, u, b, v in BENCH_RE.findall(text)
                }

            from_bench = norms(bench_text)
            from_readme = norms(prose)
            if from_bench and from_readme != from_bench:
                problems.append(
                    "the README's benchmark numbers differ from evidence/bench.log: "
                    f"README {sorted(from_readme)} vs evidence {sorted(from_bench)}"
                )
    elif not skip_bench_cross_check:
        problems.append("evidence/bench.log is missing — benchmarks cannot be checked")

    # --- coverage figures: every figure in the log must appear in the prose ---
    cov_path = evidence / "coverage_report.log"
    if cov_path.is_file():
        cov_text, err = read_text_safe(cov_path)
        if cov_text is None:
            problems.append(f"evidence/coverage_report.log: {err}")
        else:
            figures = [f for f in COVERAGE_RE.findall(cov_text) if f]
            missing = [f for f in figures if f not in prose]
            if missing:
                problems.append(
                    "the README does not mention these coverage figures from "
                    f"evidence/coverage_report.log: {missing}"
                )
            # ... and the prose must not invent a "/ 2500" figure of its own.
            prose_frac = set(re.findall(r"\b(\d+) / 2500\b", prose))
            log_frac = {f.split(" / ")[0] for f in figures if " / " in f}
            extra = sorted(prose_frac - log_frac)
            if extra:
                problems.append(
                    f"the README mentions coverage fractions {extra} that are not in "
                    "evidence/coverage_report.log"
                )
    else:
        problems.append(
            "evidence/coverage_report.log is missing — coverage figures cannot be checked"
        )

    # --- 第十一轮 m-8：锚定解析（判据不再依赖「逗号句式」）---
    #
    # 逃逸原理：把分解改写成 `16 unit + 10 property + 11 regression` 之类，
    # 原 BREAKDOWN_RE / GENERIC_BREAKDOWN_RE 都匹配不到 → 分解和**根本没被校验**；
    # 再在别处放一个合法的白名单三元组做诱饵，`matched` 非空，fail-closed 分支也不触发。
    # 现在：从「N tests in total (...)」锚点取三类数目求和，句式怎么改都拦得住。
    anchors = list(ANCHOR_BREAKDOWN_RE.finditer(prose))
    if not anchors:
        problems.append(problem(
            "anchor-missing",
            "the README no longer contains the 'N tests in total (...)' breakdown "
            "anchor - the declared count can no longer be cross-checked against "
            "the three-way sum (fail closed)"))
    for a in anchors:
        total = int(a.group("total"))
        items = ANCHOR_ITEM_RE.findall(a.group("inner"))
        if len(items) != 3:
            problems.append(problem(
                "anchor-items",
                "the README's breakdown anchor "
                f"{a.group(0)[:70]!r} does not list exactly three counts"))
            continue
        nums = [int(n) for n, _ in items]
        if sum(nums) != total:
            problems.append(problem(
                "anchor-sum",
                f"the README's test breakdown {nums} sums to {sum(nums)}, "
                f"but the same sentence declares {total} tests"))
        if total != expected_tests():
            problems.append(problem(
                "anchor-total",
                f"the README's breakdown anchor declares {total} tests, "
                f"but the project declares {expected_tests()} tests"))

    # --- the suite breakdown must add up to the declared count ---
    # Round eight (m3): the old code took only the **first** match, so a
    # correct triple placed early in the document masked a wrong one later on.
    # Every triple is checked now.
    matched = list(BREAKDOWN_RE.finditer(prose))
    for m in matched:
        # 第十二轮：类别名现在**也是捕获组**，所以三个数是第 1/3/5 组。
        nums = [int(m.group(i)) for i in (1, 3, 5)]   # the three counts
        if sum(nums) != expected_tests():
            problems.append(problem(
                "whitelist-sum",
                f"the README's test breakdown {nums} sums to {sum(nums)}, "
                f"but the project declares {expected_tests()} tests"))
    # Round nine (n1): **fail closed**.  If the whitelist pattern matched
    # nothing but a generic "N word, N word, N word" triple exists, the
    # breakdown's category names are outside the whitelist and the sum was
    # never checked — renaming a category must not silently disable the gate.
    #
    # Round ten (n3): the n1 fix above could still be **bypassed with a decoy**.
    # Its fail-closed branch only fires when the whitelist matched *nothing* —
    # so renaming the real breakdown's categories while planting one legal
    # whitelist triple elsewhere kept `matched` non-empty, the branch never
    # ran, and the real breakdown's sum went **completely unchecked**
    # (review mutants N1-e and N1-e2 both exited 0).
    # Fix: judge **every generic triple on its own**.  Each generic match must
    # be covered by a whitelist match with the **same content** (the same three
    # counts and the same three category names — see `triple_signature`).
    # A generic triple that the whitelist does not cover is a triple whose
    # categories are outside the whitelist → its sum is not verified → that is
    # reported.  A decoy therefore cannot hide the real breakdown any more:
    # the real one is itself a generic triple, and it is judged on its own
    # merits.
    generic = list(GENERIC_BREAKDOWN_RE.finditer(prose))
    # 第十二轮 m-6：覆盖关系按**三元组的内容**（三个数 + 三个类别名）判定，
    # 不再按字符区间判定 —— 两个模式的类别名写法一旦不同（单词 vs 两词），
    # 区间就会错位，于是合法的分解会被误报成「类别名越界」。
    covered = {triple_signature(m) for m in matched}
    uncovered = [m for m in generic if triple_signature(m) not in covered]
    #
    # 第十四轮 m-1 / m-2：**和值级判据**；第十六轮 m-5：**类别族判据**。
    #
    # 旧判据（第十二轮 m-5 引入）是**句子级代理**：只有当三元组落在
    # 「声明了测试数的句子里」时，才按「分解的类别名越界」报错。它有两个
    # 相反的毛病（第十三轮复评的 m-1 与 m-2）：
    #
    #   * m-1（漏检）：一句**自相矛盾**的分解，只要所在句子没写「N tests」、
    #     类别名又不是白名单/两词形式，就**整条看不见** → 门禁 exit 0。
    #   * m-2（误报）：一句**完全合规**的陈述
    #     （「The 37 tests are organised as 12 unit suites, 14 property suites
    #     and 11 regression suites.」，和值 = 37 = 声明数）会被判错 → 门禁 exit 3。
    #
    # 新判据：**先看和值，再看作用域**。
    #   1. 和值 == 已声明的测试数 → 这是**合规的陈述**，**不报**
    #      （第十四轮 m-2：判据必须区分「矛盾的分解」与「合规的陈述」）。
    #   2. 和值 != 已声明的测试数 → 这是**矛盾的分解**，**报**；但作用域要分两种：
    #      a. 三个类别名落在**三个不同的类别族**上（unit / property / regression
    #         / test / case，第十六轮 m-5 的 `is_suite_breakdown`）
    #         → 无论所在句子有没有声明测试数，都报（第十四轮 m-1 的兜底条件：
    #         这就是 X4/X7/X8 三只逃逸变异被抓住的原因）。
    #      b. 其余三元组（纯散文）→ 只有在**同一句里、三元组之外**声明了
    #         测试数**时才报（那一句自相矛盾）；否则不阻断（第十二轮 m-5 的
    #         误报面必须保住，第十六轮 m-5 把误报面进一步收窄）。
    #
    # ⚠️ 覆盖边界（README §4.8 照此写）：判据是**类别族 + 和值**的，
    # 因此「把 unit/property/regression 整个换成别的词、同时和值仍然矛盾、
    # 且同一句里没有声明测试数」的分解**不被检查**。
    for m in uncovered:
        nums = [int(m.group(i)) for i in (1, 3, 5)]   # the three counts
        total = sum(nums)
        if total == expected_tests():
            # 合规的陈述：和值与声明的测试数一致 —— 不是缺陷，不阻断。
            continue
        cats = [m.group(i) for i in (2, 4, 6)]
        if is_suite_breakdown(cats):
            kinds = ", ".join(k for k in category_kinds(cats) if k)
            problems.append(problem(
                "category-sum",
                f"the README states a three-way breakdown of the test suite "
                f"whose counts {nums} sum to {total}, but the project declares "
                f"{expected_tests()} tests (the category names {cats} name "
                f"three different kinds of test - {kinds} - and are therefore "
                f"read as a breakdown of the suite, although they are outside "
                f"the whitelist {BREAKDOWN_CATEGORY})"))
        elif declares_test_count(prose, m):
            problems.append(problem(
                "declared-sum",
                f"the README states a three-way breakdown whose counts {nums} "
                f"sum to {total}, but the same sentence declares a test count "
                f"that this breakdown contradicts (the category names {cats} "
                f"are outside the whitelist {BREAKDOWN_CATEGORY})"))
    if not matched:
        # No whitelist triple at all: the breakdown is gone entirely.
        problems.append(problem(
            "breakdown-missing",
            "the README no longer contains a test-suite breakdown — the "
            "declared count can no longer be cross-checked against a sum"))

    return problems


def tail(text: str, lines: int = 8) -> str:
    parts = [ln for ln in text.splitlines() if ln.strip()]
    if not parts:
        return "    (no output)"
    picked = parts[-lines:]
    return "\n".join("    " + ln for ln in picked)


def last_int(pattern: re.Pattern, text: str) -> int | None:
    """The **last** number the pattern matches, or None.

    The last one is the summary line: `moon test` prints its summary at the
    end, and a failing test's own line can contain the words "passed"/"failed"
    before that.
    """
    found = pattern.findall(text)
    return int(found[-1]) if found else None


def check(
    test_log: str,
    moon_exit: int,
    readme: Path,
    expected: int,
    log_path: Path | None = None,
    skip_evidence_checks: bool = False,
    evidence_dir: Path | None = None,
    skip_bench_cross_check: bool = False,
) -> int:
    """Run every consistency check.  Returns the process exit code."""
    # --- 1. did `moon test` even produce a summary? ------------------------
    n_total = last_int(TOTAL_RE, test_log)
    if n_total is None:
        print("error: 'moon test' produced no test summary line.", file=sys.stderr)
        print(
            "       The summary looks like 'Total tests: N, passed: N, failed: N'.",
            file=sys.stderr,
        )
        print(f"       'moon test' exited with {moon_exit}.", file=sys.stderr)
        if log_path is not None:
            print(f"       Full output: {log_path}", file=sys.stderr)
        print("       Last lines of the output:", file=sys.stderr)
        print(tail(test_log), file=sys.stderr)
        print(
            "       NOTE: a missing 'moon.pkg' makes 'moon test' exit 255 — it does\n"
            "       NOT exit 0. A green exit code only happens when the *test\n"
            "       files* are gone while 'moon.pkg' is intact.",
            file=sys.stderr,
        )
        return EXIT_MISMATCH

    n_passed = last_int(PASSED_RE, test_log)
    n_failed = last_int(FAILED_RE, test_log)
    n_passed = 0 if n_passed is None else n_passed
    n_failed = 0 if n_failed is None else n_failed

    # --- 2. the suite ran at all? -----------------------------------------
    if n_total == 0:
        print("error: 'moon test' found 0 tests.", file=sys.stderr)
        print(
            "       A green exit code here does NOT mean the suite ran:", file=sys.stderr
        )
        print(
            "       MoonBit exits 0 when it discovers no test entry (e.g. the test\n"
            "       file was deleted while 'moon.pkg' is still intact).",
            file=sys.stderr,
        )
        if log_path is not None:
            print(f"       Full output: {log_path}", file=sys.stderr)
        return EXIT_MISMATCH

    # --- 3. did every test pass? -------------------------------------------
    # This comes *before* the count check on purpose: when a test really
    # fails, "total=… passed=… failed=…" is the diagnostic that names the
    # problem, and the count may be off as a *consequence* of the failure.
    if n_passed != n_total or n_failed != 0:
        print(
            f"error: 'moon test': total={n_total} passed={n_passed} failed={n_failed}",
            file=sys.stderr,
        )
        print(
            "       The suite did not pass — see the log for the failing test.",
            file=sys.stderr,
        )
        if log_path is not None:
            print(f"       Full output: {log_path}", file=sys.stderr)
        print("       Last lines of the output:", file=sys.stderr)
        print(tail(test_log), file=sys.stderr)
        return EXIT_MISMATCH

    # --- 4. the suite agrees with the declared count? -----------------------
    if n_total != expected:
        print(
            f"error: 'moon test' ran {n_total} tests, but the project declares "
            f"{expected}.",
            file=sys.stderr,
        )
        print(
            "       Either a test file was lost, or the declared count and the\n"
            "       suite disagree.",
            file=sys.stderr,
        )
        if log_path is not None:
            print(f"       Full output: {log_path}", file=sys.stderr)
        return EXIT_MISMATCH

    # --- 5. does the README agree? -----------------------------------------
    if not readme.is_file():
        print(
            f"error: README drift: {readme} does not exist, so the documented test\n"
            "       count can no longer be checked against the suite.",
            file=sys.stderr,
        )
        print(
            "       Restore the README (or pass --readme) — the documentation and\n"
            "       the suite must not drift apart silently.",
            file=sys.stderr,
        )
        return EXIT_MISMATCH

    readme_text, readme_err = read_text_safe(readme)
    if readme_text is None:
        print(f"error: cannot read {readme}: {readme_err}", file=sys.stderr)
        print(
            "       The README is part of the contract this gate checks, so it has\n"
            "       to be readable UTF-8 text.",
            file=sys.stderr,
        )
        return EXIT_ENV

    # Round seven: a declaration inside a fenced example block does not count.
    try:
        prose = strip_code(readme_text)
    except ValueError as exc:
        print(f"error: README drift: {readme}: {exc}", file=sys.stderr)
        return EXIT_MISMATCH
    counts = sorted({int(n) for n in README_COUNT_RE.findall(prose)})
    if not counts:
        print(
            f"error: README drift: {readme} declares no test count in its prose "
            "(no '<N> tests' phrase outside a fenced code block).",
            file=sys.stderr,
        )
        print(
            "       A fenced example is not a declaration: the gate used to accept\n"
            "       one, which let the real declaration be rewritten freely.",
            file=sys.stderr,
        )
        return EXIT_MISMATCH
    if counts != [expected]:
        listed = " ".join(str(c) for c in counts)
        print(
            f"error: README drift: README mentions test counts [{listed}], "
            f"expected only {expected}.",
            file=sys.stderr,
        )
        print(
            "       The document and the suite must declare the same number.",
            file=sys.stderr,
        )
        return EXIT_MISMATCH

    # --- round seven: the evidence must match this tree, and the README's
    # --- numbers must match the evidence. ---------------------------------
    # ``--skip-evidence-checks`` is used by the evidence script's *first*
    # pass: at that moment the logs on disk are still the previous run's, so
    # comparing them with the current sources would fail by construction.
    # The script runs the full check again at the very end.
    if not skip_evidence_checks:
        root = readme.parent
        ev_dir = evidence_dir if evidence_dir is not None else (root / "evidence")
        extra_problems = (
            check_evidence_fingerprint(root, ev_dir)
            + check_evidence_manifest(ev_dir)
            + check_readme_numbers(readme_text, root, ev_dir, skip_bench_cross_check)
        )
        if extra_problems:
            print("error: the recorded evidence and the README disagree:", file=sys.stderr)
            for p in extra_problems:
                print(f"  - {p}", file=sys.stderr)
            print(
                "       Re-run tools/regenerate_evidence.sh after changing the "
                "sources, and keep the README's numbers in step with it.",
                file=sys.stderr,
            )
        # The G05 evidence lives in the repository whatever --evidence-dir
        # points at (the evidence script passes its own output directory).
        g05_problems = check_g05_evidence(root)
        if g05_problems:
            print("error: the G05 evidence (evidence/g05) disagrees with the tree:",
                  file=sys.stderr)
            for p in g05_problems:
                print(f"  - {p}", file=sys.stderr)
            print(
                "       Re-run bash tools/regenerate_g05_evidence.sh after changing the "
                "sources; it also refills the result tables of "
                "docs/G05_JOINT_RELIABILITY.md.  A new fixed sample must be listed in "
                "the joint harness step of .github/workflows/ci.yml.",
                file=sys.stderr,
            )
        if extra_problems or g05_problems:
            return EXIT_MISMATCH

    print(
        f"    [assert] moon test: {n_total} tests, {n_passed} passed, "
        f"{n_failed} failed (README agrees)"
    )
    return EXIT_OK


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Assert that the suite, the declared count and the README agree."
    )
    parser.add_argument(
        "--test-log",
        default=None,
        help="file holding the `moon test` output (default: run `moon test`)",
    )
    parser.add_argument(
        "--moon-exit",
        type=int,
        default=None,
        help="exit code of the `moon test` run (default: 0, or the real one)",
    )
    parser.add_argument(
        "--expected",
        type=int,
        default=None,
        help="the declared number of tests (default: EXPECTED_TESTS or 52)",
    )
    parser.add_argument(
        "--readme",
        default=None,
        help="README to cross-check (default: <project root>/README.md)",
    )
    parser.add_argument(
        "--print-expected",
        action="store_true",
        help="print the declared number of tests and exit",
    )
    parser.add_argument(
        "--evidence-dir",
        default=None,
        help=(
            "directory holding the evidence to check (default: <project root>/evidence). "
            "The evidence script passes its own output directory so that the freshness "
            "check looks at the files it has just written, not at the previous run's."
        ),
    )
    parser.add_argument(
        "--skip-bench-cross-check",
        action="store_true",
        help=(
            "do not require the README's benchmark figures to equal the recorded ones. "
            "A benchmark value depends on the machine's load, so a re-run necessarily "
            "produces a different number; the regeneration run skips this comparison "
            "and asks the operator to sync the README instead."
        ),
    )
    parser.add_argument(
        "--skip-evidence-checks",
        action="store_true",
        help=(
            "only check the suite, the declared count and the README's prose "
            "declaration; skip the evidence-freshness and README-vs-evidence "
            "cross-checks (used by the evidence script's first pass, when the "
            "logs on disk are still the previous run's)"
        ),
    )
    args = parser.parse_args(argv)

    if args.print_expected:
        print(expected_tests())
        return EXIT_OK

    expected = args.expected if args.expected is not None else expected_tests()
    readme = Path(args.readme) if args.readme else project_root() / "README.md"

    if args.test_log:
        path = Path(args.test_log)
        if not path.is_file():
            print(f"error: test log {path} does not exist.", file=sys.stderr)
            return EXIT_ENV
        text = path.read_text(encoding="utf-8", errors="replace")
        moon_exit = args.moon_exit if args.moon_exit is not None else 0
        log_path: Path | None = path
    else:
        text, moon_exit = run_moon_test()
        if args.moon_exit is not None:
            moon_exit = args.moon_exit
        log_path = None

    return check(
        text,
        moon_exit,
        readme,
        expected,
        log_path,
        skip_evidence_checks=args.skip_evidence_checks,
        evidence_dir=Path(args.evidence_dir) if args.evidence_dir else None,
        skip_bench_cross_check=args.skip_bench_cross_check,
    )


if __name__ == "__main__":
    sys.exit(main())
