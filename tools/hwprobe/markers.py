#!/usr/bin/env python3
"""markers.py - split a probe capture by its BEGIN:/END: section markers (imported, not run).

A marker must start its own line and be alone on it.
"""

from __future__ import annotations

import re

BEGIN_RE = re.compile(r"\s*BEGIN:([A-Z0-9]+)\s*$")
END_RE = re.compile(r"\s*END:([A-Z0-9]+)\s*$")


def sections(text: str) -> tuple[dict[str, list[str]], list[str], list[str]]:
    found: dict[str, list[str]] = {}
    opens: list[str] = []
    closes: list[str] = []
    cur: str | None = None
    for line in text.splitlines():
        m = BEGIN_RE.match(line)
        if m:
            cur = m.group(1)
            opens.append(cur)
            found.setdefault(cur, [])
            continue
        m = END_RE.match(line)
        if m:
            closes.append(m.group(1))
            cur = None
            continue
        if cur is not None:
            found[cur].append(line)
    return found, opens, closes


def hung(opens: list[str], closes: list[str]) -> list[str]:
    closed = set(closes)
    return [o for o in opens if o not in closed]
