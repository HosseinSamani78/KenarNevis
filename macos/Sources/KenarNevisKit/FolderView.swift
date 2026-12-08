import SwiftUI
import UniformTypeIdentifiers
import KenarNevisCoreBindings

/// Single-column full-width Folder View displaying each `NoteBlock` as its own floating card
/// stacked vertically with a 10pt gap directly below the Header Card (`docs/specs/edge-sidebar-shell.md` §5.1, §5.5).
public struct FolderView: View {
    @ObservedObject var store: WorkspaceStore
    @State private var draggedBlockId: String?
    @State private var dropTargetBlockId: String?
    @State private var dropGapIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot
        let blocks = snapshot.blocks
        let pinnedCount = blocks.prefix(while: \.pinned).count

        if blocks.isEmpty {
            EmptyFolderStateView(
                store: store,
                onExternalDrop: { payload in
                    handleExternalDropOnStack(payload, atGapIndex: nil)
                }
            )
        } else {
            GeometryReader { proxy in
                let cardWidth = max(KenarChromeMetrics.minSidebarWidth, proxy.size.width)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        dropGapRow(
                            gapIndex: 0,
                            isLeadingEdge: true,
                            isTrailingArea: false,
                            pinnedCount: pinnedCount,
                            blocks: blocks,
                            dropLabel: snapshot.strings.dropHereLabel
                        )

                        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                            NoteBlockCardView(
                                store: store,
                                block: block,
                                cardWidth: cardWidth,
                                isDropTarget: dropTargetBlockId == block.id,
                                onBeginDrag: {
                                    draggedBlockId = block.id
                                    return NSItemProvider(object: block.id as NSString)
                                }
                            )
                            .onDrop(
                                of: ExternalDropExtractor.acceptedTypes,
                                delegate: FolderCardDropDelegate(
                                    targetBlockId: block.id,
                                    targetIndex: UInt32(index),
                                    pinnedCount: pinnedCount,
                                    draggedBlockId: $draggedBlockId,
                                    dropTargetBlockId: $dropTargetBlockId,
                                    dropGapIndex: $dropGapIndex,
                                    reduceMotion: reduceMotion,
                                    onCommitReorder: { sourceId, destIndex in
                                        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                                            store.reorderBlock(sourceId, toVisualIndex: destIndex)
                                        }
                                    },
                                    onExternalDropOnCard: { payload in
                                        handleExternalDropOnCard(
                                            payload,
                                            blockId: block.id,
                                            cardIndex: index,
                                            pinnedCount: pinnedCount
                                        )
                                    }
                                )
                            )

                            let nextGapIndex = index + 1
                            let isLastGap = nextGapIndex == blocks.count
                            dropGapRow(
                                gapIndex: nextGapIndex,
                                isLeadingEdge: false,
                                isTrailingArea: isLastGap,
                                pinnedCount: pinnedCount,
                                blocks: blocks,
                                dropLabel: snapshot.strings.dropHereLabel
                            )
                        }
                    }
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .animation(
                        KenarMotion.dropGap(reduceMotion: reduceMotion),
                        value: dropGapIndex
                    )
                    .animation(
                        KenarMotion.dropGap(reduceMotion: reduceMotion),
                        value: blocks.map { "\($0.id):\($0.orderIndex):\($0.pinned)" }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func dropGapRow(
        gapIndex: Int,
        isLeadingEdge: Bool,
        isTrailingArea: Bool,
        pinnedCount: Int,
        blocks: [NoteBlock],
        dropLabel: String
    ) -> some View {
        FolderDropGapView(
            isLeadingEdge: isLeadingEdge,
            isTrailingArea: isTrailingArea,
            isTargeted: dropGapIndex == gapIndex,
            dropLabel: dropLabel,
            reduceMotion: reduceMotion
        )
        .onDrop(
            of: ExternalDropExtractor.acceptedTypes,
            delegate: FolderGapDropDelegate(
                gapIndex: gapIndex,
                pinnedCount: pinnedCount,
                blockIds: blocks.map(\.id),
                draggedBlockId: $draggedBlockId,
                dropTargetBlockId: $dropTargetBlockId,
                dropGapIndex: $dropGapIndex,
                reduceMotion: reduceMotion,
                onCommitReorder: { sourceId, destIndex in
                    withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                        store.reorderBlock(sourceId, toVisualIndex: destIndex)
                    }
                },
                onExternalDrop: { payload, effectiveGapIndex in
                    handleExternalDropOnStack(payload, atGapIndex: UInt32(effectiveGapIndex))
                }
            )
        )
    }

    private func handleExternalDropOnStack(_ payload: ExternalDropPayload, atGapIndex: UInt32?) {
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            switch payload {
            case let .files(urls):
                _ = store.handleDroppedFilesOnStack(urls, atVisualIndex: atGapIndex)
            case let .textOrURL(text):
                _ = store.handleDroppedTextOrURL(text, atVisualIndex: atGapIndex)
            }
        }
    }

    private func handleExternalDropOnCard(
        _ payload: ExternalDropPayload,
        blockId: String,
        cardIndex: Int,
        pinnedCount: Int
    ) {
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            switch payload {
            case let .files(urls):
                store.handleDroppedFilesOnBlock(urls, blockId: blockId)
            case let .textOrURL(text):
                let clampedIndex = UInt32(max(cardIndex + 1, pinnedCount))
                _ = store.handleDroppedTextOrURL(text, atVisualIndex: clampedIndex)
            }
        }
    }
}

