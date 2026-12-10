# Design Review: `localTunes` (Apple Liquid Glass & Studio Overhaul)

### Summary
`localTunes` applies Apple's iOS 26 / macOS Tahoe **Liquid Glass** two-layer architecture (`liquid-glass.md`) across both the native SwiftUI iOS client and the web studio at `https://localtunes.soliman.cfd`. Translucent glass (`backdrop-filter: blur(32–40px) saturate(185–190%)`, directional optical specular rim) is isolated strictly to floating navigation, segmented controls, the mastering deck shell, and the custom now-playing dock, resting over a warm acoustic studio canvas so light and crimson luminance refract naturally. **Overall rating: Excellent.**

**Design thesis:** A tactile acoustic mastering deck and one-time iOS sideload dock — zero browser-default form widgets, zero uppercase eyebrow noise, and 100% standalone PC-free sync clarity.

---

### Craft & Restraint Decisions (Anthropic `frontend-design` + `unslop`)
- **Two-layer Liquid Glass hierarchy (`liquid-glass.md › The two layers`):**
  - **Functional layer:** Floating top capsule navigation bar (`border-radius: 999px`), animated sliding glass segmented control (`Convert file` / `YouTube` / `On-device sync`), and floating bottom now-playing mini-player dock (iOS `LiquidGlassTabDock` + `MiniPlayerBar`).
  - **Content layer:** Warm alabaster (`#F5F5F7`) / obsidian (`#08080A`) canvas with diffused crimson & amber studio light orbs behind glass, plus crisp inset-grouped input rows and a spinning SVG vinyl drop platter.
- **Eliminated generic defaults:** Removed `<select>` dropdowns (replaced with custom `radiogroup` bitrate pills), removed browser `<audio controls>` (replaced with a custom Liquid Glass scrubbed mini-player dock), removed ALL-CAPS tracked labels, and removed middle-dot chains.
- **Typography:** Apple system font stack paired with `Plus Jakarta Sans` and `IBM Plex Mono` (`tabular-nums` for durations, file sizes, and `10.7.0.1:62078`).

---

### Computed Contrast Verification (`scripts/verify_design.py`)

All values below are **Computed** using alpha-compositing (`a × fg + (1 − a) × bg`) and sRGB linearization (`web-build.md › Verify`):

| Surface / Pair | Mode | Foreground | Background | Ratio | Target |
| --- | --- | --- | --- | --- | --- |
| Primary ink on canvas | Light | `#0A0A0C` | `#F5F5F7` | **18.17:1** | ≥ 4.5:1 |
| Secondary ink on glass panel | Light | `rgba(28,28,32,0.74)` | `#FCFCFD` | **7.11:1** | ≥ 4.5:1 |
| Secondary ink on canvas | Light | `rgba(28,28,32,0.74)` | `#F5F5F7` | **6.88:1** | ≥ 4.5:1 |
| Placeholder on field | Light | `rgba(28,28,32,0.68)` | `#FDFDFE` | **5.80:1** | ≥ 4.5:1 |
| White on prominent accent | Light/Dark | `#FFFFFF` | `#C9183B` | **5.71:1** | ≥ 4.5:1 |
| Accent text on canvas | Light | `#AB1130` | `#F5F5F7` | **6.76:1** | ≥ 4.5:1 |
| Primary ink on canvas | Dark | `#F7F7FA` | `#08080A` | **18.71:1** | ≥ 4.5:1 |
| Secondary ink on glass panel | Dark | `rgba(235,235,245,0.74)` | `#161619` | **8.73:1** | ≥ 4.5:1 |
| Placeholder on field | Dark | `rgba(235,235,245,0.68)` | `#1C1C20` | **7.26:1** | ≥ 4.5:1 |
| Accent text on glass panel | Dark | `#FF708C` | `#161619` | **6.83:1** | ≥ 4.5:1 |

---

### Accessibility & HIG Compliance
- Every button and radio pill meets mobile ≥ 44×44 px / 44×44 pt touch targets (`accessibility.md › Mobility`).
- `@media (prefers-reduced-motion: reduce)` and SwiftUI `@Environment(\.accessibilityReduceMotion)` disable disc rotation and spring transitions.
- `@media (prefers-reduced-transparency: reduce)` and SwiftUI `@Environment(\.accessibilityReduceTransparency)` fall back cleanly to opaque semantic backgrounds (`liquid-glass.md › Review checklist`).
- `@media (prefers-contrast: more)` raises ink and hairline opacity automatically.
