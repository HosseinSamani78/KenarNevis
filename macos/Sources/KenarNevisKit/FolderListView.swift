import SwiftUI
import UniformTypeIdentifiers
import KenarNevisCoreBindings

/// Flat scrollable Folder List inside the standalone `radius-20` Body Card
/// with the `≈44pt` neutral-track bottom capsule toolbar (`docs/specs/edge-sidebar-shell.md` §4).
public struct FolderListBodyCardView: View {
    @ObservedObject var store: WorkspaceStore
    let searchBarView: AnyView?

    @State private var hoveredFolderId: String?
    @State private var draggedFolderId: String?
    @FocusState private var focusedRenameFolderId: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    public init(store: WorkspaceStore, searchBarView: AnyView? = nil) {
        self.store = store
        self.searchBarView = searchBarView
    }

    public var body: some View {
        let snapshot = store.snapshot
        let strings = snapshot.strings
        let folders = store.visibleFolders
        let bodyShape = RoundedRectangle(
            cornerRadius: KenarChromeMetrics.bodyCardCornerRadius,
            style: .continuous
        )

        VStack(spacing: 8) {
            if let searchBarView {
                searchBarView
            }

            if folders.isEmpty {
                emptyState(snapshot: snapshot, strings: strings)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                            folderRow(
                                folder: folder,
                                index: index,
                                snapshot: snapshot,
                                strings: strings
                            )
                        }
                    }
                    .padding(.horizontal, KenarChromeMetrics.bodyCardInnerInset)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            bottomCapsuleToolbar(snapshot: snapshot, strings: strings)
        }
        .padding(.top, KenarChromeMetrics.bodyCardInnerInset)
        .padding(.bottom, KenarChromeMetrics.bottomToolbarInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kenarChromeSurface(
            in: bodyShape,
            shadowRadius: 12,
            shadowY: 8,
            shadowOpacity: 0.30
        )
        .onChange(of: store.editingFolderId) { _, newEditingId in
            focusedRenameFolderId = newEditingId
        }
        .onChange(of: focusedRenameFolderId) { _, focusedId in
            if focusedId != nil {
                store.setTextInputFocus(true)
            } else if store.editingFolderId != nil {
                _ = store.commitFolderRename()
            }
        }
    }

