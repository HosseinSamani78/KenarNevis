# Dual-Editable BlockEditModes with Mode-Aware Pasteboard Copy

Every **NoteBlock** can toggle in place (via a compact header control or `⌘E`) between two directly editable **BlockEditMode**s backed by `NSTextView`: `Rendered` (inline Markdown syntax hidden and styled live, with interactive checklists) and `MarkdownFormat` (raw Markdown syntax). Copying (`⌘C`) from `Rendered` writes stripped plain text to `NSPasteboard`, whereas copying from `MarkdownFormat` writes raw Markdown syntax.

Side-by-side split panes waste horizontal space in a narrow screen-edge sidebar, and read-only previews force an extra click before editing or copying. Making both modes directly editable while tailoring `⌘C` to each mode's intent lets users paste clean prose into chats/emails from `Rendered` view or copy exact Markdown markup from `MarkdownFormat` view without manual cleanup.
