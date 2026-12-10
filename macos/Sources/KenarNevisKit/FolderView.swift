import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KenarNevisCoreBindings

/// Single-column full-width Folder View displaying each `NoteBlock` as its own floating card
/// stacked vertically with a 10pt gap directly below the Header Card (`docs/specs/edge-sidebar-shell.md` §5.1, §5.5, §5.6).
public struct FolderView: View {
    @ObservedObject var store: WorkspaceStore
    public let topChromeInset: CGFloat
    @State private var dropTargetBlockId: String?
    @State private var dropGapIndex: Int?
    @State private var backingScrollView: NSScrollView?
    @State private var autoScrollTimer: Timer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, topChromeInset: CGFloat = 0) {
        self.store = store
        self.topChromeInset = topChromeInset
    }

    public var body: some View {
        let snapshot = store.snapshot
        let blocks = store.displayedBlocksForFolderView
        let pinnedCount = blocks.prefix(while: \.pinned).count

        if blocks.isEmpty {
            EmptyFolderStateView(
                store: store,
                topChromeInset: topChromeInset,
                onExternalDrop: { payload in
                    handleExternalDropOnStack(payload, atGapIndex: nil)
                }
            )
        } else {
            GeometryReader { proxy in
                let cardWidth = max(KenarChromeMetrics.minSidebarWidth, proxy.size.width)
                let rawViewport = proxy.frame(in: .named(EdgeSidebarCoordinateSpace.name))
                let viewportFrame = CGRect(
                    x: rawViewport.minX,
                    y: rawViewport.minY + topChromeInset,
                    width: rawViewport.width,
                    height: max(0, rawViewport.height - topChromeInset)
                )

                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            if topChromeInset > 0 {
                                Color.clear
                                    .frame(height: topChromeInset)
                            }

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
                                    isDropTarget: dropTargetBlockId == block.id
                                )
                                .id(block.id)
                                .onDrop(
                                    of: ExternalDropExtractor.acceptedTypes,
                                    delegate: FolderCardDropDelegate(
                                        targetBlockId: block.id,
                                        targetIndex: UInt32(index),
                                        pinnedCount: pinnedCount,
                                        dropTargetBlockId: $dropTargetBlockId,
                                        dropGapIndex: $dropGapIndex,
                                        reduceMotion: reduceMotion,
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
                        .background {
                            FolderScrollViewAccessor { scrollView in
                                if backingScrollView !== scrollView {
                                    backingScrollView = scrollView
                                }
                            }
                        }
                        .animation(
                            KenarMotion.dropGap(reduceMotion: reduceMotion),
                            value: dropGapIndex
                        )
                        .animation(
                            KenarMotion.dropGap(reduceMotion: reduceMotion),
                            value: blocks.map { "\($0.id):\($0.orderIndex):\($0.pinned)" }
                        )
                    }
                    .mask {
                        scrollEdgeFadeMask(
                            viewportHeight: proxy.size.height,
                            topChromeInset: topChromeInset
                        )
                    }
                    .onChange(of: store.focusedBlockId) { _, newFocusedId in
                        guard store.activeCardDrag == nil, let targetId = newFocusedId else { return }
                        withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                            scrollProxy.scrollTo(targetId, anchor: .center)
                        }
                    }
                }
                .onAppear {
                    store.folderScrollViewportInSidebar = viewportFrame
                }
                .onChange(of: viewportFrame) { _, newFrame in
                    store.folderScrollViewportInSidebar = newFrame
                }
                .onPreferenceChange(FolderCardFramesPreferenceKey.self) { frames in
                    store.folderCardFramesInSidebar = frames
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: store.activeCardDrag != nil) { _, isDragging in
                if isDragging {
                    startAutoScrollTimer()
                } else {
                    stopAutoScrollTimer()
                }
            }
            .onDisappear {
                stopAutoScrollTimer()
            }
        }
    }

    @ViewBuilder
    private func scrollEdgeFadeMask(
        viewportHeight: CGFloat,
        topChromeInset: CGFloat
    ) -> some View {
        let safeHeight = max(1.0, viewportHeight)
        let topClearEnd = topChromeInset > 0
            ? min(0.25, max(0.0, (topChromeInset - 38.0) / safeHeight))
            : 0.0
        let topOpaqueStart = topChromeInset > 0
            ? min(0.35, max(topClearEnd + 0.01, (topChromeInset - 2.0) / safeHeight))
            : 0.0
        let bottomFadeHeight: CGFloat = 36.0
        let bottomOpaqueEnd = max(topOpaqueStart, 1.0 - min(0.25, bottomFadeHeight / safeHeight))

        LinearGradient(
            stops: [
                .init(color: topChromeInset > 0 ? .clear : .black, location: 0.0),
                .init(color: topChromeInset > 0 ? .clear : .black, location: topClearEnd),
                .init(color: .black, location: topOpaqueStart),
                .init(color: .black, location: bottomOpaqueEnd),
                .init(color: .clear, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func startAutoScrollTimer() {
        guard autoScrollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            Task { @MainActor in
                performAutoScrollTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func stopAutoScrollTimer() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    @MainActor
    private func performAutoScrollTick() {
        guard let drag = store.activeCardDrag,
              !drag.didSpringToFolderList,
              !drag.isHoveringBackChevron,
              let scrollView = backingScrollView,
              let documentView = scrollView.documentView
        else {
            return
        }
        let viewport = store.folderScrollViewportInSidebar
        let delta = CardDragReorderStateMachine.autoScrollDelta(
            pointerY: drag.pointerLocation.y,
            viewportMinY: viewport.minY,
            viewportMaxY: viewport.maxY
        )
        guard abs(delta) > 0.1 else { return }

        let clipView = scrollView.contentView
        let visibleHeight = clipView.bounds.height
        let maxOffset = max(0, documentView.bounds.height - visibleHeight)
        let currentY = clipView.bounds.origin.y
        let nextY: CGFloat
        if documentView.isFlipped {
            nextY = max(0, min(maxOffset, currentY + delta))
        } else {
            nextY = max(0, min(maxOffset, currentY - delta))
        }
        guard abs(nextY - currentY) > 0.1 else { return }
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: nextY))
        scrollView.reflectScrolledClipView(clipView)
        store.updateCardDrag(pointerLocation: drag.pointerLocation)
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
                dropTargetBlockId: $dropTargetBlockId,
                dropGapIndex: $dropGapIndex,
                reduceMotion: reduceMotion,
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
            ? 0
            : (isTrailingArea ? 56 : KenarChromeMetrics.cardGap)
        let activeHeight: CGFloat = isTrailingArea ? 56 : 36

        ZStack(alignment: isTrailingArea ? .top : .center) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(
                    minHeight: isTargeted ? activeHeight : restingHeight,
                    maxHeight: isTrailingArea ? .infinity : (isTargeted ? activeHeight : restingHeight)
                )

            if isTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                    .overlay {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 13, weight: .medium))
                            Text(dropLabel)
                                .font(.kenar(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .frame(height: 28)
                    .padding(.vertical, 4)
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
    @Binding var dropTargetBlockId: String?
    @Binding var dropGapIndex: Int?
    let reduceMotion: Bool
    let onExternalDrop: (ExternalDropPayload, Int) -> Void

    private var effectiveExternalGapIndex: Int {
        max(gapIndex, pinnedCount)
    }

    func validateDrop(info: DropInfo) -> Bool {
        ExternalDropExtractor.canAccept(info.itemProviders(for: ExternalDropExtractor.acceptedTypes))
    }

    func dropEntered(info: DropInfo) {
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropTargetBlockId = nil
            dropGapIndex = effectiveExternalGapIndex
        }
    }

    func dropExited(info: DropInfo) {
        if dropGapIndex == effectiveExternalGapIndex {
            withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
                dropGapIndex = nil
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropGapIndex = nil
            dropTargetBlockId = nil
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
    @Binding var dropTargetBlockId: String?
    @Binding var dropGapIndex: Int?
    let reduceMotion: Bool
    let onExternalDropOnCard: (ExternalDropPayload) -> Void

    private var fallbackGapIndexForTextDrop: Int {
        max(Int(targetIndex) + 1, pinnedCount)
    }

    func validateDrop(info: DropInfo) -> Bool {
        ExternalDropExtractor.canAccept(info.itemProviders(for: ExternalDropExtractor.acceptedTypes))
    }

    func dropEntered(info: DropInfo) {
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
        DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(KenarMotion.dropGap(reduceMotion: reduceMotion)) {
            dropTargetBlockId = nil
            dropGapIndex = nil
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
    let topChromeInset: CGFloat
    let onExternalDrop: (ExternalDropPayload) -> Void

    @State private var isDropTargeted = false
    @State private var isButtonHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strings = store.snapshot.strings
        let isSearching = !store.snapshot.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let buttonShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            if topChromeInset > 0 {
                Color.clear
                    .frame(height: topChromeInset)
            }
            VStack(alignment: .leading, spacing: 12) {
                if isDropTargeted {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        Text(strings.dropHereLabel)
                            .font(.kenar(size: 14, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                } else if isSearching {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(strings.emptySearchTitle)
                            .font(.kenar(size: 13.5, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(strings.emptyFolderTitle)
                            .font(.kenar(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text(strings.emptyFolderHint)
                            .font(.kenar(size: 12.5, weight: .regular))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        if let createdId = store.createBlock() {
                            store.requestEditorFocus(for: createdId)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .semibold))
                            Text(strings.newBlockLabel)
                                .font(.kenar(size: 13.5, weight: .medium))
                            Spacer(minLength: 8)
                            KenarKeycapView("⌘N")
                        }
                        .foregroundStyle(colorScheme == .dark ? Color.primary : Color.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .frame(maxWidth: .infinity)
                        .background {
                            buttonShape.fill(
                                Color.primary.opacity(
                                    isButtonHovering
                                        ? (colorScheme == .dark ? 0.14 : 0.09)
                                        : (colorScheme == .dark ? 0.08 : 0.05)
                                )
                            )
                        }
                        .overlay {
                            buttonShape.strokeBorder(
                                Color.primary.opacity(
                                    contrast == .increased
                                        ? 0.40
                                        : (isButtonHovering ? 0.18 : 0.11)
                                ),
                                lineWidth: contrast == .increased ? 1.25 : 0.75
                            )
                        }
                        .contentShape(buttonShape)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: reduceMotion ? 0.01 : 0.14)) {
                            isButtonHovering = hovering
                        }
                    }
                    .accessibilityLabel(strings.newBlockLabel)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kenarContentCardSurface(
                cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
                tint: .none,
                isSelected: false,
                isEditing: false,
                isDropTarget: isDropTargeted
            )

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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

/// Resolves the enclosing `NSScrollView` inside `FolderView` so edge auto-scrolling during
/// card drag-reorder smoothly adjusts the scroll position within the 40pt top/bottom bands.
private struct FolderScrollViewAccessor: NSViewRepresentable {
    let onResolve: (NSScrollView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let scrollView = view.enclosingScrollView {
                onResolve(scrollView)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let scrollView = nsView.enclosingScrollView {
                onResolve(scrollView)
            }
        }
    }
}
