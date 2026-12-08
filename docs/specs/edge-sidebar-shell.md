# Spec: EdgeSidebar Shell, Folder List & Folder View

Status: Draft v2 · Source: reference screenshots in [`reference/`](reference/) · Related: ADR-0001, ADR-0003, ADR-0004, ADR-0005

This spec defines the floating **EdgeSidebar** and its **OpenBar** handle, along with its two screens:

1. **Folder List**, the root screen showing the Folders in the **Vault**.
2. **Folder View**, a scrolling stack of **NoteBlock** cards for one **Folder**.

| Folder List (dark) | Folder List close-up |
|---|---|
| ![Sidebar over desktop](reference/sidebar-in-context.jpg) | ![Sidebar close-up](reference/sidebar-closeup.png) |

| Folder View (light, card states) | Folder View with a file drag from Finder |
|---|---|
| ![Folder view promo](reference/folder-notes-promo.jpg) | ![Folder view drag and drop](reference/folder-notes-drag-drop.webp) |

> Measurements come from scaled screenshots and are given in points. Treat them as starting values to tune on device, not pixel-exact targets. Anything marked *(inferred)* is not directly visible in the references.

---

## 0. Decisions (resolved)

| # | Question | Decision |
|---|---|---|
| D1 | Panel width | **The user decides.** They change it by dragging the panel's inner edge. There is no fixed default design width, and the last width persists. |
| D2 | Nested Folders | **No.** The Vault holds Folders, and Folders hold only NoteBlocks. A Folder never contains a Folder. |
| D3 | Edge-hover reveal | **On by default.** Pushing the pointer against the anchor edge opens the panel. Conflicts with the Dock and Stage Manager are deferred to a later version. |
| D4 | Second footer icon | **Share.** It sits second in the leading group of the card footer. |
| D5 | Dropped images | **Linked, not copied**, the same as other file shortcuts (security-scoped bookmark). |
| D6 | OpenBar position | **User-repositionable vertically** by dragging the handle up or down. The offset persists. |
| D7 | Card height | **Fits the content, up to a square.** A card's height is `min(content height, card width)`. Short notes shrink to fit. Longer notes are capped at a **square** (height = width), their content **fades out at the bottom edge**, and the card never grows past that. |
| D8 | Card width | **All cards are full width.** The Folder View is one column. |
| D9 | Tray footer icon | **Move to Folder.** It opens a Folder picker that moves the note. |
| D10 | Note reordering | **Drag and drop** reorders notes inside a Folder. |

---

## 1. Goals

- A quiet notes surface that floats at the screen edge and is always one gesture away. It must not steal focus from the frontmost app.
- It should look like part of the system: rounded and translucent, with a separate card for each piece of chrome or content, Liquid Glass on macOS 26, and a Material fallback on macOS 15.
- Notes should be readable at a glance, so the controls stay hidden until the pointer is over a card.
- Content can be dropped in from anywhere, such as files from Finder or text from other apps.

### Non-goals (this spec)
- Settings window contents.
- Multi-display policy beyond "the display under the pointer".
- Dock and Stage Manager edge conflicts (deferred per D3).

---

## 2. Window & Placement

| Property | Value |
|---|---|
| Window type | Borderless, non-activating `NSPanel` (`.nonactivatingPanel`), `isFloatingPanel = true`, level `.floating` |
| Spaces | `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]` |
| Background | `NSPanel` is transparent (`isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`). Every card draws its own surface and shadow. |
| Anchor edge | Right by default; left is a setting (the layout mirrors completely) |
| Outer inset | **8pt** from the screen edge and from the bottom of the visible frame; **8pt** below the menu bar |
| Width | **User-defined (D1).** Drag the inner edge or the OpenBar to resize. The only limits are technical: a minimum that keeps the header usable (≈220pt) and a maximum of 50% of `visibleFrame.width`. The value persists per display. First launch uses ≈300pt. |
| Height | Full `NSScreen.visibleFrame` height minus the insets |
| Key window | The panel becomes key only while a text input is focused (note editing, search, rename). Otherwise the frontmost app keeps focus. |
| Appearance | Follows the system: dark (screenshots 1–2) and light (screenshots 3–4) |

---

## 3. Shared Chrome

