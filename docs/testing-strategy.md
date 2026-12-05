# Testing strategy

KenarNevis tests three layers: Rust backend (unit + integration), React frontend (component), and Tauri e2e (Playwright with the Tauri driver). CI runs all three.

## Layer 1 — Rust unit tests (backend)

**Where:** `src-tauri/tests/` for integration-style model tests, plus `#[cfg(test)] mod tests` blocks inside source modules (see `src-tauri/src/settings/mod.rs` for the inline convention).

**What to cover:**
- `GridCoordinates` — `overlaps`, `area`, `end_row`/`end_col`, serialization.
- `Breakpoint` — `default_breakpoints`, `from_width` boundary widths (mobile/tablet/desktop/wide), per-breakpoint widget coordinates.
- Grid validation — `validate_grid_coordinates`: in-bounds, collision detected, no-collision adjacent, exclude self, ignores widgets without a breakpoint.
- Layout recalculation — `recalculate_layout_*`: preserves widgets, no overlaps, respects column count, empty input, single widget.
- Sidecar persistence — `GridLayoutSidecar` roundtrip, multiple breakpoints, serialization.
- Settings — schema default, migration (old → current schema version), font settings defaults, locale defaults.
- Font shaping — `detect_script`, `get_fallback_for_script`, `select_font_for_script`, `shape_text_internal` run counts/directions for Persian vs Latin vs mixed runs.
- Commands — `create_note`/`get_note`/`list_notes`/`update_note`/`delete_note`, `add_widget` validation (rejects missing note, out-of-bounds, collision), `save_grid_layout`/`load_grid_layout` sidecar roundtrip.

**Conventions:** Each test function asserts one behavior; names follow `test_<unit>_<scenario>`. Prefer `assert_eq!` with descriptive messages. Tests must run without a Tauri window or display (no `tauri::Builder` setup in unit tests; inject `AppHandle`/state directly).

**Run:** `cargo test --manifest-path src-tauri/Cargo.toml`

## Layer 2 — Frontend component tests (Vitest + React Testing Library)

**Where:** `frontend/src/**/*.test.tsx` co-located with the component under test.

**Stack:** Vitest (test runner), `@testing-library/react` + `@testing-library/jest-dom` (DOM assertions), `jsdom` (DOM environment), `@vitejs/plugin-react` already present.

**What to cover:**
- `BentoGrid` — renders all widgets, `overlaps`/`snapDrag`/`snapResize` helpers return correct coordinates, drag/resize clamp to column bounds, `onMove`/`onResize` fire with snapped coordinates, no overlap when colliding.
- `MarkdownEditor` — renders editor textarea, emits content changes.
- `FontSettingsPanel` — renders font family/size/line-height controls, calls update handler on change.
- `AppShell`/`Sidebar`/`CommandPalette` — render expected structure, RTL class applied when direction is RTL.
- API layer (`api/tauri.ts`) — unit-tested with mocked `invoke`/`listen`; asserts payload shapes match `types/ipc.ts`.

**Conventions:** Use `render`, `screen`, `fireEvent`/`userEvent`. Mock Tauri `window.__TAURI__` where components read it. Tests run in jsdom, no browser required.

**Run:** `npm test --prefix frontend`

## Layer 3 — E2e Tauri tests (Playwright + Tauri driver)

**Where:** `src-tauri/tests/e2e/` (or `tests/e2e/` at repo root; colocate with the Rust test target).

**Stack:** Playwright + `@tauri-apps/driver` ( Tauri v2 e2e driver).

**What to cover (smoke, not exhaustive):**
- App launches and main window opens.
- Create a note → appears in list.
- Add a widget to the grid → renders; drag a widget → position persists.
- Change font settings → panel reflects new family/size.
- Switch language (en ↔ fa) → RTL layout mirrors and Persian numerals render.
- Save grid layout → sidecar JSON written; reload restores layout.

**Conventions:** Each e2e test boots the Tauri binary via the driver, performs actions through the webview, asserts on DOM + emitted Tauri events, then closes. Keep e2e small (smoke); behavior detail belongs in layers 1–2.

**Run:** part of CI job `e2e` (builds the Tauri binary, then runs Playwright).

## CI

`.github/workflows/test.yml` runs on push/PR to `main`:

1. `rust` — `cargo test --manifest-path src-tauri/Cargo.toml` + `cargo clippy` + `cargo fmt --check`.
2. `frontend` — `npm ci --prefix frontend`, `npm run lint --prefix frontend` (oxlint), `npm run build --prefix frontend` (tsc + vite), `npm test --prefix frontend`.
3. `e2e` — install system deps for Playwright, `cargo build --release`, run Playwright against the built Tauri app.

All three must pass. A failure in any layer blocks merge.

## Test data conventions

- Grid coordinates are 1-based (see `GridCoordinates`/`GridCoordinates::new` and `GridCoordinates` in `types/ipc.ts`). Tests use 1-based values.
- Breakpoint names: `mobile`, `tablet`, `desktop`, `wide` (`Breakpoint::MOBILE`/`TABLET`/`DESKTOP`/`WIDE`).
- Font fallback chain for Persian: Vazirmatn → Noto Nastaliq Urdu → Noto Sans Arabic → system UI.
- Notes persist as `.md` with sidecar `.json` grid metadata (see `PersistenceLayer` in `GLOSSARY.md`).