    @ViewBuilder
    private func emptyState(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        let isNoFolders = snapshot.folders.isEmpty
        let message = isNoFolders
            ? strings.emptyFoldersTitle
            : strings.emptySearchTitle
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
                .font(.kenar(size: 13.5, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isNoFolders {
                Button {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        _ = store.createFolderInInlineRenameMode()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text(strings.newFolderLabel)
                            .font(.kenar(size: 13.5, weight: .medium))
                        Spacer(minLength: 8)
                        KenarKeycapView("⌘N")
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .frame(maxWidth: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.newFolderLabel)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, KenarChromeMetrics.bodyCardInnerInset + 4)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func folderRow(
        folder: FolderSummary,
        index: Int,
        snapshot: WorkspaceSnapshot,
        strings: LocalizedStrings
    ) -> some View {
        let isSelected = store.selectedFolderId == folder.id
        let isHovered = hoveredFolderId == folder.id
        let isCardDropTargeted = store.activeCardDrag?.hoveredTargetFolderId == folder.id
        let isEditing = store.editingFolderId == folder.id
        let countText = formatNumerals(
            text: "\(folder.blockCount)",
            kind: snapshot.settings.numeralKind
        )
        let nameText = isEditing ? store.folderRenameDraft : folder.name
        let naturalDirection: LayoutDirection = detectWritingDirection(text: nameText) == .rightToLeft
            ? .rightToLeft
            : .leftToRight
        let unfilteredIndex = snapshot.folders.firstIndex(where: { $0.id == folder.id }) ?? index
        let rowShape = RoundedRectangle(
            cornerRadius: KenarChromeMetrics.folderRowCornerRadius,
            style: .continuous
        )

        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: KenarChromeMetrics.rowIconSize, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: KenarChromeMetrics.rowIconBoxWidth, alignment: .center)
                .accessibilityHidden(true)

            if isEditing {
                TextField(
                    strings.renameFolderLabel,
                    text: $store.folderRenameDraft
                )
                .textFieldStyle(.plain)
                .font(.kenar(size: 14, weight: .regular))
                .environment(\.layoutDirection, naturalDirection)
                .focused($focusedRenameFolderId, equals: folder.id)
                .onSubmit {
                    _ = store.commitFolderRename()
                }
                .onExitCommand {
                    store.cancelFolderRename()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(folder.name)
                    .font(.kenar(size: 14, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .environment(\.layoutDirection, naturalDirection)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture(count: 2) {
                        openFolderAnimated(folder.id)
                    }
                    .onTapGesture(count: 1) {
                        if isSelected {
                            store.beginRenamingFolder(folder.id)
                        } else {
                            store.selectFolderRow(folder.id)
                        }
                    }
            }

            if folder.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(strings.pinLabel)
            }

            Text(countText)
                .font(.kenarMono(size: 12, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: KenarChromeMetrics.folderRowHeight)
        .frame(maxWidth: .infinity)
        .background {
            if isCardDropTargeted {
                rowShape.fill(Color.accentColor.opacity(0.14))
            } else if isSelected {
                rowShape.fill(Color.accentColor.opacity(contrast == .increased ? 0.28 : 0.18))
            } else if isHovered {
                rowShape.fill(Color.primary.opacity(contrast == .increased ? 0.12 : 0.06))
            }
        }
        .overlay {
            if isCardDropTargeted {
                rowShape.strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: FolderRowFramesPreferenceKey.self,
                    value: [folder.id: geo.frame(in: .named(EdgeSidebarCoordinateSpace.name))]
                )
            }
        }
        .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: isCardDropTargeted)
        .contentShape(rowShape)
        .onHover { hovering in
            if hovering {
                hoveredFolderId = folder.id
            } else if hoveredFolderId == folder.id {
                hoveredFolderId = nil
            }
        }
        .onTapGesture(count: 2) {
            if !isEditing {
                openFolderAnimated(folder.id)
            }
        }
        .onTapGesture(count: 1) {
            if !isEditing {
                store.selectFolderRow(folder.id)
            }
        }
        .onDrag {
            draggedFolderId = folder.id
            return NSItemProvider(object: folder.id as NSString)
        }
        .onDrop(
            of: [.plainText],
            delegate: FolderRowReorderDropDelegate(
                targetFolderId: folder.id,
                targetIndex: unfilteredIndex,
                draggedFolderId: $draggedFolderId,
                onReorder: { sourceId, destIndex in
                    withAnimation(KenarMotion.dragSettle(reduceMotion: reduceMotion)) {
                        store.reorderFolder(sourceId, toVisualIndex: UInt32(destIndex))
                    }
                }
            )
        )
        .contextMenu {
            folderActionMenuItems(for: folder, snapshot: snapshot, strings: strings)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(folder.name), \(countText)")
    }

    @ViewBuilder
    private func bottomCapsuleToolbar(
        snapshot: WorkspaceSnapshot,
        strings: LocalizedStrings
    ) -> some View {
        let isDeleteConfirmPresented = Binding<Bool>(
            get: { store.pendingDeleteFolderId != nil },
            set: { presented in
                if !presented {
                    store.pendingDeleteFolderId = nil
                }
            }
        )

        HStack(spacing: 8) {
            HStack(spacing: 8) {
                KenarCircularGlassButton(
                    systemImage: "trash",
                    accessibilityLabel: strings.deleteFolderLabel,
                    helpText: "\(strings.deleteFolderLabel) (⌘⌫)",
                    diameter: KenarChromeMetrics.toolbarButtonDiameter,
                    symbolSize: KenarChromeMetrics.chromeIconSize
                ) {
                    if let selectedId = store.selectedFolderId {
                        store.requestDeleteFolder(selectedId)
                    }
                }
                .disabled(!store.canDeleteSelectedFolder)
                .popover(isPresented: isDeleteConfirmPresented, arrowEdge: .bottom) {
                    deleteFolderConfirmationPopover(strings: strings)
                }

                KenarCircularNativeMenuButton(
                    systemImage: "ellipsis",
                    accessibilityLabel: strings.moreActionsLabel,
                    helpText: strings.moreActionsLabel,
                    diameter: KenarChromeMetrics.toolbarButtonDiameter,
                    symbolSize: KenarChromeMetrics.chromeIconSize,
                    layoutDirection: store.uiLayoutDirection
                ) {
                    folderNativeMenuItems(
                        for: store.selectedFolder,
                        snapshot: snapshot,
                        strings: strings
                    )
                }
            }

            Spacer(minLength: 8)

            KenarCircularGlassButton(
                systemImage: "gearshape",
                accessibilityLabel: strings.settingsLabel,
                helpText: "\(strings.settingsLabel) (⌘,)",
                diameter: KenarChromeMetrics.toolbarButtonDiameter,
                symbolSize: KenarChromeMetrics.chromeIconSize,
                isActive: store.isSettingsPresented
            ) {
                store.isSettingsPresented.toggle()
            }
            .popover(isPresented: $store.isSettingsPresented, arrowEdge: .bottom) {
                SettingsPopoverView(store: store)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: KenarChromeMetrics.bottomToolbarHeight)
        .background {
            // Plain neutral track (never glass — avoids glass-on-glass).
            Capsule()
                .fill(Color.primary.opacity(contrast == .increased ? 0.12 : 0.055))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Color.primary.opacity(contrast == .increased ? 0.35 : 0.08),
                            lineWidth: contrast == .increased ? 1.25 : 0.75
                        )
                }
        }
        .padding(.horizontal, KenarChromeMetrics.bottomToolbarInset)
    }

    private func folderNativeMenuItems(
        for folder: FolderSummary?,
        snapshot: WorkspaceSnapshot,
        strings: LocalizedStrings
    ) -> [KenarNativeMenuItem] {
        var items: [KenarNativeMenuItem] = [
            .action(
                title: strings.renameFolderLabel,
                systemImage: "pencil",
                isEnabled: folder != nil
            ) {
                if let folder {
                    store.beginRenamingFolder(folder.id)
                }
            },
            .action(
                title: folder?.pinned == true ? strings.unpinLabel : strings.pinLabel,
                systemImage: folder?.pinned == true ? "pin.slash" : "pin",
                isEnabled: folder != nil
            ) {
                if let folder {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.toggleFolderPin(folder.id)
                    }
                }
            },
            .action(
                title: strings.revealInFinderLabel,
                systemImage: "folder",
                isEnabled: folder != nil
            ) {
                if let folder {
                    store.revealFolderInFinder(folder.id)
                }
            },
            .separator,
            .submenu(
                title: strings.sortByLabel,
                systemImage: "arrow.up.arrow.down",
                items: [
                    .action(
                        title: strings.sortManualLabel,
                        isChecked: snapshot.folderSortOrder == .manual
                    ) {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.setFolderSortOrder(.manual)
                        }
                    },
                    .action(
                        title: strings.sortNameLabel,
                        isChecked: snapshot.folderSortOrder == .name
                    ) {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.setFolderSortOrder(.name)
                        }
                    },
                    .action(
                        title: strings.sortModifiedLabel,
                        isChecked: snapshot.folderSortOrder == .modified
                    ) {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.setFolderSortOrder(.modified)
                        }
                    },
                ]
            ),
        ]

        if let folder {
            items.append(.separator)
            items.append(
                .action(
                    title: strings.deleteFolderLabel,
                    systemImage: "trash",
                    isDestructive: true
                ) {
                    store.requestDeleteFolder(folder.id)
                }
            )
        }
        return items
    }

