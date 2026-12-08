import Combine
import Foundation
import SwiftUI
import KenarNevisCoreBindings

/// Observable SwiftUI facade around the authoritative Rust `KenarNevisEngine` (`CoreBridge`).
@MainActor
public final class WorkspaceStore: ObservableObject {
    private let engine: KenarNevisEngine

    @Published public private(set) var snapshot: WorkspaceSnapshot
    @Published public var isSidebarVisible: Bool = false
    @Published public var focusedBlockId: String?
    @Published public var editorFocusRequestBlockId: String?
    @Published public var isSettingsPresented: Bool = false
    @Published public var isSearchVisible: Bool = false
    @Published public var isSearchFocusedRequested: Bool = false
    @Published public var isTextInputActive: Bool = false
    @Published public var lastErrorMessage: String?

    public var onChromeSettingsChanged: ((AppSettings) -> Void)?
    public var onTextInputFocusChanged: ((Bool) -> Void)?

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
        initialMarkdown: String = "",
        size: BlockSize = .wideCompact
    ) -> String? {
        let beforeIds = Set(snapshot.blocks.map(\.id))
        performMutation {
            try engine.createBlock(
                folderId: nil,
                initialMarkdown: initialMarkdown,
                size: size
            )
        }
        let createdId = snapshot.blocks.first(where: { !beforeIds.contains($0.id) })?.id
            ?? snapshot.blocks.first?.id
        focusedBlockId = createdId
        return createdId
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

    public func cycleBlockSize(_ blockId: String) {
        performMutation {
            try engine.cycleBlockSize(blockId: blockId)
        }
    }

    public func setBlockSize(_ blockId: String, size: BlockSize) {
        performMutation {
            try engine.setBlockSize(blockId: blockId, size: size)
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

    public func reorderBlock(_ blockId: String, toVisualIndex index: UInt32) {
        performMutation {
            try engine.reorderBlock(blockId: blockId, targetVisualIndex: index)
        }
    }

    public func moveBlock(_ blockId: String, toFolderId targetFolderId: String) {
        performMutation {
            try engine.moveBlockToFolder(blockId: blockId, targetFolderId: targetFolderId)
        }
    }

    public func deleteBlock(_ blockId: String) {
        performMutation {
            try engine.deleteBlock(blockId: blockId)
        }
        if focusedBlockId == blockId {
            focusedBlockId = snapshot.blocks.first?.id
        }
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
