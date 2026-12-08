# KenarNevis (کنارنویس)

A **macOS-native** (`macOS 15 Sequoia+`, with Liquid Glass support on `macOS 26 Tahoe`) screen-edge Bento note utility combining an authoritative **Rust core (`crates/kenarnevis-core`)** with a **SwiftUI + AppKit `NSPanel`** interface and first-class **Persian / RTL** typography.

## Highlights

- **Screen-Edge Sliding Panel:** Glides smoothly over regular windows and Full-Screen Spaces from the Right or Left edge via the screen-edge **OpenBar**, global shortcut (`⌃⌥⌘Space` default), or Menu Bar icon. Auto-hides on outside click unless **Keep Open** is pinned.
- **Minimal 2-Column BentoGrid & Folders:** Lightweight folders inside `~/Documents/KenarNevis/` (user-configurable), each packing `1×1`, `2×1`, and `2×2` note blocks without overlap while anchoring pinned notes at the top.
- **Dual-Editable Modes & Smart Copy (`⌘E`):** Switch any block in place between directly editable **Rendered** view (`⌘C` copies clean stripped plain text) and directly editable **Markdown Format** view (`⌘C` copies raw Markdown).
- **Persian / RTL & Local Fonts:** Bundled `Vazirmatn` plus full enumeration of installed local macOS fonts via CoreText cascade lists (Persian primary + Latin fallback), per-paragraph RTL/LTR detection, per-block font/direction overrides, bilingual `FA`/`EN` chrome, Jalali calendar dates, and Persian (`۰–۹`) numerals.

## Build & Run

```bash
# 1. Build Rust core static library & generate UniFFI Swift bindings
./scripts/build-core.sh

# 2. Run Rust + Swift test suites
cargo test
swift test --package-path macos

# 3. Build dist/KenarNevis.app and launch it
./scripts/build-app.sh
open dist/KenarNevis.app
```

## Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌃⌥⌘Space` | Summon / hide `EdgeSidebar` globally (configurable in Settings) |
| `⌘N` | Create a new `NoteBlock` in the active `Folder` |
| `⌘E` | Toggle focused `NoteBlock` between **Rendered** and **Markdown Format** |
| `⌘F` | Focus instant search |
| `⌘C` | Mode-aware copy (stripped plain text in **Rendered**, raw Markdown in **Markdown Format**) |
| `⌘,` | Open Settings |
| `Esc` | Clear search / dismiss `EdgeSidebar` (when not pinned open) |
