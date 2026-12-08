# KenarNevis

A macOS-native screen-edge note utility combining an authoritative Rust core with a SwiftUI interface, two-column Bento organization, and first-class Persian/RTL typography.

## Language

### Workspace & Storage

**Vault**:
A user-visible directory on disk holding **Folder** subdirectories of Markdown files alongside hidden workspace metadata.
_Avoid_: FileStore, Database, NoteRepo

**Folder**:
A named grouping inside the **Vault** that owns its own **BentoGrid** of **NoteBlock**s.
_Avoid_: Notebook, FolderCategory, WorkspaceGroup

**NoteBlock**:
A single Markdown note placed within a **Folder**'s **BentoGrid**, carrying its text content, **BlockSize**, pin state, accent tint, and optional per-note **FontPairing** override.
_Avoid_: Widget, Memo, StickyNote

### Grid & Editing

**BentoGrid**:
A two-column mosaic inside the **EdgeSidebar** that packs a **Folder**'s **NoteBlock**s without overlap while anchoring pinned items at the top.
_Avoid_: Dashboard, Canvas, MosaicBoard

**BlockSize**:
One of the three discrete footprints a **NoteBlock** occupies in the **BentoGrid**: half-width square (`1x1`), full-width compact (`2x1`), or full-width tall (`2x2`).
_Avoid_: TileSize, WidgetSpan, Breakpoint

**GridSlot**:
A **NoteBlock**'s validated placement (`row`, `col`, `rowSpan`, `colSpan`) within a **Folder**'s two-column **BentoGrid**.
_Avoid_: GridCoordinates, LayoutRect, WidgetPosition

**BlockEditMode**:
One of the two directly editable presentations of a **NoteBlock**: `Rendered` (rich formatted text whose copy action emits plain text) or `MarkdownFormat` (raw Markdown syntax whose copy action emits raw Markdown).
_Avoid_: PreviewPane, SplitEditor

### Screen-Edge Shell & Typography

**EdgeSidebar**:
The sliding screen-edge window anchored to the left or right side of the macOS display, summoned via the **OpenBar**, a global shortcut, or the menu bar, and optionally pinned open.
_Avoid_: AppDrawer, SlideModal

**OpenBar**:
The thin trigger strip resting along the active screen edge that reveals the **EdgeSidebar** when clicked.
_Avoid_: EdgeTab, PullTab

**FontPairing**:
A typographic configuration pairing a primary Persian font family with a Latin fallback family, base point size, line spacing, and writing direction policy applied globally or overridden on a **NoteBlock**.
_Avoid_: FontStack, TypographyConfig

**CoreBridge**:
The typed FFI seam connecting the authoritative Rust domain crate to the macOS Swift shell.
_Avoid_: TauriBridge, BackendAPI, IPC
