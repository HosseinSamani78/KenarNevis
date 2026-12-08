# Coding Standards (Judgement Calls)

Mechanical checks—Rust formatting (`cargo fmt --check`), static lints (`cargo clippy --all-targets -- -D warnings`), Swift compilation/tests (`swift test`), and `GLOSSARY.md` `_Avoid_` checks (`node scripts/check-glossary.mjs`)—are enforced automatically by `.githooks/pre-commit` and `.github/workflows/test.yml`.

This document covers **architectural and stylistic judgement calls** that require human or reviewer context rather than regex rules.

---

## 1. State Ownership & Optimistic UI (`ADR-0002`)

Under [ADR-0002](docs/adr/0002-rust-authoritative-core-via-uniffi.md), `crates/kenarnevis-core` owns all durable mutable state; the macOS SwiftUI/AppKit layer reflects snapshots returned across `CoreBridge`.

- **Default rule:** Mutate **Vault**, **Folder**, **NoteBlock**, **BentoGrid**, and settings state through `CoreBridge` and update Swift observable state from the returned authoritative snapshot.
- **When ephemeral local state is allowed:**
  1. **Continuous drag-reorder gestures** in SwiftUI `BentoGridView`: hold an ephemeral drag offset/hover target locally while the pointer is down, then commit once via `CoreBridge` on drop so Rust computes collision-free **GridSlot**s.
  2. **Active keystroke buffer** inside `DualModeTextView`: buffer live `NSTextView` typing locally with short debounce/focus-exit flush to `CoreBridge` so 120fps CoreText input and IME composition are never interrupted mid-glyph.

---

## 2. Domain Language Judgement Calls (`GLOSSARY.md`)

`node scripts/check-glossary.mjs` mechanically catches `_Avoid_` synonyms from [GLOSSARY.md](GLOSSARY.md) (`Widget`, `TauriBridge`, `IPC`, `Dashboard`, `FontStack`, `SplitEditor`, etc.).

- Keep domain types and identifiers aligned with `GLOSSARY.md` (`Vault`, `Folder`, `NoteBlock`, `BentoGrid`, `BlockSize`, `GridSlot`, `BlockEditMode`, `EdgeSidebar`, `OpenBar`, `FontPairing`, `CoreBridge`).
- **Suppressing mechanical false positives:** `// glossary-ignore: <reason>` (inline or on the preceding line) is permitted only when an Apple SDK symbol, external dependency, or test fixture genuinely collides with a banned token. Never use it to silence domain drift.

---

## 3. Testing & Assertion Quality (`docs/testing-strategy.md`)

- **Descriptive `assert_eq!` / `assert!` messages in Rust and `#expect` / `XCTAssert*` messages in Swift:** Include contextual failure messages whenever an assertion runs inside a loop, table-driven test, or multi-step transition.
- **Test at public seams:**
  - Rust: test through `KenarNevisEngine` / `CoreBridge` and `Vault` directories (`tempfile`) without UI dependencies.
  - Swift: test `CoreBridge` round-trips, `WorkspaceStore` view-model transitions, and `DualModeTextView` copy/pasteboard behavior (`Rendered` emits stripped plain text; `MarkdownFormat` emits raw Markdown).

---

## 4. `Vault` Path Safety & RTL Layout (`ADR-0003`, `ADR-0004`)

- **File I/O confinement:** All `Vault` file operations must sanitize **Folder** and **NoteBlock** filenames, reject `..` path traversal, and confine writes strictly within the configured `Vault` root directory.
- **Native macOS RTL & directional layout:** Use SwiftUI leading/trailing layout primitives (`.leading`/`.trailing`, `.environment(\.layoutDirection, ...)` for `fa` vs `en` UI chrome) and AppKit/TextKit natural/RTL paragraph writing direction. Reserve explicit `.left`/`.right` strictly for physical screen-edge docking (`EdgeSide.left` / `EdgeSide.right`).