    @ViewBuilder
    private func folderActionMenuItems(
        for folder: FolderSummary?,
        snapshot: WorkspaceSnapshot,
        strings: LocalizedStrings
    ) -> some View {
        Button(strings.renameFolderLabel) {
            if let folder {
                store.beginRenamingFolder(folder.id)
            }
        }
        .disabled(folder == nil)

        Button(folder?.pinned == true ? strings.unpinLabel : strings.pinLabel) {
            if let folder {
                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                    store.toggleFolderPin(folder.id)
                }
            }
        }
        .disabled(folder == nil)

        Button(strings.revealInFinderLabel) {
            if let folder {
                store.revealFolderInFinder(folder.id)
            }
        }
        .disabled(folder == nil)

        Divider()

        Menu(strings.sortByLabel) {
            sortOptionButton(
                title: strings.sortManualLabel,
                order: .manual,
                current: snapshot.folderSortOrder
            )
            sortOptionButton(
                title: strings.sortNameLabel,
                order: .name,
                current: snapshot.folderSortOrder
            )
            sortOptionButton(
                title: strings.sortModifiedLabel,
                order: .modified,
                current: snapshot.folderSortOrder
            )
        }

        if let folder {
            Divider()
            Button(strings.deleteFolderLabel, role: .destructive) {
                store.requestDeleteFolder(folder.id)
            }
        }
    }

    @ViewBuilder
    private func sortOptionButton(
        title: String,
        order: FolderSortOrder,
        current: FolderSortOrder
    ) -> some View {
        Button {
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                store.setFolderSortOrder(order)
            }
        } label: {
            if current == order {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    @ViewBuilder
    private func deleteFolderConfirmationPopover(strings: LocalizedStrings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings.deleteFolderConfirmTitle)
                .font(.kenar(size: 14, weight: .semibold))

            Text(strings.deleteFolderConfirmMessage)
                .font(.kenar(size: 12.5, weight: .regular))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button(strings.cancelLabel) {
                    store.pendingDeleteFolderId = nil
                }
                .keyboardShortcut(.cancelAction)

                Button(strings.moveToTrashLabel, role: .destructive) {
                    if let targetId = store.pendingDeleteFolderId {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.confirmDeleteFolder(targetId)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(.kenar(size: 13, weight: .regular))
        .padding(16)
        .frame(width: 264)
        .background {
            KenarAppKitLayoutDirectionSync(layoutDirection: store.uiLayoutDirection)
        }
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }

    private func openFolderAnimated(_ folderId: String) {
        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
            store.openFolder(folderId)
        }
    }
}

private struct FolderRowReorderDropDelegate: DropDelegate {
    let targetFolderId: String
    let targetIndex: Int
    @Binding var draggedFolderId: String?
    let onReorder: (String, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggedFolderId != nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        draggedFolderId != nil ? DropProposal(operation: .move) : DropProposal(operation: .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let sourceId = draggedFolderId else { return false }
        draggedFolderId = nil
        guard sourceId != targetFolderId else { return true }
        onReorder(sourceId, targetIndex)
        return true
    }
}
