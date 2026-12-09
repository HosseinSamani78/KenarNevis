# Testing Strategy

KenarNevis verifies behavior across two native seams on macOS: the authoritative Rust domain engine (`crates/kenarnevis-core`) and the native macOS Swift package/app layer (`macos/`), backed by mechanical `GLOSSARY.md` vocabulary checks.

## Unified Local Verification

Run the full CI verification matrix locally with one command:

```bash
./scripts/verify.sh
```

`./scripts/verify.sh` executes, in CI order:
1. Script unit tests & `GLOSSARY.md` vocabulary scan (`node --test scripts/*.test.mjs` and `node scripts/check-glossary.mjs`)
2. Rust formatting (`cargo fmt --all -- --check`), Clippy (`cargo clippy --all-targets -- -D warnings`), and tests (`cargo test`)
3. Conditional `CoreBridge` rebuild (`./scripts/build-core.sh`) whenever Rust core sources (`crates/kenarnevis-core/src`, `crates/kenarnevis-core/Cargo.toml`, `Cargo.toml`, `Cargo.lock`) are newer than `macos/Libraries/libkenarnevis_core.a` or generated FFI bindings are missing; skips the rebuild when already up to date
4. Native macOS Swift tests via the compact runner (`./scripts/test-swift.sh`)

You can also forward Swift test filter arguments through `./scripts/verify.sh`, for example `./scripts/verify.sh --filter RenderedMarkdownRTLTests`.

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

**Run (compact output — recommended locally):**
```bash
./scripts/test-swift.sh
./scripts/test-swift.sh --filter RenderedMarkdownRTLTests
```

`./scripts/test-swift.sh` forwards arguments to `swift test --package-path macos`, suppresses verbose build progress and passing per-case lines, and preserves compiler diagnostics, failing assertions, the final pass/fail summary, and the underlying exit code.

If you need to rebuild `CoreBridge` manually or inspect unfiltered raw `swift test` output:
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
