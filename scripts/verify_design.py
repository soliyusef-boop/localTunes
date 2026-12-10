#!/usr/bin/env python3
"""
Automated Apple HIG Contrast & Anti-AI-Slop Verification for localTunes.
Implements the alpha-blend + sRGB linearization formula from dickwu/apple-design-skill.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CSS_PATH = ROOT / "server" / "static" / "styles.css"
HTML_PATH = ROOT / "server" / "static" / "index.html"


def blend(fg: tuple[int, int, int, float], bg: tuple[int, int, int]) -> tuple[float, float, float]:
    a = fg[3]
    return (
        a * fg[0] + (1.0 - a) * bg[0],
        a * fg[1] + (1.0 - a) * bg[1],
        a * fg[2] + (1.0 - a) * bg[2],
    )


def luminance(rgb: tuple[float, float, float]) -> float:
    def lin(v: float) -> float:
        c = v / 255.0
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (lin(x) for x in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast_ratio(fg: tuple[int, int, int, float], bg: tuple[int, int, int]) -> float:
    fg_rgb = blend(fg, bg)
    l1 = luminance(fg_rgb)
    l2 = luminance((float(bg[0]), float(bg[1]), float(bg[2])))
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)


def check_contrasts() -> bool:
    pairs = [
        # Light mode
        ("Light: --label on --bg-cell", (0, 0, 0, 1.0), (255, 255, 255)),
        ("Light: --label on --bg-grouped", (0, 0, 0, 1.0), (242, 242, 247)),
        ("Light: --label-2 on --bg-cell", (60, 60, 67, 0.75), (255, 255, 255)),
        ("Light: --label-2 on --bg-grouped", (60, 60, 67, 0.75), (242, 242, 247)),
        ("Light: --placeholder on --fill-2/#fff", (60, 60, 67, 0.76), (239, 239, 240)),
        ("Light: #FFFFFF on --accent-fill (#C9183B)", (255, 255, 255, 1.0), (201, 24, 59)),
        ("Light: --accent-text (#B01231) on --bg-cell", (176, 18, 49, 1.0), (255, 255, 255)),
        ("Light: --accent-text (#B01231) on --accent-tint/#fff", (176, 18, 49, 1.0), (249, 230, 233)),
        # Dark mode
        ("Dark: --label on --bg-cell (#1C1C1E)", (255, 255, 255, 1.0), (28, 28, 30)),
        ("Dark: --label on --bg-grouped (#000000)", (255, 255, 255, 1.0), (0, 0, 0)),
        ("Dark: --label-2 on --bg-cell (#1C1C1E)", (235, 235, 245, 0.72), (28, 28, 30)),
        ("Dark: --label-2 on --bg-grouped (#000000)", (235, 235, 245, 0.72), (0, 0, 0)),
        ("Dark: --placeholder on --fill-2/#1C1C1E", (235, 235, 245, 0.68), (40, 40, 44)),
        ("Dark: #FFFFFF on --accent-fill (#C9183B)", (255, 255, 255, 1.0), (201, 24, 59)),
        ("Dark: --accent-text (#FF708C) on --bg-cell (#1C1C1E)", (255, 112, 140, 1.0), (28, 28, 30)),
        ("Dark: --accent-text (#FF708C) on --accent-tint/#1C1C1E", (255, 112, 140, 1.0), (64, 32, 40)),
    ]

    all_ok = True
    print("=== WCAG 2.x Contrast Verification (Target >= 4.50:1) ===")
    for label, fg, bg in pairs:
        ratio = contrast_ratio(fg, bg)
        ok = ratio >= 4.5
        if not ok:
            all_ok = False
        mark = "PASS" if ok else "FAIL"
        print(f"  [{mark}] {label:<54} {ratio:.2f}:1")
    return all_ok


def check_anti_slop() -> bool:
    css = CSS_PATH.read_text(encoding="utf-8")
    html = HTML_PATH.read_text(encoding="utf-8")
    combined = css + "\n" + html

    forbidden = [
        ("Banned font Inter", r"\bInter\b"),
        ("Banned font Roboto", r"\bRoboto\b"),
        ("Banned font Fraunces", r"\bFraunces\b"),
        ("CSS gradient", r"linear-gradient|radial-gradient"),
        ("AI-slop badge", r"AI-Powered|BETA"),
    ]
    ok = True
    print("\n=== Anti-AI-Slop & HIG Token Check ===")
    for name, pattern in forbidden:
        if re.search(pattern, combined, re.IGNORECASE):
            print(f"  [FAIL] Found {name}")
            ok = False
        else:
            print(f"  [PASS] Clean: {name}")
    return ok


if __name__ == "__main__":
    ok1 = check_contrasts()
    ok2 = check_anti_slop()
    sys.exit(0 if (ok1 and ok2) else 1)
