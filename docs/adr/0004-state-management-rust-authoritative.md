# State Management: Rust Authoritative, Frontend Reflective

All mutable state (notes, grid layout, font settings, UI chrome) lives in **Rust**. The frontend is a pure reflection layer — it receives state via Tauri events, dispatches commands for mutations, and never holds source-of-truth data.

## Why

- Single source of truth eliminates sync bugs between Rust and frontend stores.
- Rust can enforce invariants (grid collision detection, unique note IDs, font fallback validity) at the mutation boundary.
- Persistence, git integration, and background indexing run in Rust without frontend coordination.
- Frontend can be swapped (web view, mobile webview, future native) without migrating state logic.
- Tauri v2's typed commands/events make the contract explicit and verifiable at compile time.

## Consequences

- Frontend components are "dumb" — they render props and emit intent events (`WidgetMoveRequested`, `FontSizeChanged`).
- Latency: every mutation round-trips Rust → frontend event → frontend re-render. Acceptable for local-first app; optimistic UI for drag/resize handled by frontend with Rust confirmation.
- Initial load: full state snapshot sent on app start; subsequent updates are granular events.

## Rejected alternatives

- **Frontend state (Zustand/Redux/Pinia) + Rust sync**: Dual-write problem; conflict resolution on concurrent edits; persistence split across layers.
- **Shared state via Yjs/Automerge/CRDT**: Overkill for single-user local-first; adds ~100KB WASM; no server sync needed.
- **Rust reads, frontend writes**: Inverts ownership; Rust can't validate mutations before they apply.