### 3.1 Header Card (both screens)
| Element | Spec |
|---|---|
| Shape | Capsule, ≈**52pt** tall, a separate card from the content below it with a **10pt gap** |
| Leading | **Folder List:** the app name. **Folder View:** a back chevron (`chevron.left`, 15pt semibold) followed by the **Folder name**. |
| Title | SF Pro **Bold, 17pt**. In light mode the Folder View title takes the accent/navy color. Truncates at the tail. |
| Trailing | Two circular glass buttons, **32pt**: `magnifyingglass` (Search) and `plus` (New) |
| `+` meaning | **Folder List:** new Folder. **Folder View:** new NoteBlock, inserted below the pinned blocks and focused for typing. |

### 3.2 OpenBar handle
| Element | Spec |
|---|---|
| Look | Thin vertical capsule, ≈**6 × 56pt**, drawn as a hairline stroke with a near-clear fill. It sits ≈6pt outside the panel's inner edge. |
| Position | Vertically centered by default. **The user can drag it vertically to reposition it (D6).** The offset is stored as a fraction of panel height, so it survives display changes, and it is clamped to stay alongside the cards. |
| Gesture disambiguation | Click (< 4pt movement) toggles the panel. A predominantly vertical drag moves the handle. A predominantly horizontal drag resizes the panel (D1). The direction locks after the first 6pt of movement. |
| Click | Toggles the panel |
| Horizontal drag | Resizes the panel width live (D1) |
| Collapsed | It is the only thing left on screen, 2pt from the edge |

---

## 4. Folder List Screen

### 4.1 Body Card
- A continuous rounded rectangle with **radius ≈20pt**, a translucent surface, and a soft shadow (`y 8, blur 24, black @ 30%`).
- It holds the scrollable list of Folder rows, with a 12pt inset.
- **Bottom Toolbar** inside the card: a capsule ≈44pt tall, inset 8pt, with a plain neutral track (not glass). It holds circular 30pt glass buttons:
  - `trash` (Delete). It is **disabled** until a row is selected; use `.disabled(true)`, never reduced opacity.
  - `ellipsis` (More menu).
  - `gearshape` (Settings), trailing.

### 4.2 Folder Row
| Element | Spec |
|---|---|
| Row | **32pt** tall, radius-8 hover/selection background |
| Icon | SF Symbol `folder` (outline), accent blue, 15pt |
| Name | 13pt regular, single line, truncates in the middle. Natural writing direction (ADR-0003). |
| Count | NoteBlock count, trailing, 11pt secondary, monospaced digits. Persian digits when the locale is `fa`. |
| Hierarchy | **Flat** (D2). There are no disclosure triangles or indentation, and dropping a Folder onto a Folder is not allowed. |

### 4.3 Interactions
| Action | Result |
|---|---|
| Click | Select |
| Double-click / Return | Open the Folder View (push transition, §6.4) |
| `+` | New Folder "New Folder" in inline rename mode |
| Rename | Click the name of a selected row, or press Return on a selected row. Return commits, Esc cancels. Names are validated by the Rust core (path confinement, no `/` or `..`). |
| Delete | Confirmation popover for non-empty Folders. The Folder moves to the macOS Trash, never a hard delete. |
| `⋯` / right-click | Rename, Pin/Unpin, Reveal in Finder, Sort by (Manual, Name, Modified) |
| Drag a row | Reorder, committed through CoreBridge on drop |
| Drop NoteBlock(s) on a row | Move them into that Folder |
| Empty state | "No folders yet" centered in secondary text |

---

## 5. Folder View Screen

On this screen, the content area below the header is **not** one card. Each NoteBlock is its **own floating card**, stacked vertically with a **≈10pt gap** and scrolling under the header. This matches the header's separate-card style.

### 5.1 Layout (single column)
- **Every card is full width (D8).** There are no half-width tiles and no columns: the Folder View is a single vertical stack ordered by the user.
- **Card height is content-driven (D7):**
  - `height = clamp(intrinsicContentHeight + padding, minHeight, cardWidth)`. A card is never taller than it is wide.
  - `minHeight` ≈ title line plus padding (≈44pt), so an empty note is still a usable target.
  - **Short notes** shrink to their content ("Mountains", "The Invoice").
  - **Long notes** stop at a **square** and fade at the bottom edge ("SideNotes", "Hello!"). Editing does not grow the card; the text scrolls inside it while it is focused.
  - Resizing the panel changes `cardWidth`, so the square cap changes with it and heights reflow live.
- **Pinned** blocks stay at the top of the stack. Unpinned blocks follow in manual order (§5.6).
- This replaces ADR-0004's two-column BentoGrid and its `1x1`/`2x1`/`2x2` BlockSizes. Placement reduces to an **order index** in a single column. **ADR-0004 must be superseded, and the glossary entries `BentoGrid`, `BlockSize`, and `GridSlot` retired or redefined.**

