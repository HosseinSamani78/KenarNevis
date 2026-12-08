import AppKit
import Combine
import Foundation
import SwiftUI
import KenarNevisCoreBindings

/// Navigation screen state inside the floating `EdgeSidebar` (`docs/specs/edge-sidebar-shell.md` §3–5).
public enum EdgeSidebarScreen: Equatable, Sendable {
    case folderList
    case folderView(folderId: String)
}

/// Brief transient banner displayed after move/delete actions with an optional Undo action.
public struct WorkspaceToast: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let message: String
    public let canUndo: Bool

    public init(id: UUID = UUID(), message: String, canUndo: Bool) {
        self.id = id
        self.message = message
        self.canUndo = canUndo
    }
}

/// Observable SwiftUI facade around the authoritative Rust `KenarNevisEngine` (`CoreBridge`).
@MainActor
public final class WorkspaceStore: ObservableObject {
    private let engine: KenarNevisEngine
    private var toastDismissTask: Task<Void, Never>?
    private var backChevronDwellTask: Task<Void, Never>?

    @Published public private(set) var snapshot: WorkspaceSnapshot
    @Published public var isSidebarVisible: Bool = false
    @Published public var activeScreen: EdgeSidebarScreen = .folderList
    @Published public var selectedFolderId: String?
    @Published public var editingFolderId: String?
    @Published public var folderRenameDraft: String = ""
    @Published public var pendingDeleteFolderId: String?
    @Published public var focusedBlockId: String?
    @Published public var editorFocusRequestBlockId: String?
    @Published public var movePopoverBlockId: String?
    @Published public var isSettingsPresented: Bool = false
    @Published public var isSearchVisible: Bool = false
    @Published public var isSearchFocusedRequested: Bool = false
    @Published public var isTextInputActive: Bool = false
    @Published public var activeToast: WorkspaceToast?
    @Published public var lastErrorMessage: String?

    /// Ephemeral local state for continuous card drag-reorder and cross-folder drag (ADR-0002, §5.6.1, §5.6.2).
    @Published public private(set) var activeCardDrag: CardDragReorderStateMachine?
    @Published public private(set) var draggedBlockSnapshot: NoteBlock?
    @Published public private(set) var draggedCardWidth: CGFloat = KenarChromeMetrics.defaultSidebarWidth
    @Published public private(set) var isHoveringBackChevronDuringDrag: Bool = false
    public var backChevronFrameInSidebar: CGRect = .zero
    public var folderCardFramesInSidebar: [String: CGRect] = [:]
    public var folderRowFramesInSidebar: [String: CGRect] = [:]
    public var folderScrollViewportInSidebar: CGRect = .zero
    public var sidebarRootSize: CGSize = .zero

    public func isPointInsideSidebar(_ point: CGPoint) -> Bool {
        guard sidebarRootSize.width > 0, sidebarRootSize.height > 0 else {
            return point.x >= 0 && point.y >= 0
        }
        return CGRect(origin: .zero, size: sidebarRootSize).contains(point)
    }

    public var onChromeSettingsChanged: ((AppSettings) -> Void)?
    public var onTextInputFocusChanged: ((Bool) -> Void)?
    public var trashFolderItem: (URL) throws -> URL? = { url in
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }
    public var trashNoteItem: (URL) throws -> URL? = { url in
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }
    public var revealInFinderHandler: (URL) -> Void = { url in
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    public var openFileHandler: (URL) -> Bool = { url in
        NSWorkspace.shared.open(url)
    }

    public init(
        configDir: String? = nil,
        vaultOverride: String? = nil,
        seedIfEmpty: Bool = true
    ) throws {
        let resolvedConfigDir = configDir ?? Self.defaultConfigDirectory()
        let envVault = ProcessInfo.processInfo.environment["KENARNEVIS_VAULT_DIR"]
        let effectiveVault = vaultOverride ?? (envVault?.isEmpty == false ? envVault : nil)

        let opened = try KenarNevisEngine.open(
            configDir: resolvedConfigDir,
            vaultOverride: effectiveVault,
            seedIfEmpty: seedIfEmpty
        )
        self.engine = opened
        let initial = opened.snapshot()
        self.snapshot = initial
        self.focusedBlockId = initial.blocks.first?.id
    }

    public static func defaultConfigDirectory() -> String {
        if let envDir = ProcessInfo.processInfo.environment["KENARNEVIS_CONFIG_DIR"],
           !envDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return envDir
        }
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("KenarNevis", isDirectory: true).path
    }

