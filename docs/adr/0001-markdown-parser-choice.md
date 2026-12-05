# Markdown Parser: pulldown-cmark with comrak extensions

We use **pulldown-cmark** as the primary markdown parser with **comrak** for GitHub-flavored extensions (tables, task lists, strikethrough, autolinks).

## Why

- pulldown-cmark is fast, streaming, zero-allocation for the common path, and pure Rust — no WASM boundary, no Node dependency.
- comrak fills the gaps pulldown-cmark doesn't cover (GFM tables, footnotes, math via dollar delimiters) and can be called selectively for those nodes.
- Both are pure Rust crates, keeping the Tauri binary self-contained and avoiding the size/complexity of a WASM markdown-it build.

## Rejected alternatives

- **markdown-it via WASM**: ~2MB WASM bundle, async boundary on every parse, harder to extend from Rust.
- **comrak alone**: Slower on large documents; less granular event stream for custom renderers.
- **pulldown-cmark alone**: Missing GFM tables and footnotes out of the box.