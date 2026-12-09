import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class EdgeSidebarKeyboardNavigationTests: XCTestCase {
    private func makeIsolatedWorkspace() throws -> (root: URL, store: WorkspaceStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KenarNevisKeyboardNav-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let store = try WorkspaceStore(
            configDir: config.path,
            vaultOverride: vault.path,
            seedIfEmpty: false
        )
        return (root, store)
    }

    func testCommandLeftBracketNavigatesBackFromFolderAndHidesAtRootMatchingEscape() throws {
        let (root, store) = try makeIsolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        store.createFolder(named: "Alpha")
        let alphaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Alpha" })?.id)

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)
        store.openFolder(alphaId)
        XCTAssertEqual(
            store.activeScreen,
            .folderView(folderId: alphaId),
            "Opening Alpha must transition activeScreen to Folder View"
        )
        XCTAssertTrue(store.isSidebarVisible, "EdgeSidebar must be visible before testing ⌘[")

        // Inside a Folder: ⌘[ navigates back to the Folder List without hiding.
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.leftBracket,
                charactersIgnoringModifiers: "[",
                modifiers: .command
            ),
            "⌘[ inside a Folder must be handled"
        )
        XCTAssertEqual(store.activeScreen, .folderList, "⌘[ inside a Folder must navigate back to Folder List")
        XCTAssertTrue(store.isSidebarVisible, "⌘[ from Folder View must keep EdgeSidebar visible")

        // At root Folder List while pinned: ⌘[ must not hide EdgeSidebar (matching Esc).
        store.updateSettings { $0.keepSidebarOpen = true }
        XCTAssertFalse(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.leftBracket,
                charactersIgnoringModifiers: "[",
                modifiers: .command
            ),
            "⌘[ at root must not hide EdgeSidebar while pinned"
        )
        XCTAssertTrue(store.isSidebarVisible, "Pinned EdgeSidebar must remain visible after ⌘[ at root")

        // At root Folder List while unpinned: ⌘[ hides EdgeSidebar (matching Esc).
        store.updateSettings { $0.keepSidebarOpen = false }
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.leftBracket,
                charactersIgnoringModifiers: "[",
                modifiers: .command
            ),
            "⌘[ at root must hide unpinned EdgeSidebar"
        )
        XCTAssertFalse(store.isSidebarVisible, "Unpinned EdgeSidebar must hide on ⌘[ at root")
    }

    func testNonEditingNavigationShortcutsWorkWithAppKitArrowModifiersAndKeyWindowState() throws {
        let (root, store) = try makeIsolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        store.createFolder(named: "Alpha")
        store.createFolder(named: "Beta")
        let alphaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Alpha" })?.id)
        let betaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Beta" })?.id)

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)
        store.selectFolderRow(alphaId)

        // Simulate real AppKit arrow-key modifier flags (.numericPad + .function) when no text input is active.
        let arrowFlags: NSEvent.ModifierFlags = [.numericPad, .function]
        let reorderFlags: NSEvent.ModifierFlags = [.option, .command, .numericPad, .function]

        // Make panel key without any text input focused (non-editing keyboard navigation state).
        let sidebarPanel = try XCTUnwrap(controller.panel as? EdgeSidebarPanel)
        sidebarPanel.isTextInputFocusAllowed = true
        sidebarPanel.makeKey()
        sidebarPanel.makeFirstResponder(nil)
        store.handleTextInputFocusEnded()

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.downArrow,
                charactersIgnoringModifiers: nil,
                modifiers: arrowFlags
            ),
            "Down arrow with AppKit .numericPad/.function flags must work when no text input is active"
        )
        XCTAssertEqual(store.selectedFolderId, betaId, "Down arrow must move Folder selection to Beta")

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.upArrow,
                charactersIgnoringModifiers: nil,
                modifiers: arrowFlags
            ),
            "Up arrow with AppKit .numericPad/.function flags must work when no text input is active"
        )
        XCTAssertEqual(store.selectedFolderId, alphaId, "Up arrow must move Folder selection back to Alpha")

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.returnKey,
                charactersIgnoringModifiers: "\r",
                modifiers: []
            ),
            "Return must open the selected Folder when panel is key without active text input"
        )
        XCTAssertEqual(
            store.activeScreen,
            .folderView(folderId: alphaId),
            "Return on Alpha must transition activeScreen to Alpha Folder View"
        )

        // Add two NoteBlocks (createBlock inserts at index 0) and verify Folder View navigation, Return, ⌥⌘↑/↓, and ⌘⌫.
        let bottomId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Bottom"))
        let topId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Top"))
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [topId, bottomId],
            "Newly created NoteBlocks must stack with most recent unpinned block at top"
        )
        store.focusedBlockId = topId
        store.handleTextInputFocusEnded()
        sidebarPanel.makeFirstResponder(nil)

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.downArrow,
                charactersIgnoringModifiers: nil,
                modifiers: arrowFlags
            ),
            "Down arrow must move NoteBlock selection in Folder View when no text input is active"
        )
        XCTAssertEqual(store.focusedBlockId, bottomId, "Down arrow must select bottom NoteBlock")

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.upArrow,
                charactersIgnoringModifiers: nil,
                modifiers: reorderFlags
            ),
            "⌥⌘↑ with AppKit arrow flags must reorder selected NoteBlock up when no text input is active"
        )
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [bottomId, topId],
            "⌥⌘↑ must move bottomId above topId"
        )

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.returnKey,
                charactersIgnoringModifiers: "\r",
                modifiers: []
            ),
            "Return must focus selected NoteBlock for editing when no text input is active"
        )
        XCTAssertTrue(store.isTextInputActive, "Return on a NoteBlock must activate text input")
        XCTAssertEqual(
            store.editorFocusRequestBlockId,
            bottomId,
            "Return must request editor focus for the selected NoteBlock"
        )

        // Exit editing via Esc and confirm ⌘⌫ deletes the selected card cleanly.
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.escapeKey,
                charactersIgnoringModifiers: nil,
                modifiers: []
            ),
            "Esc must exit NoteBlock text editing"
        )
        XCTAssertFalse(store.isTextInputActive, "Esc must clear active text editing state")
        XCTAssertTrue(
            controller.panel.canBecomeKey,
            "Exiting text editing via Esc must keep keyboard navigation focus available on EdgeSidebar"
        )

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.deleteKey,
                charactersIgnoringModifiers: nil,
                modifiers: .command
            ),
            "⌘⌫ must delete selected NoteBlock when not editing text"
        )
        XCTAssertFalse(
            store.snapshot.blocks.contains(where: { $0.id == bottomId }),
            "⌘⌫ must remove the selected NoteBlock"
        )
    }

    func testActiveTextInputsRetainArrowsReturnAndCommandDeleteWithoutTriggeringShortcuts() throws {
        let (root, store) = try makeIsolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        store.createFolder(named: "Alpha")
        store.createFolder(named: "Beta")
        let alphaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Alpha" })?.id)
        let initialFolderCount = store.snapshot.folders.count

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)
        let arrowFlags: NSEvent.ModifierFlags = [.numericPad, .function]

        // 1. Folder rename field active on Folder List: arrows, Return, ⌘⌫ must pass through to text field.
        store.selectFolderRow(alphaId)
        store.beginRenamingFolder(alphaId)
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: arrowFlags),
            "Down arrow must pass through while renaming a Folder"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.returnKey, charactersIgnoringModifiers: "\r", modifiers: []),
            "Return must pass through to commit Folder rename"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.deleteKey, charactersIgnoringModifiers: nil, modifiers: .command),
            "⌘⌫ must pass through to text field while renaming a Folder"
        )
        XCTAssertEqual(store.selectedFolderId, alphaId, "Folder selection must not move during rename")
        XCTAssertEqual(store.activeScreen, .folderList, "Return during rename must not navigate into Folder")
        XCTAssertEqual(store.snapshot.folders.count, initialFolderCount, "⌘⌫ during rename must not delete Folder")
        store.cancelFolderRename()

        // 2. Folder search field active: arrows, Return, ⌘⌫ must pass through to search field.
        store.selectFolderRow(alphaId)
        store.presentSearch()
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: arrowFlags),
            "Down arrow must pass through while Folder search is focused"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.returnKey, charactersIgnoringModifiers: "\r", modifiers: []),
            "Return must pass through while Folder search is focused"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.deleteKey, charactersIgnoringModifiers: nil, modifiers: .command),
            "⌘⌫ must pass through while Folder search is focused"
        )
        XCTAssertEqual(store.selectedFolderId, alphaId, "Search typing must not move Folder selection")
        XCTAssertEqual(store.activeScreen, .folderList, "Search Return must not open Folder")
        XCTAssertEqual(store.snapshot.folders.count, initialFolderCount, "Search ⌘⌫ must not delete Folder")
        store.dismissSearch()

        // 3. NoteBlock editor active in Folder View: arrows, Return, ⌘⌫, ⌥⌘↑/↓ must pass through.
        store.openFolder(alphaId)
        let firstId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Note 1"))
        _ = try XCTUnwrap(store.createBlock(initialMarkdown: "# Note 2"))
        let initialBlockOrder = store.snapshot.blocks.map(\.id)
        store.requestEditorFocus(for: firstId)

        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: arrowFlags),
            "Down arrow must pass through while editing a NoteBlock"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.upArrow, charactersIgnoringModifiers: nil, modifiers: arrowFlags),
            "Up arrow must pass through while editing a NoteBlock"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.returnKey, charactersIgnoringModifiers: "\r", modifiers: []),
            "Return must pass through to insert newline while editing a NoteBlock"
        )
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.deleteKey, charactersIgnoringModifiers: nil, modifiers: .command),
            "⌘⌫ must pass through to delete line while editing a NoteBlock"
        )
        XCTAssertFalse(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.downArrow,
                charactersIgnoringModifiers: nil,
                modifiers: [.option, .command, .numericPad, .function]
            ),
            "⌥⌘↓ must not reorder NoteBlocks while editing text"
        )
        XCTAssertEqual(store.focusedBlockId, firstId, "Editing arrows must not change selected NoteBlock")
        XCTAssertEqual(store.snapshot.blocks.map(\.id), initialBlockOrder, "Editing must not reorder or delete NoteBlocks")

        // 4. First responder is an NSTextView even if store.isTextInputActive wasn't toggled yet.
        store.handleTextInputFocusEnded()
        let textView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        controller.panel.contentView?.addSubview(textView)
        controller.panel.makeFirstResponder(textView)
        XCTAssertFalse(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.deleteKey, charactersIgnoringModifiers: nil, modifiers: .command),
            "⌘⌫ must pass through whenever an NSTextView is the panel's firstResponder"
        )
        XCTAssertEqual(store.snapshot.blocks.count, 2, "⌘⌫ with NSTextView firstResponder must not delete NoteBlock")
        textView.removeFromSuperview()
    }

    func testNonTextClickGrantsKeyboardNavigationFocusWithoutTextEditingAndResignKeyClearsIt() throws {
        let (root, store) = try makeIsolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        store.createFolder(named: "Disposable")
        let disposableId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Disposable" })?.id)

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)

        let sidebarPanel = try XCTUnwrap(controller.panel as? EdgeSidebarPanel)
        XCTAssertFalse(sidebarPanel.canBecomeKey, "Newly shown EdgeSidebar must not be key-eligible before interaction")

        // Clicking a non-text view inside the panel enables keyboard navigation without entering text-editing mode.
        let clickPoint = NSPoint(
            x: sidebarPanel.frame.width / 2,
            y: sidebarPanel.frame.height / 2
        )
        let mouseDown = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: clickPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: sidebarPanel.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            )
        )
        sidebarPanel.sendEvent(mouseDown)

        XCTAssertTrue(sidebarPanel.canBecomeKey, "Clicking inside EdgeSidebar must allow keyboard navigation focus")
        XCTAssertFalse(sidebarPanel.isTextInputFocusAllowed, "Non-text click must not mark text input focus allowed")
        XCTAssertFalse(controller.isEditingTextInput, "Non-text click must not treat panel as actively editing text")

        // ⌘⌫ on Folder List deletes the selected empty folder even while panel is key for navigation.
        store.selectFolderRow(disposableId)
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.deleteKey,
                charactersIgnoringModifiers: nil,
                modifiers: .command
            ),
            "⌘⌫ on Folder List must delete selected folder while panel has keyboard navigation focus"
        )
        XCTAssertFalse(
            store.snapshot.folders.contains(where: { $0.id == disposableId }),
            "Selected empty folder must be deleted by ⌘⌫"
        )

        // Resigning key clears both text-input and keyboard-navigation focus flags.
        sidebarPanel.resignKey()
        XCTAssertFalse(sidebarPanel.canBecomeKey, "resignKey must clear keyboard navigation key eligibility")
        XCTAssertFalse(sidebarPanel.isTextInputFocusAllowed, "resignKey must clear text input focus flag")
        XCTAssertFalse(
            sidebarPanel.isKeyboardNavigationFocusAllowed,
            "resignKey must clear keyboard navigation focus flag"
        )
    }
}
