import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class FolderListNavigationTests: XCTestCase {
    private func makeIsolatedStore(
        locale: UiLocale = .en,
        seedIfEmpty: Bool = false
    ) throws -> (root: URL, store: WorkspaceStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KenarNevisFolderListTests-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let store = try WorkspaceStore(
            configDir: config.path,
            vaultOverride: vault.path,
            seedIfEmpty: seedIfEmpty
        )
        store.setInterfaceLocale(locale)
        return (root, store)
    }

    func testRootScreenStartsOnFolderListWithNoSelectionAndTransitionsToFolderViewAndBack() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(
            store.activeScreen,
            .folderList,
            "EdgeSidebar must launch on the Folder List root screen"
        )
        XCTAssertNil(
            store.selectedFolderId,
            "No folder should be selected initially so Trash stays disabled until a row is selected"
        )
        XCTAssertFalse(
            store.canDeleteSelectedFolder,
            "Trash action must be disabled until a folder row is selected"
        )

        let firstFolder = try XCTUnwrap(store.snapshot.folders.first)
        store.selectFolderRow(firstFolder.id)
        XCTAssertEqual(store.selectedFolderId, firstFolder.id)
        XCTAssertTrue(store.canDeleteSelectedFolder)

        // Push into Folder View.
        store.openFolder(firstFolder.id)
        XCTAssertEqual(store.activeScreen, .folderView(folderId: firstFolder.id))
        XCTAssertEqual(store.currentFolder?.id, firstFolder.id)
        XCTAssertEqual(store.snapshot.activeFolderId, firstFolder.id)

        // Pop back to Folder List.
        store.navigateBackToFolderList()
        XCTAssertEqual(store.activeScreen, .folderList)
        XCTAssertNil(store.currentFolder)
    }

    func testCreateFolderEntersInlineRenameModeAndRejectsSlashesAndTraversal() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let created = try XCTUnwrap(
            store.createFolderInInlineRenameMode(),
            "Clicking + on Folder List must create a new folder immediately"
        )
        XCTAssertEqual(created.name, "New Folder")
        XCTAssertEqual(store.selectedFolderId, created.id)
        XCTAssertEqual(store.editingFolderId, created.id)
        XCTAssertEqual(store.folderRenameDraft, "New Folder")
        XCTAssertTrue(store.isTextInputActive, "Inline rename must activate panel key-window focus")

        // Attempting to rename with '/' or '..' must be strictly rejected by Rust core.
        store.folderRenameDraft = "nested/folder"
        XCTAssertFalse(
            store.commitFolderRename(),
            "Folder rename containing '/' must be rejected"
        )
        XCTAssertNotNil(store.lastErrorMessage)

        store.folderRenameDraft = "../escape"
        XCTAssertFalse(
            store.commitFolderRename(),
            "Folder rename containing '..' must be rejected"
        )

        // Valid rename commits and exits inline rename mode.
        store.folderRenameDraft = "Design Notes"
        XCTAssertTrue(store.commitFolderRename(), "Valid folder rename must succeed")
        XCTAssertNil(store.editingFolderId)
        XCTAssertFalse(store.isTextInputActive)
        XCTAssertNil(store.lastErrorMessage)
        XCTAssertTrue(
            store.snapshot.folders.contains(where: { $0.id == created.id && $0.name == "Design Notes" }),
            "Renamed folder must appear in snapshot"
        )

        // Cancel rename leaves folder unchanged.
        store.beginRenamingFolder(created.id)
        store.folderRenameDraft = "Temporary Draft"
        store.cancelFolderRename()
        XCTAssertNil(store.editingFolderId)
        XCTAssertTrue(
            store.snapshot.folders.contains(where: { $0.id == created.id && $0.name == "Design Notes" })
        )
    }

    func testDeletingNonEmptyFolderRequiresConfirmationAndMovesDirectoryToMacOSTrash() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try XCTUnwrap(store.snapshot.folders.first)
        store.openFolder(folder.id)
        _ = store.createBlock(initialMarkdown: "# Note inside folder")
        store.navigateBackToFolderList()

        let nonEmptyFolder = try XCTUnwrap(store.snapshot.folders.first(where: { $0.id == folder.id }))
        XCTAssertEqual(nonEmptyFolder.blockCount, 1)

        var trashedURLs: [URL] = []
        let fakeTrashDir = root.appendingPathComponent("FakeTrash", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeTrashDir, withIntermediateDirectories: true)
        store.trashFolderItem = { url in
            let dest = fakeTrashDir.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            trashedURLs.append(dest)
            return dest
        }

        // Requesting delete on a non-empty folder must open confirmation popover instead of deleting immediately.
        store.requestDeleteFolder(folder.id)
        XCTAssertEqual(
            store.pendingDeleteFolderId,
            folder.id,
            "Deleting a non-empty folder must prompt with confirmation popover"
        )
        XCTAssertEqual(store.snapshot.folders.count, 1, "Folder must not be deleted before confirmation")

        // Confirming delete moves the directory to Trash and allows zero-folder empty state.
        store.confirmDeleteFolder(folder.id)
        XCTAssertNil(store.pendingDeleteFolderId)
        XCTAssertTrue(store.snapshot.folders.isEmpty, "Deleting the last folder must leave zero folders")
        XCTAssertEqual(store.snapshot.strings.emptyFoldersTitle, "No folders yet")
        XCTAssertEqual(trashedURLs.count, 1, "Folder directory must be moved to macOS Trash")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: trashedURLs[0].path),
            "Trashed folder must exist in Trash rather than being hard-deleted"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: nonEmptyFolder.folderPath),
            "Original folder path must be removed from Vault after moving to Trash"
        )
    }

    func testFolderPinSortReorderAndRevealInFinderRoundtrip() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = try XCTUnwrap(store.snapshot.folders.first)
        store.renameFolder(first.id, to: "Zeta")
        store.createFolder(named: "Alpha")
        let alphaId = store.snapshot.activeFolderId
        store.createFolder(named: "Middle")
        let middleId = store.snapshot.activeFolderId

        // Pin Middle -> moves to top.
        store.toggleFolderPin(middleId)
        XCTAssertEqual(store.snapshot.folders.first?.id, middleId)
        XCTAssertEqual(store.snapshot.folders.first?.pinned, true)

        // Sort by Name -> pinned Middle stays first, then Alpha, then Zeta.
        store.setFolderSortOrder(.name)
        XCTAssertEqual(store.snapshot.folderSortOrder, .name)
        XCTAssertEqual(store.snapshot.folders.map(\.name), ["Middle", "Alpha", "Zeta"])

        // Drag Zeta above Alpha -> switches to Manual and persists order.
        store.reorderFolder(first.id, toVisualIndex: 1)
        XCTAssertEqual(store.snapshot.folderSortOrder, .manual)
        XCTAssertEqual(store.snapshot.folders.map(\.name), ["Middle", "Zeta", "Alpha"])

        // Reveal in Finder passes the folder's disk URL.
        var revealedURL: URL?
        store.revealInFinderHandler = { url in
            revealedURL = url
        }
        store.revealFolderInFinder(alphaId)
        XCTAssertEqual(
            revealedURL?.path,
            store.snapshot.folders.first(where: { $0.id == alphaId })?.folderPath
        )
    }

    func testFolderListChromeMetricsAndPersianCountFormatting() throws {
        let (root, store) = try makeIsolatedStore(locale: .fa)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(KenarChromeMetrics.folderRowHeight, 32)
        XCTAssertEqual(KenarChromeMetrics.folderRowCornerRadius, 8)
        XCTAssertEqual(KenarChromeMetrics.bottomToolbarHeight, 44)
        XCTAssertEqual(KenarChromeMetrics.toolbarButtonDiameter, 30)
        XCTAssertEqual(KenarChromeMetrics.bodyCardCornerRadius, 20)
        XCTAssertEqual(KenarChromeMetrics.cardGap, 10)
        XCTAssertGreaterThanOrEqual(KenarChromeMetrics.toolbarButtonDiameter, 28)

        let formattedFa = formatNumerals(text: "12", kind: store.snapshot.settings.numeralKind)
        XCTAssertEqual(formattedFa, "۱۲", "Persian locale must format folder counts with Persian digits")
    }

    func testKeyboardNavigationReturnEscapeCommandBracketAndCommandN() throws {
        let (root, store) = try makeIsolatedStore(locale: .en)
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)

        let firstFolder = try XCTUnwrap(store.snapshot.folders.first)

        // Down arrow selects first folder.
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.downArrow,
                charactersIgnoringModifiers: nil,
                modifiers: []
            ),
            "Down arrow must select the first folder on Folder List"
        )
        XCTAssertEqual(store.selectedFolderId, firstFolder.id, "First folder must be selected after Down arrow")

        // Return pushes into Folder View.
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.returnKey,
                charactersIgnoringModifiers: "\r",
                modifiers: []
            ),
            "Return must push into Folder View for the selected folder"
        )
        XCTAssertEqual(
            store.activeScreen,
            .folderView(folderId: firstFolder.id),
            "Return must transition activeScreen to Folder View"
        )

        // ⌘[ pops back to Folder List.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 33, charactersIgnoringModifiers: "[", modifiers: .command),
            "⌘[ must navigate back from Folder View to Folder List"
        )
        XCTAssertEqual(store.activeScreen, .folderList, "⌘[ must return activeScreen to Folder List")

        // Push again, then Esc pops back to Folder List without hiding sidebar.
        store.openFolder(firstFolder.id)
        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.escapeKey,
                charactersIgnoringModifiers: nil,
                modifiers: []
            ),
            "Esc in Folder View must navigate back to Folder List"
        )
        XCTAssertEqual(store.activeScreen, .folderList, "Esc in Folder View must return to Folder List")
        XCTAssertTrue(store.isSidebarVisible, "Esc from Folder View must not hide the sidebar")

        // ⌘N on Folder List creates a new folder in inline rename mode; Esc cancels rename.
        XCTAssertTrue(
            controller.handleKeyDown(keyCode: 45, charactersIgnoringModifiers: "n", modifiers: .command),
            "⌘N on Folder List must create a new folder in inline rename mode"
        )
        XCTAssertNotNil(store.editingFolderId, "⌘N on Folder List must enter inline rename mode")

        XCTAssertTrue(
            controller.handleKeyDown(
                keyCode: EdgePanelController.KeyCode.escapeKey,
                charactersIgnoringModifiers: nil,
                modifiers: []
            ),
            "Esc during inline rename must cancel rename"
        )
        XCTAssertNil(store.editingFolderId, "Esc must exit inline rename mode")
    }
}
