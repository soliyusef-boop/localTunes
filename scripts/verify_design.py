#!/usr/bin/env python3
"""
Automated Apple Liquid Glass & Anthropic Frontend Design Verification for localTunes.
Checks WCAG 2.x >= 4.5:1 contrast across light/dark surfaces and enforces strict anti-slop rules.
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
        # Light mode (canvas #F5F5F7, glass panel 72% white over #F5F5F7 -> ~#FCFCFD)
        ("Light: --ink on --canvas (#F5F5F7)", (10, 10, 12, 1.0), (245, 245, 247)),
        ("Light: --ink-2 on glass panel (#FCFCFD)", (28, 28, 32, 0.74), (252, 252, 253)),
        ("Light: --ink-2 on --canvas (#F5F5F7)", (28, 28, 32, 0.74), (245, 245, 247)),
        ("Light: --placeholder on field (#FDFDFE)", (28, 28, 32, 0.68), (253, 253, 254)),
        ("Light: #FFFFFF on --accent-fill (#C9183B)", (255, 255, 255, 1.0), (201, 24, 59)),
        ("Light: --accent-text (#AB1130) on --canvas", (171, 17, 48, 1.0), (245, 245, 247)),
        ("Light: --accent-text (#AB1130) on --accent-tint", (171, 17, 48, 1.0), (241, 224, 229)),
        # Dark mode (canvas #08080A, glass panel 74% #1A1A1E over #08080A -> ~#161619)
        ("Dark: --ink on --canvas (#08080A)", (247, 247, 250, 1.0), (8, 8, 10)),
        ("Dark: --ink-2 on glass panel (#161619)", (235, 235, 245, 0.74), (22, 22, 25)),
        ("Dark: --ink-2 on --canvas (#08080A)", (235, 235, 245, 0.74), (8, 8, 10)),
        ("Dark: --placeholder on field (#1C1C20)", (235, 235, 245, 0.68), (28, 28, 32)),
        ("Dark: #FFFFFF on --accent-fill (#C9183B)", (255, 255, 255, 1.0), (201, 24, 59)),
        ("Dark: --accent-text (#FF708C) on glass (#161619)", (255, 112, 140, 1.0), (22, 22, 25)),
        ("Dark: --accent-text (#FF708C) on --accent-tint", (255, 112, 140, 1.0), (48, 24, 32)),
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
        ("CSS linear/radial gradient", r"linear-gradient|radial-gradient"),
        ("AI-slop badge", r"AI-Powered|BETA"),
        ("Uppercase text-transform", r"text-transform:\s*uppercase"),
        ("Default browser <select>", r"<select\b"),
        ("Default browser <audio controls>", r"<audio[^>]*controls"),
        ("Middle-dot slop chain", r"·"),
    ]
    ok = True
    print("\n=== Anti-AI-Slop & Liquid Glass Verification ===")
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