/// Interactive insertion gap between `NoteBlock` cards that springs apart (`response 0.3, damping 0.85`;
/// `150ms` crossfade under Reduce Motion) with an accent-outlined slot when targeted by a drop.
private struct FolderDropGapView: View {
    let isLeadingEdge: Bool
    let isTrailingArea: Bool
    let isTargeted: Bool
    let dropLabel: String
    let reduceMotion: Bool

    var body: some View {
        let restingHeight: CGFloat = isLeadingEdge
            ? 4
            : (isTrailingArea ? 48 : KenarChromeMetrics.cardGap)
        let activeHeight: CGFloat = isTrailingArea ? 56 : 38

        ZStack(alignment: isTrailingArea ? .top : .center) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(
                    minHeight: isTargeted ? activeHeight : restingHeight,
                    maxHeight: isTrailingArea ? .infinity : (isTargeted ? activeHeight : restingHeight)
                )

            if isTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                    .overlay {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(dropLabel)
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .frame(height: 28)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 2)
                    .transition(.opacity)
            }
        }
        .contentShape(.rect)
        .animation(KenarMotion.dropGap(reduceMotion: reduceMotion), value: isTargeted)
    }
}

private struct FolderGapDropDelegate: DropDelegate {
    let gapIndex: Int
    let pinnedCount: Int
    let blockIds: [String]
    @Binding var draggedBlockId: String?
    @Binding var dropTargetBlockId: String?
    @Binding var dropGapIndex: Int?
    let reduceMotion: Bool
    let onCommitReorder: (String, UInt32) -> Void
    let onExternalDrop: (ExternalDropPayload, Int) -> Void

    private var effectiveExternalGapIndex: Int {
        max(gapIndex, pinnedCount)
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggedBlockId != nil
            || ExternalDropExtractor.canAccept(info.itemProviders(for: ExternalDropExtractor.acceptedTypes))
    }

    func dropEntered(info: DropInfo) {
        let targetGap = draggedBlockId != nil ? gapIndex : effectiveExternalGapIndex
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropTargetBlockId = nil
            dropGapIndex = targetGap
        }
    }

    func dropExited(info: DropInfo) {
        let targetGap = draggedBlockId != nil ? gapIndex : effectiveExternalGapIndex
        if dropGapIndex == targetGap {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropGapIndex = nil
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: draggedBlockId != nil ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let activeDraggedId = draggedBlockId
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropGapIndex = nil
            dropTargetBlockId = nil
            draggedBlockId = nil
        }

        if let sourceId = activeDraggedId {
            let adjustedIndex: Int
            if let fromIndex = blockIds.firstIndex(of: sourceId), fromIndex < gapIndex {
                adjustedIndex = max(0, gapIndex - 1)
            } else {
                adjustedIndex = gapIndex
            }
            onCommitReorder(sourceId, UInt32(adjustedIndex))
            return true
        }

        let providers = info.itemProviders(for: ExternalDropExtractor.acceptedTypes)
        guard ExternalDropExtractor.canAccept(providers) else {
            return false
        }
        let targetGap = effectiveExternalGapIndex
        ExternalDropExtractor.extract(from: providers) { payload in
            if let payload {
                onExternalDrop(payload, targetGap)
            }
        }
        return true
    }
}

