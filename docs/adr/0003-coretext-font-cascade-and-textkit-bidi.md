# CoreText Font Cascade and TextKit 2 Bidi Over Custom HarfBuzz Shaping

Persian/Arabic glyph shaping, bidirectional cursor movement, and local font discovery are handled natively on macOS by CoreText (`CTFontDescriptor` cascade lists and `CTFontManagerCopyAvailableFontFamilyNames`) and AppKit TextKit 2 (`NSTextView`), rather than shipping `rustybuzz`, `harfbuzz`, and `fontdb` in Rust (`v0-tauri`).

Apple's CoreText engine already provides 120fps OpenType Arabic/Persian shaping, system and user font enumeration, and native mixed-direction caret navigation. Pairing a primary Persian font (bundled `Vazirmatn` or any locally installed macOS font) with a Latin fallback via `kCTFontCascadeListAttribute` renders mixed Persian prose and inline English/code cleanly without custom glyph-buffer serialization across FFI.
