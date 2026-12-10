#!/usr/bin/env python3
"""
Generate layered Apple HIG app icons and web favicons for localTunes.
Design: Deep obsidian surface with concentric Crimson Audio Disc, brushed inner ring,
and precision waveform notch. Zero text, centered composition, layered shapes.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
APPICON_DIR = ROOT / "ios" / "LocalTunes" / "Assets.xcassets" / "AppIcon.appiconset"
ACCENT_DIR = ROOT / "ios" / "LocalTunes" / "Assets.xcassets" / "AccentColor.colorset"
STATIC_DIR = ROOT / "server" / "static"


def draw_icon(size: int = 1024, mask_squircle: bool = False) -> Image.Image:
    # Render at 2x supersampling for crisp anti-aliased edges
    s = size * 2
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Background obsidian radial-like stepped tone
    bg = Image.new("RGBA", (s, s), (17, 17, 20, 255))
    bg_draw = ImageDraw.Draw(bg)
    cx, cy = s // 2, s // 2
    # Subtle warm studio vignette (no neon/purple)
    for step in range(40, 0, -1):
        r = int((s * 0.68) * (step / 40.0))
        t = 1.0 - (step / 40.0)
        v_r = int(17 + 16 * t)
        v_g = int(17 + 10 * t)
        v_b = int(20 + 12 * t)
        bg_draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(v_r, v_g, v_b, 255))

    if mask_squircle:
        mask = Image.new("L", (s, s), 0)
        md = ImageDraw.Draw(mask)
        radius = int(s * 0.2237)
        md.rounded_rectangle([0, 0, s, s], radius=radius, fill=255)
        img.paste(bg, (0, 0), mask)
    else:
        img = bg
        draw = ImageDraw.Draw(img)

    draw = ImageDraw.Draw(img)

    # Outer precision vinyl / studio ring (subtle metallic edge)
    r_outer = int(s * 0.365)
    draw.ellipse(
        [cx - r_outer, cy - r_outer, cx + r_outer, cy + r_outer],
        fill=(28, 28, 33, 255),
        outline=(72, 72, 78, 220),
        width=max(2, int(s * 0.005)),
    )

    # Subtle concentric groove rings
    for factor, alpha in [(0.33, 95), (0.295, 70), (0.26, 55)]:
        rg = int(s * factor)
        draw.ellipse(
            [cx - rg, cy - rg, cx + rg, cy + rg],
            outline=(140, 140, 150, alpha),
            width=max(1, int(s * 0.0022)),
        )

    # Crimson core disc (Apple Music Crimson #C9183B -> #E22349)
    r_disc = int(s * 0.215)
    disc_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    dd = ImageDraw.Draw(disc_layer)
    dd.ellipse([cx - r_disc, cy - r_disc, cx + r_disc, cy + r_disc], fill=(201, 24, 59, 255))
    # Subtle top specular highlight crescent
    r_hi = int(r_disc * 0.94)
    dd.arc(
        [cx - r_hi, cy - r_hi, cx + r_hi, cy + r_hi],
        start=210,
        end=330,
        fill=(255, 165, 180, 140),
        width=max(2, int(s * 0.006)),
    )
    img = Image.alpha_composite(img, disc_layer)

    # Precision 5-bar symmetrical acoustic waveform carved in crisp white
    bar_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bar_layer)
    bar_w = int(s * 0.026)
    gap = int(s * 0.020)
    heights = [0.075, 0.145, 0.210, 0.145, 0.075]
    total_w = len(heights) * bar_w + (len(heights) - 1) * gap
    start_x = cx - total_w // 2
    for i, h_frac in enumerate(heights):
        bh = int(s * h_frac)
        x0 = start_x + i * (bar_w + gap)
        y0 = cy - bh // 2
        bd.rounded_rectangle(
            [x0, y0, x0 + bar_w, y0 + bh],
            radius=bar_w // 2,
            fill=(255, 255, 255, 255),
        )
    img = Image.alpha_composite(img, bar_layer)

    return img.resize((size, size), Image.Resampling.LANCZOS)


def main() -> None:
    APPICON_DIR.mkdir(parents=True, exist_ok=True)
    ACCENT_DIR.mkdir(parents=True, exist_ok=True)
    STATIC_DIR.mkdir(parents=True, exist_ok=True)

    # Apple iOS AppIcon sizes (no alpha for AppIcon PNGs)
    master = draw_icon(1024, mask_squircle=False).convert("RGB")
    icon_specs = [
        ("icon_40.png", 40, "20x20", "iphone", "2x"),
        ("icon_60.png", 60, "20x20", "iphone", "3x"),
        ("icon_58.png", 58, "29x29", "iphone", "2x"),
        ("icon_87.png", 87, "29x29", "iphone", "3x"),
        ("icon_80.png", 80, "40x40", "iphone", "2x"),
        ("icon_120.png", 120, "40x40", "iphone", "3x"),
        ("icon_120_app.png", 120, "60x60", "iphone", "2x"),
        ("icon_180.png", 180, "60x60", "iphone", "3x"),
        ("icon_76.png", 76, "76x76", "ipad", "1x"),
        ("icon_152.png", 152, "76x76", "ipad", "2x"),
        ("icon_167.png", 167, "83.5x83.5", "ipad", "2x"),
        ("icon_1024.png", 1024, "1024x1024", "ios-marketing", "1x"),
    ]

    images_json = []
    for filename, px, pt, idiom, scale in icon_specs:
        resized = master.resize((px, px), Image.Resampling.LANCZOS)
        resized.save(APPICON_DIR / filename, format="PNG", optimize=True)
        images_json.append(
            {
                "filename": filename,
                "idiom": idiom,
                "scale": scale,
                "size": pt,
            }
        )

    (APPICON_DIR / "Contents.json").write_text(
        json.dumps({"images": images_json, "info": {"author": "xcode", "version": 1}}, indent=2)
        + "\n",
        encoding="utf-8",
    )

    # AccentColor asset (Apple Music Crimson #C9183B light, #FF375F dark)
    accent_json = {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0.231", "green": "0.094", "red": "0.788"},
                },
                "idiom": "universal",
            },
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0.373", "green": "0.216", "red": "1.000"},
                },
                "idiom": "universal",
            },
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (ACCENT_DIR / "Contents.json").write_text(json.dumps(accent_json, indent=2) + "\n", encoding="utf-8")

    # Web squircle icons (with transparent corners)
    web_512 = draw_icon(512, mask_squircle=True)
    web_512.save(STATIC_DIR / "icon-512.png", format="PNG", optimize=True)
    web_512.resize((180, 180), Image.Resampling.LANCZOS).save(
        STATIC_DIR / "icon-180.png", format="PNG", optimize=True
    )
    web_512.resize((64, 64), Image.Resampling.LANCZOS).save(
        STATIC_DIR / "favicon.png", format="PNG", optimize=True
    )
    print("Generated AppIcon set and web icons cleanly.")


if __name__ == "__main__":
    main()