### 5.2 NoteBlock Card
| Element | Spec |
|---|---|
| Shape | Continuous rounded rectangle, **radius ≈16pt**, 14pt inner padding |
| Surface | Light mode: near-white translucent card with a hairline border. Dark mode: the same as the Body Card. |
| **Accent tint** | An optional per-note tint shades the card background (about 12–18% tint over the surface) and colors the **title**. The promo shows these tints: **Blue** ("Hello!"), **Pink** ("Colors"), **Green** ("Tasks"), and **None/White** (drag-drop shot). Palette *(inferred)*: None, Blue, Pink, Green, Yellow, Purple, Orange, Gray. |
| Title | The first line or heading of the note. **Semibold 13–14pt** in the tint color (navy when there is no tint). |
| Body | 12–13pt in the active **FontPairing**, ≈1.35 line height. Paragraphs are separated by 6pt. |
| Overflow | Applies only when content exceeds the square cap (D7). The content is clipped and a **bottom-edge fade** is drawn as a mask (`LinearGradient` opaque→clear over the last ≈32pt), not as an overlay color, so it works on any tint. Scrolling inside the card happens only while it is focused. When the hover footer is visible, the fade sits just above it. |
| Pin | `pin` glyph in the top-trailing corner. It is **shown on hover**, or always when pinned (filled). |
| Shadow | Very soft (`y 2, blur 10, black @ 8%` in light mode) |

### 5.3 Rendered Content (Markdown subset)
In the default `Rendered` BlockEditMode (ADR-0005), the screenshots show these elements:

| Markdown | Rendering |
|---|---|
| `**bold**`, `*italic*` | Bold / italic. The promo shows "*SideNotes* is…". |
| `==highlight==` | A yellow-green highlighter background behind the text ("Take notes instantly") |
| `- [ ]` / `- [x]` | Checklist. A round checkbox, 14pt: an empty outline, or a filled tint-colored circle with a checkmark when done. Clicking toggles it without entering edit mode. Checked items keep normal text (no strikethrough in the reference). |
| URLs | Auto-linked in accent blue. ⌘-click opens the link. |
| `#rrggbb` | Rendered as a **color swatch dot** (10pt circle) inline. **Copy** emits the hex text, so the original text representation is preserved (promo: "If you copy them, you get text representations"). |
| Images / file shortcuts | See §5.5 |
| Headings | The first-line heading becomes the card title |

### 5.4 Card Footer (hover / focus only)
The footer appears on the **hovered or focused** card. Other cards hide it; in both light-mode references, only the top card shows one. It fades in over 120ms.

| Position | Controls (16pt glyphs, tertiary color) |
|---|---|
| Leading | `Aa`: font / **FontPairing** override for this note · `square.and.arrow.up`: **Share** (D4), opens `NSSharingServicePicker`; the shared text is plain in Rendered mode and raw Markdown in MarkdownFormat mode (ADR-0005) · `ellipsis.circle`: more (Tint, Pin/Unpin, Edit mode toggle ⌘E, Duplicate, Reveal in Finder) |
| Center | `calendar` + **last-modified timestamp**. Uses Jalali formatting under the `fa` locale and Gregorian `dd/MM/yyyy, HH:mm` otherwise (the Rust core formats it). |
| Trailing | `tray.and.arrow.up`: **Move to Folder (D9)**, see §5.7 · `trash`: delete the note (moves to Trash, undoable with ⌘Z) |

### 5.5 Drag & Drop (screenshot 4)
| Source | Result |
|---|---|
| **File from Finder** dropped on the stack | Creates a new NoteBlock titled with the file's name (e.g. "The Invoice"). The body holds a **file shortcut**, a clickable chip with the file icon and name that opens the file. The Vault stores a security-scoped bookmark, not a copy. |
| File dropped **onto an existing card** | Inserts a file shortcut at the end of that note |
| **Image file** | **Linked, not copied (D5).** The note stores a security-scoped bookmark, the same as any file shortcut, and renders an inline preview (thumbnail fitted to card width, subject to the square cap). If the file is moved, the bookmark resolves it. If the file is deleted, a "missing file" chip replaces the preview. The Vault stays text-only. |
| Text / URL from another app | New NoteBlock with that content |
| Drop feedback | The target card or gap highlights with an accent outline. Other cards slide apart (spring) to show where the drop will land. |
| Dragging a card | See §5.6 (reorder) and §5.7 (move to another Folder) |

