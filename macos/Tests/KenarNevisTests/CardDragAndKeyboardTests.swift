import AppKit
import SwiftUI
import XCTest
@testable import KenarNevisKit
import KenarNevisCoreBindings

final class CardDragAndKeyboardTests: XCTestCase {

    @MainActor
    private func makeTemporaryWorkspace(
        prefix: String
    ) throws -> (store: WorkspaceStore, tempRoot: URL, configDir: URL, vaultDir: URL, trashDir: URL) {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        let configDir = tempRoot.appendingPathComponent("config", isDirectory: true)
        let vaultDir = tempRoot.appendingPathComponent("vault", isDirectory: true)
        let trashDir = tempRoot.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)

        let store = try WorkspaceStore(
            configDir: configDir.path,
            vaultOverride: vaultDir.path,
            seedIfEmpty: false
        )
        store.trashNoteItem = { url in
            let dst = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: dst)
            return dst
        }
        store.trashFolderItem = { url in
            let dst = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: dst)
            return dst
        }
        return (store, tempRoot, configDir, vaultDir, trashDir)
    }

    func testDragStartPolicyRespectsTitleEmptyPaddingBodyTextHoldAndEditMode() {
        XCTAssertTrue(
            CardDragGesturePolicy.canStartImmediateDrag(zone: .titleArea, isEditing: false),
            "Pressing and dragging the title area should start card drag immediately"
        )
        XCTAssertTrue(
            CardDragGesturePolicy.canStartImmediateDrag(zone: .emptyPadding, isEditing: false),
            "Pressing and dragging empty card padding should start card drag immediately"
        )
        XCTAssertFalse(
            CardDragGesturePolicy.canStartImmediateDrag(zone: .bodyText, isEditing: false),
            "Dragging on body text should select text rather than immediately starting a card drag"
        )

        XCTAssertEqual(
            CardDragMetrics.holdToDragDuration,
            0.30,
            accuracy: 0.001,
            "Press-and-hold drag threshold must be 300ms"
        )
        XCTAssertTrue(
            CardDragGesturePolicy.canStartHoldDrag(zone: .bodyText, isEditing: false),
            "300ms press-and-hold on body text should start card drag when not editing"
        )
        XCTAssertTrue(
            CardDragGesturePolicy.canStartHoldDrag(zone: .titleArea, isEditing: false),
            "300ms press-and-hold on title area should start card drag"
        )

        XCTAssertTrue(
            CardDragGesturePolicy.canStartImmediateDrag(zone: .titleArea, isEditing: true),
            "Title area remains draggable while card is in edit mode"
        )
        XCTAssertFalse(
            CardDragGesturePolicy.canStartImmediateDrag(zone: .emptyPadding, isEditing: true),
            "Empty padding should not initiate drag while card is in edit mode"
        )
        XCTAssertFalse(
            CardDragGesturePolicy.canStartHoldDrag(zone: .bodyText, isEditing: true),
            "Body text hold should not initiate drag while card is in edit mode"
        )
        XCTAssertFalse(
            CardDragGesturePolicy.canStartHoldDrag(zone: .emptyPadding, isEditing: true),
            "Empty padding hold should not initiate drag while card is in edit mode"
        )
    }

    func testLiftMetricsAndPinnedBoundaryClampingInEphemeralOrder() {
        XCTAssertEqual(CardDragMetrics.liftScale, 1.03, accuracy: 0.0001, "Lifted card scale must be 1.03")
        XCTAssertEqual(CardDragMetrics.liftedShadowY, 8.0, accuracy: 0.0001, "Lifted shadow Y offset must be 8pt")
        XCTAssertEqual(CardDragMetrics.liftedShadowBlur, 20.0, accuracy: 0.0001, "Lifted shadow blur must be 20pt")
        XCTAssertEqual(CardDragMetrics.liftedShadowOpacity, 0.18, accuracy: 0.0001, "Lifted shadow opacity must be 18%")
        XCTAssertEqual(CardDragMetrics.autoScrollEdgeBand, 40.0, accuracy: 0.0001, "Auto-scroll edge band must be 40pt")
        XCTAssertEqual(CardDragMetrics.backChevronDwellDuration, 0.50, accuracy: 0.0001, "Back-chevron dwell must be 500ms")

        let initialItems: [CardDragSlotItem] = [
            CardDragSlotItem(id: "p1", pinned: true),
            CardDragSlotItem(id: "p2", pinned: true),
            CardDragSlotItem(id: "u1", pinned: false),
            CardDragSlotItem(id: "u2", pinned: false),
            CardDragSlotItem(id: "u3", pinned: false),
        ]

        var machine = CardDragReorderStateMachine(
            draggedBlockId: "u3",
            sourceFolderId: "folder-a",
            items: initialItems,
            draggedCardHeight: 120,
            pointerLocation: CGPoint(x: 100, y: 400),
            grabOffset: CGSize(width: 20, height: 20)
        )
        machine.updateProposedIndex(0)
        XCTAssertEqual(
            machine.ephemeralOrder,
            ["p1", "p2", "u3", "u1", "u2"],
            "Unpinned card must not visually cross above pinned cards"
        )
        XCTAssertEqual(
            machine.commitReorderTarget()?.targetVisualIndex,
            2,
            "Committed reorder index for unpinned card dragged above pinned section must clamp to pinnedCount"
        )

        var pinnedMachine = CardDragReorderStateMachine(
            draggedBlockId: "p1",
            sourceFolderId: "folder-a",
            items: initialItems,
            draggedCardHeight: 120,
            pointerLocation: CGPoint(x: 100, y: 80),
            grabOffset: CGSize(width: 20, height: 20)
        )
        pinnedMachine.updateProposedIndex(4)
        XCTAssertEqual(
            pinnedMachine.ephemeralOrder,
            ["p2", "p1", "u1", "u2", "u3"],
            "Pinned card must reorder only among pinned cards"
        )
        XCTAssertEqual(
            pinnedMachine.commitReorderTarget()?.targetVisualIndex,
            1,
            "Committed reorder index for pinned card dragged below pinned section must clamp to pinnedCount - 1"
        )
    }

    func testAutoScrollVelocityScalesWithEdgeProximityAndStopsOutsideViewport() {
        let minY: CGFloat = 60
        let maxY: CGFloat = 560

        XCTAssertEqual(
            CardDragReorderStateMachine.autoScrollDelta(
                pointerY: 300,
                viewportMinY: minY,
                viewportMaxY: maxY
            ),
            0,
            accuracy: 0.001,
            "Pointer in the middle of the stack must not auto-scroll"
        )

        XCTAssertEqual(
            CardDragReorderStateMachine.autoScrollDelta(
                pointerY: 20,
                viewportMinY: minY,
                viewportMaxY: maxY
            ),
            0,
            accuracy: 0.001,
            "Pointer above the stack viewport (e.g. over Header Card back chevron) must not auto-scroll"
        )
        XCTAssertEqual(
            CardDragReorderStateMachine.autoScrollDelta(
                pointerY: 600,
                viewportMinY: minY,
                viewportMaxY: maxY
            ),
            0,
            accuracy: 0.001,
            "Pointer below the stack viewport must not auto-scroll"
        )

        let midTop = CardDragReorderStateMachine.autoScrollDelta(
            pointerY: minY + 20,
            viewportMinY: minY,
            viewportMaxY: maxY
        )
        let nearTop = CardDragReorderStateMachine.autoScrollDelta(
            pointerY: minY + 2,
            viewportMinY: minY,
            viewportMaxY: maxY
        )
        XCTAssertLessThan(midTop, 0, "Hovering within top 40pt must scroll upward")
        XCTAssertLessThan(nearTop, midTop, "Closer to top edge must scroll faster")

        let midBottom = CardDragReorderStateMachine.autoScrollDelta(
            pointerY: maxY - 20,
            viewportMinY: minY,
            viewportMaxY: maxY
        )
        let nearBottom = CardDragReorderStateMachine.autoScrollDelta(
            pointerY: maxY - 2,
            viewportMinY: minY,
            viewportMaxY: maxY
        )
        XCTAssertGreaterThan(midBottom, 0, "Hovering within bottom 40pt must scroll downward")
        XCTAssertGreaterThan(nearBottom, midBottom, "Closer to bottom edge must scroll faster")
    }

    func testBackChevronDwellTransitionsAfter500msAndCrossFolderDropTargetsNonSourceFolder() {
        let items = [
            CardDragSlotItem(id: "b1", pinned: false),
            CardDragSlotItem(id: "b2", pinned: false),
        ]
        var machine = CardDragReorderStateMachine(
            draggedBlockId: "b1",
            sourceFolderId: "folder-src",
            items: items,
            draggedCardHeight: 96,
            pointerLocation: CGPoint(x: 20, y: 20),
            grabOffset: .zero
        )

        XCTAssertEqual(
            machine.evaluateBackChevronHover(isOverChevron: true, now: 10.0),
            .waiting(remaining: 0.50),
            "Initial back-chevron hover must begin a 500ms dwell timer"
        )
        if case let .waiting(remaining) = machine.evaluateBackChevronHover(isOverChevron: true, now: 10.35) {
            XCTAssertEqual(remaining, 0.15, accuracy: 0.01, "Remaining dwell should be ~150ms after 350ms")
        } else {
            XCTFail("Expected waiting state before 500ms dwell elapses")
        }

        XCTAssertEqual(
            machine.evaluateBackChevronHover(isOverChevron: false, now: 10.40),
            .idle,
            "Leaving the back chevron before 500ms must reset dwell state to idle"
        )

        _ = machine.evaluateBackChevronHover(isOverChevron: true, now: 20.0)
        XCTAssertEqual(
            machine.evaluateBackChevronHover(isOverChevron: true, now: 20.50),
            .springToFolderList,
            "Hovering on back chevron for 500ms must trigger springToFolderList"
        )
        XCTAssertTrue(
            machine.didSpringToFolderList,
            "State machine must record transition to Folder List after 500ms dwell"
        )

        machine.updateHoveredFolderRow("folder-src")
        XCTAssertNil(
            machine.hoveredTargetFolderId,
            "Source folder must not be highlighted as a cross-folder drop target"
        )

        machine.updateHoveredFolderRow("folder-dst")
        XCTAssertEqual(
            machine.hoveredTargetFolderId,
            "folder-dst",
            "Hovering a destination folder row must highlight it"
        )
        let moveCommit = machine.commitCrossFolderMoveTarget()
        XCTAssertEqual(moveCommit?.blockId, "b1", "Cross-folder drop must commit the dragged block ID")
        XCTAssertEqual(moveCommit?.targetFolderId, "folder-dst", "Cross-folder drop must commit the hovered destination folder ID")
    }

    @MainActor
    func testWorkspaceStoreDragReorderPersistsAcrossReopenCancelsOnOutsideDropAndUndoes() throws {
        let env = try makeTemporaryWorkspace(prefix: "kn-drag-reorder")
        defer { try? FileManager.default.removeItem(at: env.tempRoot) }
        let store = env.store

        store.createFolder(named: "Work")
        let folderId = try XCTUnwrap(store.snapshot.folders.first?.id)
        store.openFolder(folderId)

        let idC = try XCTUnwrap(store.createBlock(initialMarkdown: "# Note C"))
        let idB = try XCTUnwrap(store.createBlock(initialMarkdown: "# Note B"))
        let idA = try XCTUnwrap(store.createBlock(initialMarkdown: "# Note A"))
        store.toggleBlockPin(idA)
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [idA, idB, idC],
            "Initial visual stack should place pinned idA above unpinned idB and idC"
        )

        store.sidebarRootSize = CGSize(width: 300, height: 600)
        XCTAssertTrue(
            store.isPointInsideSidebar(CGPoint(x: 150, y: 300)),
            "Point within sidebar bounds must be detected as inside panel"
        )
        XCTAssertFalse(
            store.isPointInsideSidebar(CGPoint(x: 340, y: 300)),
            "Point beyond right edge of sidebar must be detected as outside panel"
        )
        XCTAssertFalse(
            store.isPointInsideSidebar(CGPoint(x: 150, y: 650)),
            "Point beyond bottom edge of sidebar must be detected as outside panel"
        )

        store.folderCardFramesInSidebar = [
            idA: CGRect(x: 0, y: 60, width: 280, height: 80),
            idB: CGRect(x: 0, y: 150, width: 280, height: 80),
            idC: CGRect(x: 0, y: 240, width: 280, height: 80),
        ]

        // 1. Drag unpinned idC above pinned idA -> ephemeral clamps below pinned idA.
        store.beginCardDrag(
            blockId: idC,
            cardHeight: 80,
            cardWidth: 280,
            pointerLocation: CGPoint(x: 120, y: 260),
            grabOffset: CGSize(width: 120, height: 20)
        )
        store.updateCardDrag(pointerLocation: CGPoint(x: 120, y: 70), now: 100.0)
        XCTAssertEqual(
            store.displayedBlocksForFolderView.map(\.id),
            [idA, idC, idB],
            "Ephemeral drag order must clamp unpinned card below pinned card"
        )
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [idA, idB, idC],
            "Authoritative Rust snapshot must remain unchanged until drop (ADR-0002)"
        )

        // 2. Dropping outside panel cancels cleanly without mutating Rust state.
        store.finishCardDrag(insidePanel: false)
        XCTAssertNil(store.activeCardDrag, "Outside drop must clear active drag state")
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [idA, idB, idC],
            "Outside drop must preserve original block order"
        )

        // 3. Drag again and drop inside panel -> commits once, persists across reopen, and undoes with ⌘Z.
        store.beginCardDrag(
            blockId: idC,
            cardHeight: 80,
            cardWidth: 280,
            pointerLocation: CGPoint(x: 120, y: 260),
            grabOffset: CGSize(width: 120, height: 20)
        )
        store.updateCardDrag(pointerLocation: CGPoint(x: 120, y: 160), now: 101.0)
        store.finishCardDrag(insidePanel: true)
        XCTAssertNil(store.activeCardDrag, "Inside drop must clear active drag state")
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [idA, idC, idB],
            "Inside drop must commit new block order via CoreBridge"
        )

        let reopened = try WorkspaceStore(
            configDir: env.configDir.path,
            vaultOverride: env.vaultDir.path,
            seedIfEmpty: false
        )
        reopened.openFolder(folderId)
        XCTAssertEqual(
            reopened.snapshot.blocks.map(\.id),
            [idA, idC, idB],
            "Committed card reorder must persist across engine relaunch"
        )

        XCTAssertTrue(store.canUndo, "Committed card reorder must push onto workspace undo stack")
        store.undoLastWorkspaceAction()
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [idA, idB, idC],
            "Workspace undo must restore previous card order"
        )
    }

    @MainActor
    func testWorkspaceStoreBackChevronCrossFolderDragMovesNoteShowsToastAndUndoes() throws {
        let env = try makeTemporaryWorkspace(prefix: "kn-cross-folder")
        defer { try? FileManager.default.removeItem(at: env.tempRoot) }
        let store = env.store

        store.createFolder(named: "Inbox")
        store.createFolder(named: "Archive")
        let inbox = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Inbox" }))
        let archive = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Archive" }))
        store.openFolder(inbox.id)

        let noteId = try XCTUnwrap(store.createBlock(initialMarkdown: "# Cross Folder Note"))
        store.backChevronFrameInSidebar = CGRect(x: 8, y: 12, width: 28, height: 28)
        store.folderRowFramesInSidebar = [
            inbox.id: CGRect(x: 12, y: 80, width: 260, height: 32),
            archive.id: CGRect(x: 12, y: 114, width: 260, height: 32),
        ]

        store.beginCardDrag(
            blockId: noteId,
            cardHeight: 80,
            cardWidth: 280,
            pointerLocation: CGPoint(x: 120, y: 120),
            grabOffset: CGSize(width: 20, height: 20)
        )
        store.updateCardDrag(pointerLocation: CGPoint(x: 20, y: 24), now: 10.0)
        XCTAssertEqual(
            store.activeScreen,
            .folderView(folderId: inbox.id),
            "Screen must remain on Folder View before 500ms back-chevron dwell completes"
        )
        store.updateCardDrag(pointerLocation: CGPoint(x: 20, y: 24), now: 10.55)
        XCTAssertEqual(
            store.activeScreen,
            .folderList,
            "Hovering on back chevron for 500ms must spring back to Folder List"
        )

        store.updateCardDrag(pointerLocation: CGPoint(x: 100, y: 130), now: 10.70)
        XCTAssertEqual(
            store.activeCardDrag?.hoveredTargetFolderId,
            archive.id,
            "Hovering over Archive row during cross-folder drag must highlight Archive"
        )

        store.finishCardDrag(insidePanel: true)
        XCTAssertNil(store.activeCardDrag, "Dropping on destination Folder row must end drag session")
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == inbox.id })?.blockCount,
            0,
            "Source Folder count must decrement after cross-folder drop"
        )
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == archive.id })?.blockCount,
            1,
            "Destination Folder count must increment after cross-folder drop"
        )
        XCTAssertTrue(
            store.activeToast?.message.contains("Archive") == true,
            "Cross-folder drop must show 'Moved to <Folder>' toast"
        )
        XCTAssertEqual(
            store.activeToast?.canUndo,
            true,
            "Cross-folder drop toast must expose Undo action"
        )

        store.undoLastWorkspaceAction()
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == inbox.id })?.blockCount,
            1,
            "Undo after cross-folder drop must restore note to source Folder"
        )
        XCTAssertEqual(
            store.snapshot.folders.first(where: { $0.id == archive.id })?.blockCount,
            0,
            "Undo after cross-folder drop must remove note from destination Folder"
        )
    }

    @MainActor
    func testCompleteSectionEightKeyboardShortcutsAcrossFolderListAndFolderView() throws {
        let env = try makeTemporaryWorkspace(prefix: "kn-shortcuts")
        defer { try? FileManager.default.removeItem(at: env.tempRoot) }
        let store = env.store

        store.createFolder(named: "Alpha")
        store.createFolder(named: "Beta")
        let alphaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Alpha" })?.id)
        let betaId = try XCTUnwrap(store.snapshot.folders.first(where: { $0.name == "Beta" })?.id)

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        store.isSidebarVisible = true
        store.activeScreen = .folderList
        store.selectFolderRow(alphaId)

        // 1. Folder List: ↑ / ↓ moves selection; Return opens selected Folder.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: []),
            "Down arrow in Folder List must be handled"
        )
        XCTAssertEqual(store.selectedFolderId, betaId, "Down arrow in Folder List must select Beta")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.upArrow, charactersIgnoringModifiers: nil, modifiers: []),
            "Up arrow in Folder List must be handled"
        )
        XCTAssertEqual(store.selectedFolderId, alphaId, "Up arrow in Folder List must select Alpha")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.returnKey, charactersIgnoringModifiers: "\r", modifiers: []),
            "Return in Folder List must open selected Folder"
        )
        XCTAssertEqual(store.activeScreen, .folderView(folderId: alphaId), "Return must navigate to Alpha Folder View")

        // 2. Folder View: ⌘N creates NoteBlock below pinned blocks and focuses for typing.
        let p1 = try XCTUnwrap(store.createBlock(initialMarkdown: "# Pinned First"))
        store.toggleBlockPin(p1)
        let u1 = try XCTUnwrap(store.createBlock(initialMarkdown: "# Second Card"))
        store.setTextInputFocus(false)

        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "n", modifiers: .command),
            "⌘N in Folder View must be handled"
        )
        let createdByShortcut = try XCTUnwrap(store.focusedBlockId)
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [p1, createdByShortcut, u1],
            "⌘N must insert new NoteBlock below pinned blocks"
        )
        XCTAssertEqual(store.editorFocusRequestBlockId, createdByShortcut, "⌘N must request editor focus on new card")
        XCTAssertTrue(store.isTextInputActive, "⌘N must activate text input for typing")

        // 3. Esc while editing exits edit mode keeping the card selected.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc while editing must be handled"
        )
        XCTAssertFalse(store.isTextInputActive, "Esc while editing must exit edit mode")
        XCTAssertEqual(store.focusedBlockId, createdByShortcut, "Esc while editing must keep the card selected")
        XCTAssertEqual(store.activeScreen, .folderView(folderId: alphaId), "Esc while editing must not navigate back yet")

        // 4. Folder View: ↑ / ↓ moves selection across NoteBlock cards.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: []),
            "Down arrow in Folder View must move card selection"
        )
        XCTAssertEqual(store.focusedBlockId, u1, "Down arrow in Folder View must select next card u1")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.upArrow, charactersIgnoringModifiers: nil, modifiers: []),
            "Up arrow in Folder View must move card selection"
        )
        XCTAssertEqual(store.focusedBlockId, createdByShortcut, "Up arrow in Folder View must select previous card")

        // 5. Return in Folder View starts editing selected card.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.returnKey, charactersIgnoringModifiers: "\r", modifiers: []),
            "Return in Folder View must start editing selected card"
        )
        XCTAssertEqual(store.editorFocusRequestBlockId, createdByShortcut, "Return must focus selected card for editing")
        XCTAssertTrue(store.isTextInputActive, "Return must activate text input")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc must exit card edit mode"
        )
        XCTAssertFalse(store.isTextInputActive, "Text input must be inactive after Esc")

        // 6. ⌥⌘↓ / ⌥⌘↑ reorders selected card respecting pinned boundary + ⌘Z undo.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.upArrow, charactersIgnoringModifiers: nil, modifiers: [.option, .command]),
            "⌥⌘↑ must be handled in Folder View"
        )
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [p1, createdByShortcut, u1],
            "Unpinned card must not move above pinned card via ⌥⌘↑"
        )

        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.downArrow, charactersIgnoringModifiers: nil, modifiers: [.option, .command]),
            "⌥⌘↓ must be handled in Folder View"
        )
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [p1, u1, createdByShortcut],
            "⌥⌘↓ must move selected card down one position"
        )

        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "z", modifiers: .command),
            "⌘Z must undo reorder"
        )
        XCTAssertEqual(
            store.snapshot.blocks.map(\.id),
            [p1, createdByShortcut, u1],
            "⌘Z must restore previous card order"
        )

        // 7. ⌘E toggles BlockEditMode on focused card.
        let beforeMode = store.snapshot.blocks.first(where: { $0.id == createdByShortcut })?.editMode
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "e", modifiers: .command),
            "⌘E must toggle BlockEditMode"
        )
        let afterMode = store.snapshot.blocks.first(where: { $0.id == createdByShortcut })?.editMode
        XCTAssertNotEqual(beforeMode, afterMode, "⌘E must switch focused card between Rendered and MarkdownFormat")

        // 8. ⌘⇧M opens Move to Folder popover for selected card.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "m", modifiers: [.command, .shift]),
            "⌘⇧M must open Move to Folder popover"
        )
        XCTAssertEqual(store.movePopoverBlockId, createdByShortcut, "⌘⇧M must target the currently selected card")
        store.movePopoverBlockId = nil

        // 9. ⌘⌫ in Folder View Trash-deletes selected card and ⌘Z restores it.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.deleteKey, charactersIgnoringModifiers: nil, modifiers: .command),
            "⌘⌫ in Folder View must Trash-delete selected card"
        )
        XCTAssertFalse(
            store.snapshot.blocks.contains(where: { $0.id == createdByShortcut }),
            "Deleted card must disappear from Folder View"
        )
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "z", modifiers: .command),
            "⌘Z must undo card deletion"
        )
        XCTAssertTrue(
            store.snapshot.blocks.contains(where: { $0.id == createdByShortcut }),
            "⌘Z must restore Trash-deleted card"
        )

        // 10. Esc mid-drag cancels drag cleanly without leaving Folder View.
        store.beginCardDrag(
            blockId: u1,
            cardHeight: 80,
            cardWidth: 280,
            pointerLocation: CGPoint(x: 100, y: 120),
            grabOffset: .zero
        )
        XCTAssertNotNil(store.activeCardDrag, "Active card drag must be present before Esc")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc mid-drag must be handled"
        )
        XCTAssertNil(store.activeCardDrag, "Esc mid-drag must cancel the active drag")
        XCTAssertEqual(store.activeScreen, .folderView(folderId: alphaId), "Esc mid-drag must keep user in Folder View")

        // 11. ⌘F opens search; Esc dismisses search.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "f", modifiers: .command),
            "⌘F must open search"
        )
        XCTAssertTrue(store.isSearchVisible, "Search bar must become visible after ⌘F")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc must dismiss search"
        )
        XCTAssertFalse(store.isSearchVisible, "Search bar must close after Esc")

        // 12. ⌘, toggles Settings in Folder View; Esc closes Settings.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: ",", modifiers: .command),
            "⌘, must open Settings"
        )
        XCTAssertTrue(store.isSettingsPresented, "Settings popover must open after ⌘,")
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc must close Settings popover"
        )
        XCTAssertFalse(store.isSettingsPresented, "Settings popover must dismiss after Esc")

        // 13. ⌘[ navigates back to Folder List; Esc at root hides panel unless pinned.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "[", modifiers: .command),
            "⌘[ in Folder View must navigate back to Folder List"
        )
        XCTAssertEqual(store.activeScreen, .folderList, "⌘[ must return to Folder List")

        store.updateSettings { $0.keepSidebarOpen = true }
        _ = controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: [])
        XCTAssertTrue(store.isSidebarVisible, "Esc at root must not hide panel when pinned")

        store.updateSettings { $0.keepSidebarOpen = false }
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: EdgePanelController.KeyCode.escapeKey, charactersIgnoringModifiers: nil, modifiers: []),
            "Esc at root must hide unpinned panel"
        )
        XCTAssertFalse(store.isSidebarVisible, "Esc at root must hide panel when unpinned")
    }

    @MainActor
    func testSearchQueryHighlightsAllCaseInsensitiveMatchesInRenderedAndMarkdownModes() {
        let textView = DualModeNSTextView()
        let pairing = FontPairing(
            persianFamily: "Vazirmatn",
            latinFamily: "SF Pro Text",
            fontSize: 14.5,
            lineSpacing: 1.35,
            writingDirection: .auto
        )
        let markdown = "# Project Alpha\nReview alpha notes and ALPHA checklist."

        for mode in [BlockEditMode.rendered, BlockEditMode.markdownFormat] {
            DualModeMarkdownStyler.applyStyling(
                to: textView,
                markdown: markdown,
                mode: mode,
                pairing: pairing,
                blockOverride: nil,
                effectiveDirection: .leftToRight,
                tint: .none,
                isDarkMode: false,
                numeralKind: .latin,
                searchQuery: "alpha"
            )

            let storage = textView.textStorage!
            var highlightedRanges: [NSRange] = []
            storage.enumerateAttribute(
                .kenarSearchMatch,
                in: NSRange(location: 0, length: storage.length),
                options: []
            ) { value, range, _ in
                if (value as? Bool) == true {
                    highlightedRanges.append(range)
                    XCTAssertNotNil(
                        storage.attribute(.backgroundColor, at: range.location, effectiveRange: nil),
                        "Search match range in \(mode) mode must have a visible background highlight color"
                    )
                }
            }
            XCTAssertEqual(
                highlightedRanges.count,
                3,
                "Expected all 3 case-insensitive occurrences of 'alpha' to be highlighted in \(mode) mode"
            )
        }
    }

    @MainActor
    func testMountedDualModeTextViewAppliesUpdatesAndClearsSearchHighlightsLive() throws {
        let pairing = FontPairing(
            persianFamily: "Vazirmatn",
            latinFamily: "SF Pro Text",
            fontSize: 14.5,
            lineSpacing: 1.35,
            writingDirection: .auto
        )
        let markdown = "# Project Alpha\nReview alpha notes and ALPHA checklist."

        func makeEditor(mode: BlockEditMode, searchQuery: String) -> DualModeTextView {
            DualModeTextView(
                markdown: markdown,
                editMode: mode,
                globalPairing: pairing,
                blockOverride: nil,
                effectiveDirection: .leftToRight,
                tint: .none,
                isDarkMode: false,
                numeralKind: .latin,
                searchQuery: searchQuery,
                isBlockFocused: false,
                isOverflowing: false,
                availableWidth: 280,
                onFocusAcquired: {},
                onMarkdownChanged: { _ in },
                onToggleChecklistLine: { _ in }
            )
        }

        func findMountedTextView(in view: NSView) -> DualModeNSTextView? {
            if let textView = view as? DualModeNSTextView {
                return textView
            }
            for subview in view.subviews {
                if let found = findMountedTextView(in: subview) {
                    return found
                }
            }
            return nil
        }

        func highlightedSubstrings(in textView: DualModeNSTextView) throws -> [String] {
            let storage = try XCTUnwrap(textView.textStorage)
            let nsString = storage.string as NSString
            var matches: [String] = []
            storage.enumerateAttribute(
                .kenarSearchMatch,
                in: NSRange(location: 0, length: storage.length),
                options: []
            ) { value, range, _ in
                if (value as? Bool) == true {
                    XCTAssertNotNil(
                        storage.attribute(.backgroundColor, at: range.location, effectiveRange: nil),
                        "Search match range \(range) must carry a visible background highlight color"
                    )
                    matches.append(nsString.substring(with: range))
                }
            }
            return matches
        }

        for mode in [BlockEditMode.rendered, BlockEditMode.markdownFormat] {
            let hostingView = NSHostingView(rootView: makeEditor(mode: mode, searchQuery: ""))
            hostingView.frame = NSRect(x: 0, y: 0, width: 280, height: 200)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 280, height: 200),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            let mountedTextView = try XCTUnwrap(
                findMountedTextView(in: hostingView),
                "Expected mounted DualModeNSTextView in \(mode) mode"
            )
            XCTAssertTrue(
                try highlightedSubstrings(in: mountedTextView).isEmpty,
                "Initial empty search query must not highlight any text in \(mode) mode"
            )

            // Typing a search query updates the already-mounted editor live without remounting.
            hostingView.rootView = makeEditor(mode: mode, searchQuery: "alpha")
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            XCTAssertTrue(
                findMountedTextView(in: hostingView) === mountedTextView,
                "Updating searchQuery must reuse the already-mounted DualModeNSTextView in \(mode) mode"
            )
            XCTAssertEqual(
                try highlightedSubstrings(in: mountedTextView),
                ["Alpha", "alpha", "ALPHA"],
                "Typing 'alpha' must highlight all 3 case-insensitive matches on the mounted editor in \(mode) mode"
            )

            // Changing the search query replaces the previous highlights live.
            hostingView.rootView = makeEditor(mode: mode, searchQuery: "checklist")
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            XCTAssertTrue(
                findMountedTextView(in: hostingView) === mountedTextView,
                "Changing searchQuery must keep the same mounted DualModeNSTextView in \(mode) mode"
            )
            XCTAssertEqual(
                try highlightedSubstrings(in: mountedTextView),
                ["checklist"],
                "Updating query to 'checklist' must replace previous highlights on the mounted editor in \(mode) mode"
            )

            // Clearing the search query removes all match highlights live.
            hostingView.rootView = makeEditor(mode: mode, searchQuery: "")
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            XCTAssertTrue(
                findMountedTextView(in: hostingView) === mountedTextView,
                "Clearing searchQuery must keep the same mounted DualModeNSTextView in \(mode) mode"
            )
            XCTAssertTrue(
                try highlightedSubstrings(in: mountedTextView).isEmpty,
                "Clearing searchQuery must remove all search match highlights in \(mode) mode"
            )
        }
    }
}
