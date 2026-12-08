# Authoritative Rust Core Exposed Through UniFFI

All durable domain state—**Vault** file I/O, **Folder** management, two-column **BentoGrid** packing, Markdown-to-plain-text extraction, Jalali/Persian localization formatting, and schema-versioned settings—lives in a pure Rust library (`crates/kenarnevis-core`) exposed to Swift through a generated UniFFI static library seam (`CoreBridge`).

Keeping Rust authoritative prevents split-brain state between SwiftUI view state and on-disk Markdown files, lets `cargo test` verify every storage, packing, and codec invariant headlessly in milliseconds, and keeps the Swift layer focused strictly on windowing, animation, CoreText rendering, and gesture handling.

## Consequences

- Swift views treat `CoreBridge` snapshots as the source of truth; continuous drag-reorder gestures maintain ephemeral visual preview offsets locally and commit once through `CoreBridge` on drop.
- Building the macOS app runs `scripts/build-core.sh` first to produce `libkenarnevis_core.a` and fresh UniFFI Swift bindings.