### 5.6 Interactions
| Action | Result |
|---|---|
| Click card body | Enter editing (the panel becomes key) with the caret at the click point |
| Esc while editing | Exit editing and keep the card selected |
| Esc / ⌘[ / back chevron | Back to the Folder List |
| `🔍` | Search within this Folder. Non-matching cards collapse away and matches are highlighted. |
| Drag a card | Reorder within the Folder (§5.6.1) |

#### 5.6.1 Reordering notes (D10)
| Aspect | Spec |
|---|---|
| Start | Press and drag a card's **title area or empty padding**. A drag that starts on body text selects text instead. Alternatively, press and hold anywhere for 300ms. In edit mode, drag works only from the title. |
| Lift | The card scales to 1.03 and its shadow deepens (`y 8, blur 20, black @ 18%`). A placeholder gap of the card's height stays in the stack. |
| Live preview | Other cards spring apart to open a gap at the insertion point. The order is ephemeral in Swift while dragging (ADR-0002). |
| Auto-scroll | Hovering within 40pt of the top or bottom of the stack scrolls it, faster the closer the pointer gets |
| Pinned boundary | Unpinned cards cannot be dropped above pinned ones. Pinned cards reorder among themselves only. |
| Drop | Commit once through CoreBridge `reorder_note(folder_id, note_id, new_index)` |
| Cancel | Esc or a drop outside the panel returns the card to its original slot |
| Keyboard | `⌥⌘↑` / `⌥⌘↓` move the selected card up or down one position |
| Undo | ⌘Z restores the previous order |

#### 5.6.2 Moving notes between Folders (D9)
| Path | Behavior |
|---|---|
| **Tray footer button** (`tray.and.arrow.up`) | Opens a popover listing all other Folders (folder icon, name, count), with a "New Folder…" row at the bottom. Choosing one moves the note, and the card animates out of the stack. |
| **Drag onto the back chevron** | Hovering a dragged card over the back chevron for 500ms springs the view back to the Folder List. Drop the card on a Folder row to move it there. |
| **Drag in the Folder List** | Folder rows highlight with an accent outline while a card hovers over them (§4.3) |
| Keyboard | `⌘⇧M` opens the Move popover for the selected card |
| Placement | The moved note lands at the **top of the unpinned section** of the destination and keeps its pin state, tint, and font override |
| Persistence | CoreBridge `move_note(note_id, to_folder_id)` moves the `.md` file between Folder directories in the Vault. Name collisions are resolved by the Rust core with a ` 2` suffix. |
| Feedback / Undo | A brief toast reads "Moved to *Folder*" with an Undo button. ⌘Z also works. |

---

## 6. Materials, Motion & Accessibility

### 6.1 Materials
- **macOS 26+:** The Header Card, the Folder List Body Card, and the header/toolbar buttons use Liquid Glass (`glassEffect`, `.buttonStyle(.glass)`). Adjacent glass buttons are grouped in a `GlassEffectContainer`.
- **NoteBlock cards are content, not chrome.** They use a translucent solid surface (`.regularMaterial` plus tint), **not** glass, so text stays legible and glass never stacks on glass.
- **macOS 15–25:** Use a Material fallback, gated with `if #available(macOS 26, *)` inside a ViewModifier.

### 6.2 Color
Use only system semantic colors and a named tint palette, with no hard-coded hex values in views. The highlight and tint colors need light and dark variants.

### 6.3 Accessibility
Respect Reduce Transparency and Increase Contrast. Every icon button gets an `accessibilityLabel`. Hit targets are at least 28pt. Checklist items are exposed as toggles. Footer controls stay reachable by keyboard even though they are hidden visually until hover.

### 6.4 Motion
| Transition | Spec |
|---|---|
| Panel show/hide | Slide from the anchor edge with a spring (`response 0.35, damping 0.88`) that can be interrupted mid-flight |
| Folder List ↔ Folder View | Horizontal push. The header title crossfades, and the back chevron slides in. |
| Footer reveal | 120ms fade |
| Reorder / drop gaps | Spring (`response 0.3, damping 0.85`) |
| Reduce Motion | All of the above become 150ms crossfades |

---

## 7. Show / Hide Behavior

| Trigger | Behavior |
|---|---|
| Pointer pushes against the anchor edge for ≥ 300ms | **Show (default on, D3)** |
| Click the OpenBar | Toggle |
| Global shortcut (default `⌥⌘N`) | Toggle |
| Menu bar extra | Show / Pin |
| Click outside / Esc at the root | Hide, unless pinned |
| Dragging a file toward the edge | Show, so the drop in screenshot 4 can land even when the panel is hidden *(inferred)* |

---

## 8. Keyboard

| Key | Action |
|---|---|
| ↑ / ↓ | Move the selection (rows or cards) |
| Return | Open the Folder / start editing the card |
| ⌘N | New Folder (List) / new NoteBlock (Folder View) |
| ⌘F | Search |
| ⌘E | Toggle BlockEditMode on the focused card |
| ⌘⌫ | Delete the selection (with confirmation for Folders) |
| ⌘Z | Undo the last delete, move, or reorder |
| ⌥⌘↑ / ⌥⌘↓ | Move the selected card up / down |
| ⌘⇧M | Move the selected card to another Folder |
| ⌘[ / Esc | Back; at the root, hide |
| ⌘, | Settings |

---

## 9. Architecture Mapping

| Concern | Owner |
|---|---|
| `NSPanel`, edge anchoring, resize drag, edge-hover detection, hotkey, OpenBar | Swift (`macos/`), AppKit |
| Cards, rows, footer, search UI, drag previews | SwiftUI in `NSHostingView` |
| Note text rendering and editing | `NSTextView` / TextKit 2 (ADR-0003, ADR-0005) |
| Folder summaries, NoteBlock snapshots, ordering, pins, tints, sizes | Rust core via CoreBridge |
| Markdown parsing (highlight, checklist, swatch, file-shortcut spans) | Rust core returns spans; Swift styles them |
| File shortcuts | Swift creates the security-scoped bookmark; Rust stores the opaque bookmark data in the Vault |
| Card height (content measure, square cap, fade mask) | Swift layout. It depends on rendered text metrics, so the Rust core stores only width and order. |
| Panel prefs (edge, width per display, handle offset, pinned, hover reveal) | Schema-versioned settings in the Rust core |

Proposed bridge types:
```rust
pub struct FolderSummary { pub id: String, pub name: String, pub note_count: u32, pub pinned: bool }

pub enum NoteTint { None, Blue, Pink, Green, Yellow, Purple, Orange, Gray }

pub struct NoteBlockSnapshot {
    pub id: String,
    pub title: String,
    pub markdown: String,
    pub order: u32,               // position in the single-column stack; width is always full (D8), height derived in Swift (D7)
    pub pinned: bool,
    pub tint: NoteTint,
    pub modified_at_unix: i64,
    pub modified_display: String, // locale-formatted (Jalali for fa)
}
```

---

## 10. Acceptance Criteria

1. Showing the panel never changes the frontmost app.
2. The panel appears over full-screen apps and on every Space.
3. Dragging the inner edge or the OpenBar resizes the panel live, and the width persists across relaunch per display.
4. Folders cannot be nested in any way: not by creating, dropping, or renaming with a path.
5. With default settings, pushing the pointer against the anchor edge opens the panel.
6. The Folder List matches screenshots 1–2: separate header and body cards, a blue folder icon, a trailing count, and Trash disabled until a row is selected.
7. Opening a Folder shows the back chevron and the Folder name, and each NoteBlock renders as its own card with a gap between cards.
8. Tinted notes show both a tinted background and a tinted title. Untinted notes are white in light mode.
9. The footer (Aa, tint, more, timestamp, share, delete) appears only on the hovered or focused card.
10. `==text==` renders highlighted, `- [ ]` toggles with one click, and `#rrggbb` shows a swatch but copies as hex text.
11. Dropping a Finder file, image included, creates a note with a working **linked** file shortcut. Nothing is copied into the Vault, and the shortcut still opens after the app relaunches and after the file is moved.
12. On macOS 15, the Material fallback has the same layout. Reduce Motion and Reduce Transparency are respected.
13. A one-line note renders a short card. A note longer than the cap renders exactly square (height == width ±1pt) with a bottom fade, and typing more text never changes its height.
14. Widening the panel reflows card heights live, so the square cap follows the new width.
15. Dragging the OpenBar vertically moves it, and the position persists. A horizontal drag resizes the panel, and a click toggles it.
16. The footer's second icon opens the macOS share picker.
17. Every card spans the full panel width at every panel width. No two cards ever sit side by side.
18. Dragging a card to a new position persists its order across relaunch, and Esc mid-drag cancels the move.
19. An unpinned card cannot be dropped above a pinned card.
20. The tray button moves the note to the chosen Folder: the `.md` file moves on disk, both Folder counts update, and Undo restores it.
21. A card dragged onto the back chevron and then onto a Folder row moves to that Folder.

---

## 11. Open Questions

None at this time.
