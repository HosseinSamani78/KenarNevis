# Single-Column NoteBlock Stack, Square-Capped Cards, and User-Visible Markdown Vault

_Supersedes [ADR-0004](0004-two-column-bento-and-user-visible-vault.md)._

Each **Folder** arranges its **NoteBlock**s in a single-column vertical stack of full-width floating cards inside **Folder View**, persisted on disk as standard `.md` files inside a user-visible **Vault** directory (`~/Documents/KenarNevis/<Folder>/` by default) paired with `.kenarnevis/layout.json` for pinned-first manual `order_index`, pins, 8-variant accent tints, and per-note typography overrides.

A resizable screen-edge sidebar (220pt to 50% of screen width, defaulting to 300pt) reads far more cleanly when every **NoteBlock** spans the full panel width rather than splitting into narrow half-width tiles. Card height is derived live in Swift from rendered text metrics (`clamp(intrinsicContentHeight + padding, minHeight ≈ 44pt, cardWidth)`), so short notes shrink tightly to fit while long notes cap at an exact square with a bottom-edge alpha fade mask and scroll internally only while focused. Retiring `BentoGrid`, `BlockSize`, and `GridSlot` reduces placement in the Rust core to a single pinned-first `order_index` while preserving the user-visible Markdown Vault and `.kenarnevis/layout.json` metadata split.
