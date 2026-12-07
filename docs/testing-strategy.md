# Testing strategy

KenarNevis tests three layers: Rust backend (unit + integration), React frontend (component), and Tauri e2e (Playwright with W3C WebDriver). CI runs all three.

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

**Run:**
- Full suite: `npm test --prefix frontend`
- Single file (path relative to `frontend/`): `npm test --prefix frontend -- src/path/to/File.test.tsx`
  > Note: Do not run `npx vitest run --dir frontend <file>` from the repo root — it skips `frontend/vitest.config.ts` (no `jsdom` environment), causing `ReferenceError: document is not defined`.

## Layer 3 — E2e Tauri tests (Playwright + W3C WebDriver)

**Where:** `src-tauri/tests/e2e/` (`playwright.config.ts` at repo root).

**Stack:** `@playwright/test` driving the compiled Tauri desktop binary via a W3C WebDriver HTTP client (`src-tauri/tests/e2e/webdriverClient.ts` and `tauriHarness.ts`):
- **Linux / CI (`tauri-driver`):** targets `tauri-driver` + `WebKitWebDriver` (`webkit2gtk-driver`) against the standard release binary (`npm run build:e2e`, built with `--features custom-protocol` and zero automation code).
- **Local macOS (`tauri-webdriver`):** because Apple `WKWebView` has no native WebDriver binary and `tauri-driver` does not support macOS, local macOS verification uses `tauri-webdriver` paired with the optional feature-gated `tauri-plugin-webdriver` (`npm run build:e2e:webdriver`, enabling `--features custom-protocol,webdriver`; standard release builds exclude automation code).

**Runtime isolation:** Each test launches the compiled binary with a fresh per-test temporary directory passed via `--data-dir <dir>` and `KENAR_NEVIS_DATA_DIR=<dir>`, isolating `PersistenceLayer` (`.md` `Note` files and `GridLayoutSidecar` JSON), `AppSettings`, `TauriBridge` file commands, and logs from user OS directories. The harness supports terminating and relaunching against the same directory (`tauriApp.relaunch()`).

**What to cover (smoke, not exhaustive):**
- **Active in `smoke.spec.ts` (#19):** App launches cleanly, establishes `TauriBridge` communication with authoritative Rust `AppState`, completes workspace hydration with zero fatal console or bridge errors, isolates per-test data/log directories, and restores persisted workspace state across relaunch.
- **Active in `workspace-persistence.spec.ts` (#20):** Creating and editing a `Note` (markdown content + YAML frontmatter), live `MarkdownDocument` rendering, `.md` persistence inside the isolated directory, `BentoGrid` `Widget` add/drag/resize pointer interactions, 1-based `GridCoordinates` bounds & collision enforcement in `AppState`, `GridLayoutSidecar` JSON disk persistence, and full cross-process relaunch restoration.
- **Active in `typography-localization.spec.ts` (#21):** `FontSettings` live preview/editor rendering & `settings.json` persistence, `PersianLocalization` (`en ↔ fa`, `Jalali` dates, `ArabicIndic` numerals), `AppShell` & `BentoGrid` RTL logical mirroring, Rust `RTLTextEngine` consistency, cross-process relaunch restoration, and round-trip toggle back to English.

**Conventions:** Each e2e test boots the Tauri binary via `tauriApp` fixture in `src-tauri/tests/e2e/tauriHarness.ts`, interacts through the live webview, asserts on DOM + `TauriBridge` + disk state, then tears down cleanly. Keep e2e small (smoke); behavior detail belongs in layers 1–2.

**Run:**
- Linux (CI/local with `tauri-driver` + `webkit2gtk-driver` installed):
  `npm run build:e2e && xvfb-run -a --server-args="-screen 0 1440x900x24" npm run test:e2e`
- macOS (local with `cargo install tauri-webdriver --locked`):
  `npm run build:e2e:webdriver && npm run test:e2e`
- Build automatically if missing/stale, then run E2E: `npm run test:e2e:build`
- Typecheck E2E harness: `npm run typecheck:e2e`

> **Freshness check (`pretest:e2e`):** `npm run test:e2e` automatically runs `scripts/check-e2e-binary-freshness.mjs`, which fails if `frontend/src`, `src-tauri/src`, or build config files are newer than the resolved binary. Bypass it with `KENAR_NEVIS_SKIP_E2E_FRESHNESS=1` when intentionally testing an existing binary. Note that this mtime check cannot tell whether the binary was built with or without the `webdriver` feature.

## CI

`.github/workflows/test.yml` runs on push/PR to `main`:

1. `rust` — `cargo fmt --manifest-path src-tauri/Cargo.toml -- --check`, `cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings`, and `cargo test --manifest-path src-tauri/Cargo.toml` (with Linux WebKitGTK build dependencies).
2. `frontend` — `npm ci --prefix frontend`, `npm run lint --prefix frontend` (oxlint), `npm run build --prefix frontend` (tsc + vite), `npm test --prefix frontend`.
3. `glossary` — `npm run test:glossary` and `npm run lint:glossary` (mechanical check for `GLOSSARY.md` `_Avoid_` tokens across `frontend/src`, `src-tauri/src`, and `src-tauri/tests`).
4. `e2e` — install Linux WebKitGTK / `webkit2gtk-driver` / `xvfb` and `tauri-driver`, run `npm run typecheck:e2e`, build the standalone release binary (`npm run build:e2e`), and run `xvfb-run -a --server-args="-screen 0 1440x900x24" npm run test:e2e`.

All four must pass. A failure in any job blocks merge.

For all Node repo script unit tests locally (`scripts/*.test.mjs`), run `npm run test:scripts`.

## Local pre-commit hook

`.githooks/pre-commit` (activated automatically by `npm run prepare` via `core.hooksPath`) runs lightweight checks scoped to staged files before each commit:

- `GLOSSARY.md` or `scripts/check-glossary.*` staged → `npm run test:glossary` + `npm run lint:glossary`
- `frontend/src/`, `src-tauri/src/`, or `src-tauri/tests/` source files staged → `node scripts/check-glossary.mjs` on staged files
- `frontend/` staged → `oxlint` on staged JS/TS files + `npm run typecheck:frontend` (`tsc -b`)
- `src-tauri/tests/e2e/` or `playwright.config.ts` staged → `npm run typecheck:e2e`
- `src-tauri/` `.rs` or `Cargo.*` staged → `rustfmt --edition 2024 --check` on staged Rust files (or `cargo fmt --check`)

## Test data conventions

- Grid coordinates are 1-based (see `GridCoordinates`/`GridCoordinates::new` and `GridCoordinates` in `types/ipc.ts`). Tests use 1-based values.
- Breakpoint names: `mobile`, `tablet`, `desktop`, `wide` (`Breakpoint::MOBILE`/`TABLET`/`DESKTOP`/`WIDE`).
- Font fallback chain for Persian: Vazirmatn → Noto Nastaliq Urdu → Noto Sans Arabic → system UI.
- Notes persist as `.md` with sidecar `.json` grid metadata (see `PersistenceLayer` in `GLOSSARY.md`).
