# Testing Strategy

KenarNevis verifies behavior across two native seams on macOS: the authoritative Rust domain engine (`crates/kenarnevis-core`) and the native macOS Swift package/app layer (`macos/`), backed by mechanical `GLOSSARY.md` vocabulary checks.

## Layer 1 — Rust Core Unit & Integration Tests (`crates/kenarnevis-core`)

**Where:** Inline `#[cfg(test)] mod tests` inside `crates/kenarnevis-core/src/` plus integration tests in `crates/kenarnevis-core/tests/`.

**What to cover:**
- **Vault & Folder persistence:** Creating/renaming/deleting **Folder**s, atomic `.md` + optional frontmatter read/write inside user-visible directories, `.kenarnevis/layout.json` round-trips, path traversal rejection, and external `.md` file discovery.
- **Single-column NoteBlock stack ordering:** Pinned-first ordering, manual drag-reorder clamping (unpinned blocks never cross above pinned blocks), 8-tint palette persistence and legacy tint migration, and default `14.5pt` typography settings.
- **Markdown & plain-text codec:** Stripping Markdown syntax (`#`, `**`, `*`, `` ` ``, fenced blocks, `- [ ]`, `[label](url)`) cleanly for `Rendered` mode plain-text clipboard export, interactive checklist toggling by line/item index, and lossless content persistence.
- **Localization & Settings:** `fa`/`en` Fluent strings, Jalali calendar formatting, Persian (`۰–۹`) numeral conversion, and schema-versioned `settings.json` migration.

**Run:**
```bash
cargo test --manifest-path crates/kenarnevis-core/Cargo.toml
```

## Layer 2 — Native macOS Swift Tests (`macos/`)

**Where:** `macos/Tests/KenarNevisTests/`.

**What to cover:**
- **`CoreBridge` FFI integration:** Creating an isolated temporary `Vault` from Swift, creating **Folder**s and **NoteBlock**s, pinning/reordering/tinting in the single-column Folder View stack, and reloading across engine restarts.
- **Dual-editable `DualModeTextView` & Pasteboard contract:**
  - Both `Rendered` and `MarkdownFormat` **BlockEditMode**s accept live text edits and synchronize back to the underlying Markdown string.
  - Copying (`⌘C` / pasteboard helper) in `Rendered` mode writes stripped plain text to `NSPasteboard`.
  - Copying in `MarkdownFormat` mode writes raw Markdown text to `NSPasteboard`.
- **CoreText `FontPairing` & RTL resolution:** Bundled `Vazirmatn` registration, local macOS font family enumeration, cascade descriptor construction (Persian primary + Latin fallback), and `Auto`/`RTL`/`LTR` paragraph direction detection.

**Run:**
```bash
./scripts/build-core.sh
swift test --package-path macos
```

## Mechanical Glossary Check

`node scripts/check-glossary.mjs` scans `crates/kenarnevis-core/src`, `crates/kenarnevis-core/tests`, `macos/Sources`, and `macos/Tests` (excluding generated UniFFI bindings) for `_Avoid_` synonyms in `GLOSSARY.md`.

**Run:**
```bash
node --test scripts/check-glossary.test.mjs
node scripts/check-glossary.mjs
```

## CI (`.github/workflows/test.yml`)

Runs on `macos-15` on push and pull requests to `main`:
1. Glossary unit tests & repository scan (`node --test scripts/check-glossary.test.mjs && node scripts/check-glossary.mjs`)
2. Rust formatting, clippy (`-D warnings`), and tests (`cargo fmt --check`, `cargo clippy`, `cargo test`)
3. Core static library + UniFFI binding generation (`./scripts/build-core.sh`)
4. Swift package build & native test suite (`swift test --package-path macos`) and `.app` bundle assembly (`./scripts/build-app.sh`)
