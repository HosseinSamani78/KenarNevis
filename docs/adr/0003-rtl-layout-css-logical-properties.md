# RTL Layout: CSS Logical Properties with Rust-Driven Direction

The BentoGrid and all UI chrome use **CSS logical properties** (`inline-start`/`inline-end`, `block-start`/`block-end`) driven by a root `dir` attribute toggled by Rust.

## Why

- Logical properties are the web standard for bidirectional layouts; they automatically mirror flex/grid flow, margins, padding, borders, and positioning when `dir` flips.
- Rust owns the `dir` state (persisted in user settings, synced to `document.documentElement.dir` on startup). The frontend never decides direction — it only consumes the logical property values.
- No manual coordinate mirroring, no `rtl`/`ltr` conditionals in CSS, no duplicate stylesheets.
- Works seamlessly with CSS Grid for the BentoGrid: `grid-template-columns` + logical gaps + `direction: rtl` on the grid container produces correct mirroring.

## Rejected alternatives

- **Manual mirroring (transform: scaleX(-1))**: Breaks text selection, accessibility tree, pointer events; requires per-element opt-in.
- **Duplicate RTL/LTR stylesheets**: Maintenance burden; easy to drift; doesn't handle dynamic switching.
- **CSS `dir` attribute only (no logical properties)**: Physical properties (`margin-left`) don't flip; would need `@media (prefers-direction: rtl)` or `dir` selectors everywhere.
- **Rust-calculated absolute positions**: Defeats browser layout engine; no responsive reflow; fragile on resize/zoom.