# KenarNevis

A Tauri v2 Rust note-taking application featuring a bento-grid layout, full RTL/Persian support, and markdown editing with GUI font controls.

## Language

**Note**:
A single markdown document with frontmatter metadata, unique identifier, and timestamps. The atomic unit of content in KenarNevis.
_Avoid_: Document, entry, page, memo

**BentoGrid**:
A responsive grid container that arranges widgets into a mosaic layout. Defines breakpoints, column counts, and gap spacing. The grid recalculates on viewport resize.
_Avoid_: Dashboard, canvas, board, layout

**Widget**:
A rectangular region within the BentoGrid displaying a Note or a Note fragment. Has position (row/column), size (row span/column span), and a display type (full-note, preview, pinned-fragment).
_Avoid_: Tile, card, block, panel, component

**MarkdownDocument**:
A parsed representation of a Note's markdown content. Holds the AST, a render cache for the HTML output, and the set of enabled extensions (frontmatter, tables, math, footnotes).
_Avoid_: ParsedMarkdown, MarkdownAST, RenderedNote

**FontSettings**:
A complete typographic configuration pairing a Persian font family with a Latin fallback. Includes size, weight, line height, letter spacing, and an RTL override flag that forces RTL shaping even for mixed-direction runs.
_Avoid_: TypographyConfig, FontConfig, TypeSettings

**RTLTextEngine**:
The text shaping pipeline for Persian/Arabic script. Runs the Unicode bidirectional algorithm, substitutes Arabic-Indic numerals, and resolves the font fallback chain (Vazirmatn → Noto Nastaliq → system UI). Operates on Rust side via rustybuzz + harfbuzz.
_Avoid_: BidiEngine, Shaper, TextLayoutEngine

**PersianLocalization**:
All user-visible strings in Persian, the Jalali (Solar Hijri) calendar implementation, and RTL layout mirroring rules for UI chrome (sidebars, tooltips, menus).
_Avoid_: I18n, FALocalization, PersianStrings

**PersistenceLayer**:
File-based storage writing Notes as `.md` files with sidecar `.json` files for widget metadata (grid position, size, type). Optional git integration for history.
_Avoid_: Storage, Database, FileStore, Repo

**TauriBridge**:
The command/event layer between Rust backend and web frontend. Exposes file I/O, markdown parsing, font loading, and grid mutation operations. Uses Tauri v2's IPC with typed payloads.
_Avoid_: IPC, Commands, BackendAPI, RustBridge

**GridCoordinates**:
A widget's position and extent within the BentoGrid: `rowStart`, `colStart`, `rowSpan`, `colSpan`. All values are 1-based and relative to the current breakpoint's column count.
_Avoid_: Position, LayoutRect, GridPosition

**Breakpoint**:
A named viewport width threshold (mobile, tablet, desktop, wide) that changes the BentoGrid's column count and allowed widget sizes. Widgets can have per-breakpoint overrides.
_Avoid_: MediaQuery, ViewportSize, ResponsiveTier

**FontFallbackChain**:
An ordered list of font families for a given script. The engine attempts each in sequence until a glyph is found. For Persian: Vazirmatn, Noto Nastaliq Urdu, Noto Sans Arabic, system UI.
_Avoid_: FontStack, FontList, FallbackFonts