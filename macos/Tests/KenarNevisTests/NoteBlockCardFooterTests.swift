import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class NoteBlockCardFooterTests: XCTestCase {
    private func makeIsolatedStore(locale: UiLocale = .en) throws -> (URL, WorkspaceStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("kenarnevis-footer-\(UUID().uuidString)", isDirectory: true)
        let configDir = root.appendingPathComponent("config", isDirectory: true)
        let vaultDir = root.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)

        let store = try WorkspaceStore(
            configDir: configDir.path,
            vaultOverride: vaultDir.path,
            seedIfEmpty: false
        )
        store.setInterfaceLocale(locale)
        return (root, store)
    }

    func testCardFooterMetricsAndBottomFadePositioningAboveFooter() {
        XCTAssertEqual(
            NoteCardFooterMetrics.revealDuration(reduceMotion: false),
            0.12,
            accuracy: 0.001,
            "Card footer must fade in over 120ms normally"
        )
        XCTAssertEqual(
            NoteCardFooterMetrics.revealDuration(reduceMotion: true),
            0.15,
            accuracy: 0.001,
            "Card footer must crossfade over 150ms under Reduce Motion"
        )
        XCTAssertEqual(
            NoteCardFooterMetrics.iconGlyphSize,
            16,
            accuracy: 0.01,
            "Footer icon glyphs must be 16pt"
        )
        XCTAssertGreaterThanOrEqual(
            NoteCardFooterMetrics.buttonHitTarget,
            28,
            "Every footer icon button must have at least a 28pt hit target"
        )

        // When footer is hidden, bottom fade reaches the bottom edge (1.0).
        let hiddenFade = NoteCardFooterMetrics.bottomFadeLocations(
            contentHeight: 252,
            isFooterVisible: false
        )
        XCTAssertEqual(hiddenFade.clearStart, 1.0, accuracy: 0.001, "Hidden footer must fade to the bottom edge")
        XCTAssertLessThan(hiddenFade.opaqueEnd, 1.0, "Fade transition must start above the bottom edge")

        // When footer is visible on a square-capped card (280pt outer -> 252pt inner height with 14pt padding),
        // the 32pt outer footer overlaps the inner text area by 32 - 14 = 18pt.
        let visibleFade = NoteCardFooterMetrics.bottomFadeLocations(
            contentHeight: 252,
            isFooterVisible: true
        )
        let expectedFooterStart = 1.0 - ((NoteCardFooterMetrics.footerHeight - NoteCardLayoutMetrics.innerPadding) / 252.0)
        XCTAssertEqual(
            visibleFade.clearStart,
            expectedFooterStart,
            accuracy: 0.005,
            "Bottom-edge alpha fade must sit immediately above the visible footer"
        )
        XCTAssertLessThan(
            visibleFade.opaqueEnd,
            visibleFade.clearStart,
            "Fade transition must precede the footer boundary"
        )
    }

    func testSharePayloadEmitsPlainTextInRenderedModeAndRawMarkdownInMarkdownFormatMode() {
        let markdown = "# Hello **World**\n- [ ] Buy milk"
        let renderedText = NoteBlockSharePayload.text(for: markdown, editMode: .rendered)
        XCTAssertEqual(
            renderedText,
            "Hello World\n\nBuy milk",
            "Rendered mode Share must emit clean plain text"
        )

        let rawText = NoteBlockSharePayload.text(for: markdown, editMode: .markdownFormat)
        XCTAssertEqual(
            rawText,
            markdown,
            "MarkdownFormat mode Share must emit raw Markdown"
        )
    }

    func testMoveToFolderAndCreateNewFolderUpdatesCountsShowsToastAndUndoes() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceFolder = try XCTUnwrap(store.snapshot.folders.first)
        store.createFolder(named: "Archive")
        let archiveFolder = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Archive" }))

        store.openFolder(sourceFolder.id)
        let noteId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Move Me\nBody"))

        store.moveBlock(noteId, toFolderId: archiveFolder.id)

        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == sourceFolder.id })?.blockCount,
            0,
            "Source folder count must update to 0"
        )
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == archiveFolder.id })?.blockCount,
            1,
            "Destination folder count must update to 1"
        )
        let toast = try XCTUnwrap(store.activeToast, "Moving a note must display a toast")
        XCTAssertEqual(toast.message, "Moved to Archive", "Move toast must name the destination folder")
        XCTAssertTrue(toast.canUndo, "Move toast must offer an Undo action")
        XCTAssertTrue(store.canUndo, "Store must report undo availability after move")

        // Undo from toast restores note back to source folder.
        store.undoLastWorkspaceAction()
        XCTAssertNil(store.activeToast, "Undoing must dismiss the toast")
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == sourceFolder.id })?.blockCount,
            1,
            "Source folder count must return to 1 after Undo"
        )
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == archiveFolder.id })?.blockCount,
            0,
            "Destination folder count must return to 0 after Undo"
        )

        // "New Folder…" flow creates the destination folder and moves the note into it.
        let createdDest = store.createFolderAndMoveBlock(noteId, newFolderName: "Projects")
        XCTAssertEqual(createdDest?.name, "Projects", "New folder created from Move popover must be named Projects")
        XCTAssertEqual(store.activeToast?.message, "Moved to Projects", "Toast must confirm move to newly created folder")
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.name == "Projects" })?.blockCount,
            1,
            "Newly created folder count must be 1 after moving note into it"
        )
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == sourceFolder.id })?.blockCount,
            0,
            "Source folder count must be 0 after moving note to newly created folder"
        )
    }

    func testTrashDeleteMovesNoteToMacOSTrashAndUndoRestoresIt() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try XCTUnwrap(store.snapshot.folders.first)
        store.openFolder(folder.id)
        let noteId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Trash Test\nKeep safe"))
        let blockBefore = try XCTUnwrap(store.snapshot.blocks.first(where: { $0.id == noteId }))
        let originalPath = blockBefore.filePath

        let fakeTrashDir = root.appendingPathComponent("FakeTrash", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeTrashDir, withIntermediateDirectories: true)
        var trashedURLs: [URL] = []
        store.trashNoteItem = { url in
            let dest = fakeTrashDir.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            trashedURLs.append(dest)
            return dest
        }

        store.deleteBlock(noteId)

        XCTAssertTrue(store.snapshot.blocks.isEmpty, "Deleted note must be removed from folder blocks")
        XCTAssertEqual(trashedURLs.count, 1, "Deleting a note must move its .md file to macOS Trash")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: trashedURLs[0].path),
            "Trashed .md file must exist in Trash instead of being hard-deleted"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: originalPath),
            "Original .md path must be removed from Vault after trashing"
        )
        XCTAssertTrue(store.canUndo, "Deleting a note must be undoable")

        // Undo restores the note from Trash back into the Vault.
        store.undoLastWorkspaceAction()
        XCTAssertEqual(store.snapshot.blocks.count, 1, "Undoing delete must restore note to folder")
        XCTAssertEqual(store.snapshot.blocks[0].id, noteId, "Restored note must retain its original id")
        XCTAssertEqual(
            store.snapshot.blocks[0].markdown,
            "# Trash Test\nKeep safe",
            "Restored note must retain its original Markdown content"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: store.snapshot.blocks[0].filePath),
            "Restored .md file must exist in Vault after Undo"
        )
    }

    func testDuplicateBlockAndCommandZUndoInEdgePanelController() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try XCTUnwrap(store.snapshot.folders.first)
        store.openFolder(folder.id)
        let firstId = try XCTUnwrap(store.createBlock(initialMarkdown: "# First"))
        store.setBlockTint(firstId, tint: .green)

        let dupId = store.duplicateBlock(firstId)
        XCTAssertNotNil(dupId, "Duplicating a note must return the new block id")
        XCTAssertEqual(store.snapshot.blocks.count, 2, "Duplicating must add a second note to the folder")
        XCTAssertEqual(
            store.snapshot.blocks.first(where: { $0.id == dupId })?.tint,
            .green,
            "Duplicated note must preserve the source note's tint"
        )

        let beforeOrder = store.snapshot.blocks.map(\.id)
        store.reorderBlock(beforeOrder[1], toVisualIndex: 0)
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [beforeOrder[1], beforeOrder[0]],
            "Reordering must move the second block to index 0"
        )

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        store.isSidebarVisible = true

        // ⌘⇧M opens the Move to Folder popover for the focused/selected card.
        let handledMoveShortcut = controller.handleKeyDown(
            keyCode: 46,
            charactersIgnoringModifiers: "m",
            modifiers: [.command, .shift]
        )
        XCTAssertTrue(handledMoveShortcut, "⌘⇧M must open the Move to Folder popover in Folder View")
        XCTAssertNotNil(store.movePopoverBlockId, "⌘⇧M must target a note block for the Move popover")

        // While actively editing text, ⌘Z must NOT intercept text undo.
        store.setTextInputFocus(true)
        let interceptedWhileEditing = controller.handleKeyDown(
            keyCode: 6,
            charactersIgnoringModifiers: "z",
            modifiers: .command
        )
        XCTAssertFalse(
            interceptedWhileEditing,
            "⌘Z must pass through to NSTextView while text input is active"
        )

        // When not editing text, ⌘Z triggers workspace-level Undo and restores previous order.
        store.setTextInputFocus(false)
        let handledWorkspaceUndo = controller.handleKeyDown(
            keyCode: 6,
            charactersIgnoringModifiers: "z",
            modifiers: .command
        )
        XCTAssertTrue(handledWorkspaceUndo, "⌘Z must handle workspace-level Undo when not editing text")
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            beforeOrder,
            "⌘Z must restore the previous note order"
        )
    }
}
