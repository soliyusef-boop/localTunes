# Design Review: `localTunes` (iOS App & Web Workbench)

### Summary
`localTunes` pairs a native SwiftUI iOS client with a low-clutter web studio at `https://localtunes.soliman.cfd`, anchored in a single Apple Music Crimson accent (`#C9183B`) on Apple semantic grouped surfaces. Every interactive control meets mobile 44 pt touch targets, every light and dark text/surface pair exceeds the 4.5:1 WCAG floor, and translucent Liquid Glass blur is strictly isolated to floating navigation/player chrome. **Overall rating: Excellent.**

**Design thesis:** A precision pocket mastering deck for local audio, video, and YouTube links — one quiet rail for sideloading and bridge setup, one dominant interactive workbench for MP3 conversion and tagging.

---

### Craft Notes
- **Point of view & signature element:** On iOS, the floating `.ultraThinMaterial` mini-player docked above the system tab bar alongside a crimson-disc acoustic icon. On the web, an asymmetric 38% / 62% desktop split (`@media (min-width: 900px)`) that keeps sideloading specs compact on the left while dedicating the dominant cell to live conversion and `yt-dlp` extraction.
- **Typography:** Native Apple system stack (`-apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", "Plus Jakarta Sans", "Helvetica Neue", Arial, sans-serif`) and `ui-monospace` for terminal commands (`typography.md › Using system fonts`).
- **Color restraint:** Maximum three semantic roles (grouped surface, neutral label ink, one crimson accent) with automatic light/dark adaptation (`dark-mode.md › Dark Mode colors`). Zero decorative gradients or status badges.

---

### Computed Contrast Verification (`scripts/verify_design.py`)

All values below are **Computed** using alpha-compositing (`a × fg + (1 − a) × bg`) and sRGB linearization (`web-build.md › Verify`):

| Surface / Pair | Mode | Foreground | Background | Ratio | Target |
| --- | --- | --- | --- | --- | --- |
| Primary label on cell | Light | `#000000` | `#FFFFFF` | **21.00:1** | ≥ 4.5:1 |
| Primary label on grouped | Light | `#000000` | `#F2F2F7` | **18.82:1** | ≥ 4.5:1 |
| Secondary label on cell | Light | `rgba(60,60,67,0.75)` | `#FFFFFF` | **5.16:1** | ≥ 4.5:1 |
| Secondary label on grouped | Light | `rgba(60,60,67,0.75)` | `#F2F2F7` | **4.85:1** | ≥ 4.5:1 |
| Placeholder on fill | Light | `rgba(60,60,67,0.76)` | `#EFEFF0` | **4.89:1** | ≥ 4.5:1 |
| White on prominent accent | Light/Dark | `#FFFFFF` | `#C9183B` | **5.71:1** | ≥ 4.5:1 |
| Accent text on cell | Light | `#B01231` | `#FFFFFF` | **7.05:1** | ≥ 4.5:1 |
| Primary label on cell | Dark | `#FFFFFF` | `#1C1C1E` | **17.01:1** | ≥ 4.5:1 |
| Secondary label on cell | Dark | `rgba(235,235,245,0.72)` | `#1C1C1E` | **7.99:1** | ≥ 4.5:1 |
| Placeholder on fill | Dark | `rgba(235,235,245,0.68)` | `#28282C` | **6.56:1** | ≥ 4.5:1 |
| Accent text on cell | Dark | `#FF708C` | `#1C1C1E` | **6.44:1** | ≥ 4.5:1 |

---

### What Works (HIG Citations)
- **System navigation & modality:** `TabView` with 4 top-level tabs (`Library`, `Import`, `YouTube`, `Sync`) and `.insetGrouped` lists (`tab-bars.md › Best practices`, `lists-and-tables.md`). Resizable `TrackEditorSheet` uses `.presentationDetents([.medium, .large])` and `.presentationDragIndicator(.visible)` (`sheets.md`).
- **Accessibility & hit regions:** Every button and segmented control maintains ≥ 44×44 px / 44×44 pt hit areas (`accessibility.md › Mobility`, `buttons.md › Best practices`), icon-only controls carry `.accessibilityLabel(...)`, and both `@Environment(\.accessibilityReduceTransparency)` (iOS) and `@media (prefers-reduced-motion)` / `prefers-reduced-transparency` / `prefers-contrast: more` (Web) are respected (`materials.md › Liquid Glass`).
- **No manual theme switch:** Appearance adapts automatically to iOS and browser color schemes (`dark-mode.md`).
