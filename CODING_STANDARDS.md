# Coding Standards (Judgement Calls)

Mechanical checks—formatting (`rustfmt`), static lints (`clippy -D warnings`, `oxlint`), typechecking (`tsc -b`), and unambiguous `GLOSSARY.md` `_Avoid_` tokens (`npm run lint:glossary`)—are enforced automatically by `.githooks/pre-commit` and `.github/workflows/test.yml`.

This document covers **architectural and stylistic judgement calls** that require human or reviewer context rather than regex/lint rules.

---

## 1. State Ownership & Optimistic UI (`ADR-0004`)

Under [ADR-0004](docs/adr/0004-state-management-rust-authoritative.md), Rust owns all authoritative mutable state; the frontend is a reflective layer driven by `TauriBridge` commands and events.

- **Default rule:** Wait for `TauriBridge` command resolution or the authoritative backend event before committing state in React. Do not maintain parallel source-of-truth stores or speculative state for `Note` CRUD, `Widget` creation/deletion, persistence, or layout recalculation.
- **When optimistic UI is allowed:**
  1. **Continuous pointer gestures** (`BentoGrid` drag and resize in `frontend/src/components/bento-grid/BentoGrid.tsx`): hold an ephemeral `InteractionState` preview locally during pointer movement, then dispatch `move_widget` / `resize_widget` once on pointer release so Rust validates bounds and collisions.
  2. **Rapid user-preference toggles** (such as `I18nProvider` locale, numeral, and calendar switches in `frontend/src/i18n/context.tsx`): update visible UI immediately *only* when mutations are serialized through a promise queue, guarded by a monotonic mutation version and an in-flight counter so stale intermediate backend echoes cannot overwrite newer intent, and reconciled against Rust's final committed payload.
- **Rule of thumb:** If a rollback/stale-echo path cannot be stated and tested cleanly, do not add optimistic UI.

---

## 2. Domain Language Judgement Calls (`GLOSSARY.md`)

`npm run lint:glossary` (`scripts/check-glossary.mjs`) mechanically catches unambiguous `_Avoid_` synonyms from [GLOSSARY.md](GLOSSARY.md) (`IPC`, `Dashboard`, `Tile`, `BackendAPI`, `FileStore`, `FontStack`, etc.). Reviewers must still judge **context-dependent English/platform terms** excluded from the mechanical ban:

- **`entry`, `layout`, `card`, `block`, `panel`, `component`, `Commands`:**
  - **Acceptable** when naming language/platform primitives or established non-domain UI concepts: e.g., Rust `HashMap::entry` or directory entries, the canonical `GridLayout` type (`grid_layout_changed`), CSS logical properties (`border-block-end`), markdown AST blocks (`math_blocks`), existing UI chrome (`SettingsPanel`, `FontSettingsPanel`, `.widget-card`, `CommandPalette`), or `#[tauri::command]` module sections (`src-tauri/src/commands/mod.rs`).
  - **Reject** when used as a domain synonym for a `GLOSSARY.md` concept (e.g., calling a `Note` an "entry", calling `BentoGrid` a "layout" or "board", calling a `Widget` a "card" or "panel" in domain logic/tests, or referring to `TauriBridge` as "Commands").
- **Suppressing mechanical false positives:** `// glossary-ignore: <reason>` (inline or on the preceding line) is permitted only when an external API, third-party type, or literal test fixture genuinely collides with a banned token. Never use it to silence domain drift.

---

## 3. Testing & Assertion Quality (`docs/testing-strategy.md`)

- **Descriptive `assert_eq!` / `assert!` messages in Rust tests:** Require contextual failure messages whenever an assertion runs inside a loop, helper function, multi-step state transition, or integration check where the failing line alone does not explain *which* case or invariant broke (see [docs/testing-strategy.md](docs/testing-strategy.md)).
- **Test at public seams:**
  - Rust: test via `AppState` / `TauriBridge` command handlers and persistence boundaries without spinning up a Tauri window.
  - Frontend: test rendered behavior and `TauriBridge` payloads via `tauriBridgeMock.ts`; avoid coupling assertions to private component internals.
  - E2E: keep Playwright WebDriver specs (`src-tauri/tests/e2e/`) focused on smoke flows and cross-process persistence; push edge-case coverage down to Rust unit tests and Vitest.

---

## 4. `TauriBridge` Contract & Path-Safety Judgement

- **Manual schema sync:** `src-tauri/src/models/ipc.rs` and `frontend/src/types/ipc.ts` are manually synchronized ([docs/command-schema.md](docs/command-schema.md)). Any command or event change must update Rust models, TypeScript types, `frontend/src/test/tauriBridgeMock.ts`, and `docs/command-schema.md` together.
- **File I/O confinement:** Any new path-taking command must validate absolute paths, reject `..` traversal components, and confine access to `app_data_dir()` before touching disk.

---

## 5. RTL & CSS Logical Properties (`ADR-0003`)

- Use CSS logical properties (`inline-start`/`inline-end`, `block-start`/`block-end`) for layout, spacing, borders, and alignment so `dir="rtl"` mirrors UI chrome automatically ([ADR-0003](docs/adr/0003-rtl-layout-css-logical-properties.md)).
- Reserve physical `left`/`right` or explicit `dir="ltr"` strictly for non-directional geometry (e.g., pointer drag deltas) or inherently LTR embeds (code/math syntax) where mirroring would corrupt meaning.
