# Grid Layout: CSS Grid with Rust-Side Constraint Solving

The BentoGrid uses **CSS Grid** for rendering, but **Rust computes valid widget placements** (collision detection, breakpoint-specific sizes, compacting algorithm) and sends `GridCoordinates` to the frontend.

## Why

- CSS Grid handles responsive reflow, sub-pixel alignment, and browser-native resize performance — things a custom Rust layout engine would have to reimplement.
- Rust-side constraint solving prevents invalid states *before* they reach the DOM: no overlapping widgets, no orphaned gaps, respect for per-breakpoint min/max spans.
- The frontend applies coordinates via `grid-column` / `grid-row` on widget elements; CSS Grid does the rest.
- Breakpoint changes trigger a Rust recalculation (new column count → new valid coordinates) → batch event to frontend.

## Algorithm (Rust side)

1. On widget add/move/resize/breakpoint-change, collect all widgets' desired coordinates.
2. Run a packing algorithm (maximal rectangles / skyline bottom-left) within the current breakpoint's column count.
3. Output validated `GridCoordinates` for every widget.
4. Emit `GridLayoutChanged` event with full widget coordinate map.

## Rejected alternatives

- **Pure CSS Grid (auto-placement)**: No control over widget order, can't pin widgets, can't enforce per-breakpoint sizes, unpredictable packing.
- **Custom Rust layout engine painting to Canvas/WebGL**: Throws away browser layout, text selection, accessibility, devtools; massive effort for marginal gain.
- **Frontend-only layout (React Grid Layout, Muuri)**: State splits across boundary; Rust can't validate persistence invariants; hydration mismatch risk.