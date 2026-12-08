# Native macOS EdgeSidebar via AppKit NSPanel and SwiftUI

KenarNevis targets macOS 15 Sequoia and newer exclusively, rendering its UI in SwiftUI hosted inside a borderless, non-activating floating `NSPanel` rather than a cross-platform Tauri/React WebView (`v0-tauri`).

A screen-edge note utility must glide over regular desktop windows and full-screen Spaces (`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`) without stealing space focus, adopt native macOS vibrancy and macOS 26 Liquid Glass chrome, and start instantly with minimal memory overhead. Eliminating Windows, Linux, mobile, and WebView constraints removes an entire class of window-management and text-input workarounds.

## Considered Options

- **Tauri v2 + React WebView (`v0-tauri`, rejected):** Produced a standard desktop browser window, lacked native full-screen auxiliary `NSPanel` behavior out of the box, and struggled with mixed Persian/Latin cursor movement inside HTML text controls.
- **Pure Swift without Rust (rejected):** Gives up portable, deterministic domain testing and Rust's single-threaded/lock-guarded Vault persistence and Markdown/packing invariants.
