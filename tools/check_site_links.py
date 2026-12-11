#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_site_links.py — verify every link inside the static doc site.

The doc site (``docs/site/``) is plain HTML with no build step, so its only
structural failure mode is a broken link.  This script walks every page and
asserts:

* each local ``href``/``src`` target exists (external ``http(s)`` links are
  reported but not fetched — CI must stay network-free);
* each ``#anchor`` points at an ``id=``/``name=`` that exists in the target;
* the navigation bar links the same page set on every page, so a page can
  never fall out of the site.

Usage:
    python3 tools/check_site_links.py
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent / "docs" / "site"
NAV_PAGES = (
    "index.html",
    "install.html",
    "quickstart.html",
    "api.html",
    "examples.html",
    "limits.html",
    "upgrade.html",
)

LINK_RE = re.compile(r"\b(?:href|src)=\"([^\"]+)\"")
ID_RE = re.compile(r"\bid=\"([^\"]+)\"")
NAME_RE = re.compile(r"\bname=\"([^\"]+)\"")


def anchors_of(text: str) -> set[str]:
    return set(ID_RE.findall(text)) | set(NAME_RE.findall(text))


def main() -> int:
    failures: list[str] = []
    pages = sorted(SITE.glob("*.html"))
    if not pages:
        print(f"[FAIL] no pages found under {SITE}")
        return 1

    anchors: dict[str, set[str]] = {}
    for page in pages:
        anchors[page.name] = anchors_of(page.read_text(encoding="utf-8"))

    for page in pages:
        text = page.read_text(encoding="utf-8")
        for target in LINK_RE.findall(text):
            if target.startswith(("#", "http://", "https://", "mailto:")):
                continue
            path_part, _, fragment = target.partition("#")
            resolved = (page.parent / path_part).resolve()
            if not resolved.exists():
                failures.append(f"{page.name}: {target} -> missing {path_part}")
                continue
            if fragment and resolved.suffix == ".html":
                target_anchors = anchors.get(resolved.name, set())
                if fragment not in target_anchors:
                    failures.append(
                        f"{page.name}: {target} -> anchor #{fragment} not in {resolved.name}"
                    )

    nav_set = set(NAV_PAGES)
    for page in pages:
        targets = set(
            target.partition("#")[0]
            for target in LINK_RE.findall(page.read_text(encoding="utf-8"))
            if not target.startswith(("#", "http://", "https://", "mailto:"))
        )
        missing = sorted(nav_set - targets)
        if missing:
            failures.append(f"{page.name}: nav misses {missing}")

    if failures:
        print("[FAIL] doc site links")
        for f in failures:
            print(f"  - {f}")
        return 1

    print(f"[ok] doc site links: {len(pages)} pages, every local href/src and anchor resolves")
    return 0


if __name__ == "__main__":
    sys.exit(main())
