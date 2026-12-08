# Two-Column BentoGrid and User-Visible Markdown Vault

> **Status: Superseded** by [ADR-0006 (Single-Column NoteBlock Stack, Square-Capped Cards, and User-Visible Markdown Vault)](0006-single-column-noteblock-stack-and-user-visible-vault.md).

Each **Folder** arranges its **NoteBlock**s in a fixed two-column **BentoGrid** supporting three **BlockSize** footprints (`1x1`, `2x1`, `2x2`), persisted on disk as standard `.md` files inside a user-visible **Vault** directory (`~/Documents/KenarNevis/<Folder>/` by default) paired with `.kenarnevis/layout.json` for grid order, sizes, pins, tints, and per-note typography overrides.

A vertical screen-edge sidebar (~380pt wide) cannot meaningfully host 12-column responsive web dashboards; a fixed two-column grid keeps blocks crisp, scannable, and distraction-free while still distinguishing compact `1x1` tiles from `2x1` and `2x2` notes. Storing clean `.md` files in `~/Documents/KenarNevis` keeps user notes human-readable in Finder and external tools while isolating layout churn inside `.kenarnevis/layout.json`.