private struct FolderCardDropDelegate: DropDelegate {
    let targetBlockId: String
    let targetIndex: UInt32
    let pinnedCount: Int
    @Binding var draggedBlockId: String?
    @Binding var dropTargetBlockId: String?
    @Binding var dropGapIndex: Int?
    let reduceMotion: Bool
    let onCommitReorder: (String, UInt32) -> Void
    let onExternalDropOnCard: (ExternalDropPayload) -> Void

    private var fallbackGapIndexForTextDrop: Int {
        max(Int(targetIndex) + 1, pinnedCount)
    }

    func validateDrop(info: DropInfo) -> Bool {
        if let draggedBlockId {
            return draggedBlockId != targetBlockId
        }
        return ExternalDropExtractor.canAccept(info.itemProviders(for: ExternalDropExtractor.acceptedTypes))
    }

    func dropEntered(info: DropInfo) {
        if let draggedBlockId {
            guard draggedBlockId != targetBlockId else { return }
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropGapIndex = nil
                dropTargetBlockId = targetBlockId
            }
            return
        }

        // Finder files append to the hovered card; external text/URLs create a new card in the gap below.
        if info.hasItemsConforming(to: [.fileURL]) {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropGapIndex = nil
                dropTargetBlockId = targetBlockId
            }
        } else {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropTargetBlockId = nil
                dropGapIndex = fallbackGapIndexForTextDrop
            }
        }
    }

    func dropExited(info: DropInfo) {
        if dropTargetBlockId == targetBlockId {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropTargetBlockId = nil
            }
        }
        if dropGapIndex == fallbackGapIndexForTextDrop {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropGapIndex = nil
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: draggedBlockId != nil ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let activeDraggedId = draggedBlockId
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropTargetBlockId = nil
            dropGapIndex = nil
            draggedBlockId = nil
        }

        if let sourceId = activeDraggedId {
            guard sourceId != targetBlockId else { return false }
            onCommitReorder(sourceId, targetIndex)
            return true
        }

        let providers = info.itemProviders(for: ExternalDropExtractor.acceptedTypes)
        guard ExternalDropExtractor.canAccept(providers) else {
            return false
        }
        ExternalDropExtractor.extract(from: providers) { payload in
            if let payload {
                onExternalDropOnCard(payload)
            }
        }
        return true
    }
}

private struct EmptyFolderStateView: View {
    @ObservedObject var store: WorkspaceStore
    let onExternalDrop: (ExternalDropPayload) -> Void

    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let strings = store.snapshot.strings
        let isSearching = !store.snapshot.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let shape = RoundedRectangle(cornerRadius: KenarChromeMetrics.noteCardCornerRadius, style: .continuous)

        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isDropTargeted ? "tray.and.arrow.down" : (isSearching ? "magnifyingglass" : "note.text"))
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)

            Text(isDropTargeted ? strings.dropHereLabel : (isSearching ? strings.emptySearchTitle : strings.emptyFolderTitle))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.85))

            if !isSearching && !isDropTargeted {
                Text(strings.emptyFolderHint)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)

                Button {
                    if let createdId = store.createBlock() {
                        store.requestEditorFocus(for: createdId)
                    }
                } label: {
                    Label(strings.newBlockLabel, systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background {
            if isDropTargeted {
                shape.fill(Color.accentColor.opacity(0.08))
            }
        }
        .overlay {
            if isDropTargeted {
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .contentShape(.rect)
        .animation(KenarMotion.dropGap(reduceMotion: reduceMotion), value: isDropTargeted)
        .onDrop(
            of: ExternalDropExtractor.acceptedTypes,
            isTargeted: $isDropTargeted
        ) { providers in
            guard ExternalDropExtractor.canAccept(providers) else {
                return false
            }
            ExternalDropExtractor.extract(from: providers) { payload in
                if let payload {
                    onExternalDrop(payload)
                }
            }
            return true
        }
    }
}