    public var uiLayoutDirection: LayoutDirection {
        snapshot.settings.uiLocale == .fa ? .rightToLeft : .leftToRight
    }

    public var isOnFolderList: Bool {
        activeScreen == .folderList
    }

    public var currentFolder: FolderSummary? {
        guard case let .folderView(folderId) = activeScreen else { return nil }
        return snapshot.folders.first(where: { $0.id == folderId })
    }

    public var selectedFolder: FolderSummary? {
        guard let selectedFolderId else { return nil }
        return snapshot.folders.first(where: { $0.id == selectedFolderId })
    }

    public var canDeleteSelectedFolder: Bool {
        selectedFolder != nil
    }

    public var visibleFolders: [FolderSummary] {
        let query = snapshot.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOnFolderList, !query.isEmpty else {
            return snapshot.folders
        }
        return snapshot.folders.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    public func selectFolderRow(_ folderId: String?) {
        selectedFolderId = folderId
        if editingFolderId != folderId {
            cancelFolderRename()
        }
    }

    public func moveFolderSelection(delta: Int) {
        let list = visibleFolders
        guard !list.isEmpty else {
            selectedFolderId = nil
            return
        }
        guard let currentId = selectedFolderId,
              let currentIdx = list.firstIndex(where: { $0.id == currentId })
        else {
            selectedFolderId = delta >= 0 ? list.first?.id : list.last?.id
            return
        }
        let nextIdx = max(0, min(list.count - 1, currentIdx + delta))
        selectFolderRow(list[nextIdx].id)
    }

    public func openFolder(_ folderId: String) {
        cancelFolderRename()
        pendingDeleteFolderId = nil
        if isSearchVisible {
            dismissSearch()
        }
        selectFolder(folderId)
        selectedFolderId = folderId
        activeScreen = .folderView(folderId: folderId)
    }

    public func navigateBackToFolderList() {
        if isSearchVisible {
            dismissSearch()
        }
        setTextInputFocus(false)
        activeScreen = .folderList
    }

    @discardableResult
    public func createFolderInInlineRenameMode() -> FolderSummary? {
        let beforeIds = Set(snapshot.folders.map(\.id))
        let defaultName = snapshot.strings.newFolderLabel
        performMutation {
            try engine.createFolder(name: defaultName)
        }
        guard lastErrorMessage == nil,
              let created = snapshot.folders.first(where: { !beforeIds.contains($0.id) })
                ?? snapshot.folders.first(where: { $0.id == snapshot.activeFolderId })
        else {
            return nil
        }
        selectedFolderId = created.id
        editingFolderId = created.id
        folderRenameDraft = created.name
        setTextInputFocus(true)
        return created
    }

    public func beginRenamingFolder(_ folderId: String) {
        guard let folder = snapshot.folders.first(where: { $0.id == folderId }) else { return }
        selectedFolderId = folderId
        editingFolderId = folderId
        folderRenameDraft = folder.name
        setTextInputFocus(true)
    }

    @discardableResult
    public func commitFolderRename() -> Bool {
        guard let targetId = editingFolderId else { return false }
        let trimmed = folderRenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelFolderRename()
            return false
        }
        do {
            snapshot = try engine.renameFolder(folderId: targetId, newName: trimmed)
            lastErrorMessage = nil
            editingFolderId = nil
            folderRenameDraft = ""
            setTextInputFocus(false)
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }

    public func cancelFolderRename() {
        let wasEditing = editingFolderId != nil
        editingFolderId = nil
        folderRenameDraft = ""
        if wasEditing && !isSearchVisible && editorFocusRequestBlockId == nil {
            setTextInputFocus(false)
        }
    }

    public func requestDeleteFolder(_ folderId: String) {
        guard let folder = snapshot.folders.first(where: { $0.id == folderId }) else { return }
        if folder.blockCount > 0 {
            pendingDeleteFolderId = folderId
        } else {
            confirmDeleteFolder(folderId)
        }
    }

    public func confirmDeleteFolder(_ folderId: String) {
        pendingDeleteFolderId = nil
        guard let folder = snapshot.folders.first(where: { $0.id == folderId }) else { return }
        let folderURL = URL(fileURLWithPath: folder.folderPath, isDirectory: true)
        if FileManager.default.fileExists(atPath: folderURL.path) {
            do {
                _ = try trashFolderItem(folderURL)
            } catch {
                lastErrorMessage = error.localizedDescription
                return
            }
        }
        performMutation {
            try engine.deleteFolder(folderId: folderId)
        }
        if selectedFolderId == folderId {
            selectedFolderId = nil
        }
        if editingFolderId == folderId {
            cancelFolderRename()
        }
        if activeScreen == .folderView(folderId: folderId) {
            activeScreen = .folderList
        }
    }

    public func toggleFolderPin(_ folderId: String) {
        performMutation {
            try engine.toggleFolderPin(folderId: folderId)
        }
    }

    public func reorderFolder(_ folderId: String, toVisualIndex index: UInt32) {
        performMutation {
            try engine.reorderFolder(folderId: folderId, targetVisualIndex: index)
        }
    }

    public func setFolderSortOrder(_ sortOrder: FolderSortOrder) {
        performMutation {
            try engine.setFolderSortOrder(sortOrder: sortOrder)
        }
    }

    public func revealFolderInFinder(_ folderId: String) {
        guard let folder = snapshot.folders.first(where: { $0.id == folderId }) else { return }
        let url = URL(fileURLWithPath: folder.folderPath, isDirectory: true)
        revealInFinderHandler(url)
    }

    public func reloadFromDisk() {
        performMutation {
            try engine.reloadFromDisk()
        }
    }

    public func setSearchQuery(_ query: String) {
        snapshot = engine.setSearchQuery(query: query)
    }

    public func presentSearch() {
        isSearchVisible = true
        isSearchFocusedRequested = true
        setTextInputFocus(true)
    }

    public func dismissSearch() {
        isSearchVisible = false
        isSearchFocusedRequested = false
        if !snapshot.searchQuery.isEmpty {
            setSearchQuery("")
        }
        setTextInputFocus(false)
    }

    public func toggleSearch() {
        if isSearchVisible {
            dismissSearch()
        } else {
            presentSearch()
        }
    }

    public func requestEditorFocus(for blockId: String) {
        focusedBlockId = blockId
        editorFocusRequestBlockId = blockId
        setTextInputFocus(true)
    }

    public func consumeEditorFocusRequest(for blockId: String) {
        if editorFocusRequestBlockId == blockId {
            editorFocusRequestBlockId = nil
        }
    }

    public func setTextInputFocus(_ active: Bool) {
        isTextInputActive = active
        onTextInputFocusChanged?(active)
    }

    public func handleTextInputFocusEnded() {
        if isTextInputActive {
            isTextInputActive = false
        }
    }

    public func selectFolder(_ folderId: String) {
        performMutation {
            try engine.setActiveFolder(folderId: folderId)
        }
        if let first = snapshot.blocks.first {
            focusedBlockId = first.id
        }
    }

    public func createFolder(named name: String) {
        performMutation {
            try engine.createFolder(name: name)
        }
    }

    public func renameFolder(_ folderId: String, to newName: String) {
        performMutation {
            try engine.renameFolder(folderId: folderId, newName: newName)
        }
    }

    public func deleteFolder(_ folderId: String) {
        performMutation {
            try engine.deleteFolder(folderId: folderId)
        }
    }

    @discardableResult
    public func createBlock(
        initialMarkdown: String = ""
    ) -> String? {
        let beforeIds = Set(snapshot.blocks.map(\.id))
        performMutation {
            try engine.createBlock(
                folderId: nil,
                initialMarkdown: initialMarkdown
            )
        }
        let createdId = snapshot.blocks.first(where: { !beforeIds.contains($0.id) })?.id
            ?? snapshot.blocks.first?.id
        focusedBlockId = createdId
        return createdId
    }

    @discardableResult
    public func handleDroppedFilesOnStack(
        _ urls: [URL],
        atVisualIndex targetVisualIndex: UInt32? = nil
    ) -> [String] {
        var createdIds: [String] = []
        var nextIndex = targetVisualIndex

        for url in urls where url.isFileURL {
            do {
                let bookmarkData = try FileBookmarkManager.createBookmarkData(for: url)
                let isImage = FileBookmarkManager.isImageFile(at: url)
                let displayName = url.lastPathComponent
                let beforeIds = Set(snapshot.blocks.map(\.id))

                performMutation {
                    try engine.createBlockWithFileShortcut(
                        folderId: nil,
                        displayName: displayName,
                        originalPath: url.path,
                        isImage: isImage,
                        bookmarkData: bookmarkData,
                        targetVisualIndex: nextIndex
                    )
                }
                if lastErrorMessage == nil,
                   let createdId = snapshot.blocks.first(where: { !beforeIds.contains($0.id) })?.id
                {
                    createdIds.append(createdId)
                    focusedBlockId = createdId
                    if let idx = nextIndex {
                        nextIndex = idx + 1
                    }
                }
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        return createdIds
    }

    public func handleDroppedFilesOnBlock(_ urls: [URL], blockId: String) {
        for url in urls where url.isFileURL {
            do {
                let bookmarkData = try FileBookmarkManager.createBookmarkData(for: url)
                let isImage = FileBookmarkManager.isImageFile(at: url)
                let displayName = url.lastPathComponent

                performMutation {
                    try engine.addFileShortcut(
                        blockId: blockId,
                        displayName: displayName,
                        originalPath: url.path,
                        isImage: isImage,
                        bookmarkData: bookmarkData
                    )
                }
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    public func handleDroppedTextOrURL(
        _ rawText: String,
        atVisualIndex targetVisualIndex: UInt32? = nil
    ) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let beforeIds = Set(snapshot.blocks.map(\.id))
        performMutation {
            try engine.createBlockAtIndex(
                folderId: nil,
                initialMarkdown: trimmed,
                targetVisualIndex: targetVisualIndex
            )
        }
        guard lastErrorMessage == nil else { return nil }
        let createdId = snapshot.blocks.first(where: { !beforeIds.contains($0.id) })?.id
        if let createdId {
            focusedBlockId = createdId
        }
        return createdId
    }

    @discardableResult
    public func openFileShortcut(
        _ shortcut: FileShortcut,
        inBlock blockId: String
    ) -> FileBookmarkManager.Resolution {
        let resolution = FileBookmarkManager.openLinkedFile(
            from: shortcut.bookmarkData,
            openHandler: openFileHandler
        )
        refreshFileShortcutIfStale(shortcut, inBlock: blockId, resolution: resolution)
        return resolution
    }

    public func refreshFileShortcutIfStale(
        _ shortcut: FileShortcut,
        inBlock blockId: String,
        resolution: FileBookmarkManager.Resolution
    ) {
        guard case let .resolved(url, isStale, refreshedBookmarkData) = resolution,
              isStale,
              let freshData = refreshedBookmarkData
        else {
            return
        }
        performMutation {
            try engine.updateFileShortcutBookmark(
                blockId: blockId,
                shortcutId: shortcut.id,
                displayName: url.lastPathComponent,
                originalPath: url.path,
                bookmarkData: freshData
            )
        }
    }

    public func removeFileShortcut(_ shortcutId: String, fromBlock blockId: String) {
        performMutation {
            try engine.removeFileShortcut(blockId: blockId, shortcutId: shortcutId)
        }
    }

    public func updateBlockMarkdown(_ blockId: String, markdown: String) {
        performMutation {
            try engine.updateBlockMarkdown(blockId: blockId, markdown: markdown)
        }
    }

    public func toggleChecklistLine(_ blockId: String, lineIndex: UInt32) {
        performMutation {
            try engine.toggleBlockChecklistLine(blockId: blockId, lineIndex: lineIndex)
        }
    }

    public func toggleBlockEditMode(_ blockId: String) {
        performMutation {
            try engine.toggleBlockEditMode(blockId: blockId)
        }
    }

    public func toggleFocusedBlockEditMode() {
        let target = focusedBlockId ?? snapshot.blocks.first?.id
        guard let blockId = target else { return }
        toggleBlockEditMode(blockId)
    }

    public func toggleBlockPin(_ blockId: String) {
        performMutation {
            try engine.toggleBlockPin(blockId: blockId)
        }
    }

    public func setBlockTint(_ blockId: String, tint: AccentTint) {
        performMutation {
            try engine.setBlockTint(blockId: blockId, tint: tint)
        }
    }

    public func setBlockFontOverride(_ blockId: String, overrideValue: BlockFontOverride?) {
        performMutation {
            try engine.setBlockFontOverride(blockId: blockId, fontOverride: overrideValue)
        }
    }

    public var canUndo: Bool {
        snapshot.canUndo
    }

    @discardableResult
    public func duplicateBlock(_ blockId: String) -> String? {
        let beforeIds = Set(snapshot.blocks.map(\.id))
        performMutation {
            try engine.duplicateBlock(blockId: blockId)
        }
        guard lastErrorMessage == nil else { return nil }
        let duplicatedId = snapshot.blocks.first(where: { !beforeIds.contains($0.id) })?.id
        if let duplicatedId {
            focusedBlockId = duplicatedId
        }
        return duplicatedId
    }

    public func reorderBlock(_ blockId: String, toVisualIndex index: UInt32) {
        performMutation {
            try engine.reorderBlock(blockId: blockId, targetVisualIndex: index)
        }
    }

    /// Moves keyboard selection (`focusedBlockId`) across `NoteBlock` cards in Folder View (`↑` / `↓`, spec §8).
    public func moveBlockSelection(delta: Int) {
        let blocks = snapshot.blocks
        guard !blocks.isEmpty else {
            focusedBlockId = nil
            return
        }
        guard let currentId = focusedBlockId,
              let currentIdx = blocks.firstIndex(where: { $0.id == currentId })
        else {
            focusedBlockId = delta >= 0 ? blocks.first?.id : blocks.last?.id
            return
        }
        let nextIdx = max(0, min(blocks.count - 1, currentIdx + delta))
        focusedBlockId = blocks[nextIdx].id
    }

    /// Moves the currently selected `NoteBlock` up or down one position (`⌥⌘↑` / `⌥⌘↓`, spec §5.6.1, §8),
    /// strictly enforcing the pinned boundary (unpinned cards cannot cross above pinned cards).
    public func moveSelectedBlock(delta: Int) {
        let blocks = snapshot.blocks
        guard !blocks.isEmpty else { return }
        let targetId = focusedBlockId ?? blocks.first?.id
        guard let blockId = targetId,
              let currentIdx = blocks.firstIndex(where: { $0.id == blockId })
        else {
            return
        }
        let pinnedCount = blocks.prefix(while: \.pinned).count
        let clamped = CardDragReorderStateMachine.clampedIndex(
            proposedIndex: currentIdx + delta,
            isPinned: blocks[currentIdx].pinned,
            pinnedCount: pinnedCount,
            totalCount: blocks.count
        )
        guard clamped != currentIdx else { return }
        reorderBlock(blockId, toVisualIndex: UInt32(clamped))
        focusedBlockId = blockId
    }

    // MARK: - Ephemeral Card Drag-Reorder & Cross-Folder Drag (ADR-0002, §5.6.1, §5.6.2)

    public var displayedBlocksForFolderView: [NoteBlock] {
        guard let drag = activeCardDrag, !drag.didSpringToFolderList else {
            return snapshot.blocks
        }
        return drag.orderedBlocks(from: snapshot.blocks)
    }

    public func beginCardDrag(
        blockId: String,
        cardHeight: CGFloat,
        cardWidth: CGFloat,
        pointerLocation: CGPoint,
        grabOffset: CGSize
    ) {
        guard case let .folderView(folderId) = activeScreen,
              let block = snapshot.blocks.first(where: { $0.id == blockId })
        else {
            return
        }
        backChevronDwellTask?.cancel()
        backChevronDwellTask = nil
        setTextInputFocus(false)
        focusedBlockId = blockId
        draggedBlockSnapshot = block
        draggedCardWidth = max(KenarChromeMetrics.minSidebarWidth, cardWidth)
        isHoveringBackChevronDuringDrag = false

        let items = snapshot.blocks.map { CardDragSlotItem(id: $0.id, pinned: $0.pinned) }
        activeCardDrag = CardDragReorderStateMachine(
            draggedBlockId: blockId,
            sourceFolderId: folderId,
            items: items,
            draggedCardHeight: cardHeight,
            pointerLocation: pointerLocation,
            grabOffset: grabOffset
        )
    }

    public func updateCardDrag(
        pointerLocation: CGPoint,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        guard var drag = activeCardDrag else { return }
        drag.pointerLocation = pointerLocation

        if !drag.didSpringToFolderList {
            let chevronHitRect = backChevronFrameInSidebar.isEmpty
                ? .zero
                : backChevronFrameInSidebar.insetBy(dx: -8, dy: -8)
            let isOverChevron = !chevronHitRect.isEmpty && chevronHitRect.contains(pointerLocation)
            let action = drag.evaluateBackChevronHover(isOverChevron: isOverChevron, now: now)
            isHoveringBackChevronDuringDrag = drag.isHoveringBackChevron

            switch action {
            case .idle:
                backChevronDwellTask?.cancel()
                backChevronDwellTask = nil
                _ = drag.updateProposedIndex(
                    forPointerY: pointerLocation.y,
                    slotFrames: folderCardFramesInSidebar
                )
                activeCardDrag = drag

            case let .waiting(remaining):
                activeCardDrag = drag
                if backChevronDwellTask == nil {
                    scheduleBackChevronDwellTask(after: remaining)
                }

            case .springToFolderList:
                backChevronDwellTask?.cancel()
                backChevronDwellTask = nil
                isHoveringBackChevronDuringDrag = false
                activeCardDrag = drag
                activeScreen = .folderList
            }
        } else {
            let hoveredFolder = folderRowFramesInSidebar.first(where: { _, frame in
                frame.contains(pointerLocation)
            })?.key
            drag.updateHoveredFolderRow(hoveredFolder)
            activeCardDrag = drag
        }
    }

    public func finishCardDrag(insidePanel: Bool) {
        backChevronDwellTask?.cancel()
        backChevronDwellTask = nil
        guard let drag = activeCardDrag else { return }

        guard insidePanel else {
            cancelCardDrag()
            return
        }

        if drag.didSpringToFolderList {
            if let move = drag.commitCrossFolderMoveTarget() {
                clearCardDragState()
                moveBlock(move.blockId, toFolderId: move.targetFolderId)
            } else {
                cancelCardDrag()
            }
        } else {
            let reorder = drag.commitReorderTarget()
            clearCardDragState()
            if let reorder {
                reorderBlock(reorder.blockId, toVisualIndex: reorder.targetVisualIndex)
            }
        }
    }

    public func cancelCardDrag() {
        backChevronDwellTask?.cancel()
        backChevronDwellTask = nil
        guard let drag = activeCardDrag else { return }
        let shouldRestoreSourceFolder = drag.didSpringToFolderList
        let sourceFolderId = drag.sourceFolderId
        clearCardDragState()
        if shouldRestoreSourceFolder {
            activeScreen = .folderView(folderId: sourceFolderId)
        }
    }

    private func clearCardDragState() {
        activeCardDrag = nil
        draggedBlockSnapshot = nil
        isHoveringBackChevronDuringDrag = false
    }

    private func scheduleBackChevronDwellTask(after remaining: TimeInterval) {
        let delay = max(0.01, remaining)
        backChevronDwellTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let drag = self.activeCardDrag else { return }
            self.backChevronDwellTask = nil
            self.updateCardDrag(
                pointerLocation: drag.pointerLocation,
                now: ProcessInfo.processInfo.systemUptime
            )
        }
    }

    public func moveBlock(_ blockId: String, toFolderId targetFolderId: String) {
        let destinationName = snapshot.folders.first(where: { $0.id == targetFolderId })?.name
        performMutation {
            try engine.moveBlockToFolder(blockId: blockId, targetFolderId: targetFolderId)
        }
        guard lastErrorMessage == nil else { return }
        if focusedBlockId == blockId {
            focusedBlockId = snapshot.blocks.first?.id
        }
        if let destinationName {
            presentToast(
                message: "\(snapshot.strings.movedToPrefix) \(destinationName)",
                canUndo: snapshot.canUndo
            )
        }
    }

    @discardableResult
    public func createFolderAndMoveBlock(
        _ blockId: String,
        newFolderName: String
    ) -> FolderSummary? {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let previousActiveFolderId = snapshot.activeFolderId
        let beforeIds = Set(snapshot.folders.map(\.id))

        performMutation {
            try engine.createFolder(name: trimmed)
        }
        guard lastErrorMessage == nil,
              let created = snapshot.folders.first(where: { !beforeIds.contains($0.id) })
                ?? snapshot.folders.first(where: { $0.id == snapshot.activeFolderId })
        else {
            return nil
        }

        // Restore active folder to the current Folder View before moving so the card animates out.
        if !previousActiveFolderId.isEmpty && previousActiveFolderId != created.id {
            performMutation {
                try engine.setActiveFolder(folderId: previousActiveFolderId)
            }
        }
        moveBlock(blockId, toFolderId: created.id)
        return snapshot.folders.first(where: { $0.id == created.id }) ?? created
    }

    public func deleteBlock(_ blockId: String) {
        let block = snapshot.blocks.first(where: { $0.id == blockId })
        var trashedPath: String?
        if let block {
            let fileURL = URL(fileURLWithPath: block.filePath)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                do {
                    trashedPath = try trashNoteItem(fileURL)?.path
                } catch {
                    lastErrorMessage = error.localizedDescription
                    return
                }
            }
        }
        performMutation {
            try engine.deleteBlockWithTrashPath(blockId: blockId, trashedPath: trashedPath)
        }
        guard lastErrorMessage == nil else { return }
        if focusedBlockId == blockId {
            focusedBlockId = snapshot.blocks.first?.id
        }
        presentToast(
            message: snapshot.strings.movedToTrashToast,
            canUndo: snapshot.canUndo
        )
    }

    public func undoLastWorkspaceAction() {
        guard snapshot.canUndo else { return }
        dismissToast()
        performMutation {
            try engine.undoLastAction()
        }
    }

    public func presentToast(message: String, canUndo: Bool) {
        toastDismissTask?.cancel()
        let toast = WorkspaceToast(message: message, canUndo: canUndo)
        activeToast = toast
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.activeToast?.id == toast.id else { return }
            self?.activeToast = nil
        }
    }

    public func dismissToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        activeToast = nil
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var next = snapshot.settings
        mutate(&next)
        performMutation {
            try engine.updateSettings(settings: next)
        }
        onChromeSettingsChanged?(snapshot.settings)
    }

    public func toggleKeepSidebarOpen() {
        updateSettings { settings in
            settings.keepSidebarOpen.toggle()
        }
    }

    public func setInterfaceLocale(_ locale: UiLocale) {
        updateSettings { settings in
            settings.uiLocale = locale
            switch locale {
            case .fa:
                settings.calendarKind = .jalali
                settings.numeralKind = .persian
            case .en:
                settings.calendarKind = .gregorian
                settings.numeralKind = .latin
            }
        }
    }

    private func performMutation(_ work: () throws -> WorkspaceSnapshot) {
        do {
            snapshot = try work()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}
