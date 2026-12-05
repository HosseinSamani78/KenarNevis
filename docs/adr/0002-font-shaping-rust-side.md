# Font Shaping: Rust-side with rustybuzz + harfbuzz

All Persian/Arabic text shaping runs in Rust via **rustybuzz** (harfbuzz bindings) before handing glyph positions to the frontend.

## Why

- CSS `font-feature-settings` and `font-variant-*` are insufficient for correct Nastaliq ligatures and contextual forms — harfbuzz implements the full OpenType shaping spec.
- Rust-side shaping means the frontend receives positioned glyphs (not raw text), so the web view never needs to load shaping engines or font files.
- Enables measuring text in Rust for grid layout calculations (widget sizing, line wrapping) without round-tripping to the browser.
- Font files (Vazirmatn, Noto Nastaliq) ship as embedded assets in the Tauri binary; no network fetch, no CSP issues.

## Rejected alternatives

- **CSS-only shaping (font-feature-settings)**: Cannot do Nastaliq correctly; browser support for `font-variant-alternates` is spotty; no access to glyph positions for layout.
- **WASM harfbuzz (e.g., harfbuzz-wasm)**: Adds ~500KB WASM, async boundary per shape call, duplicate font loading.
- **Web Platform APIs (Canvas TextMetrics, FontFace)**: No RTL bidi algorithm, no numeral substitution, no control over fallback chain ordering.