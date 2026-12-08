import SwiftUI
import UniformTypeIdentifiers
import KenarNevisCoreBindings

private struct BentoSlotLayoutKey: LayoutValueKey {
    static let defaultValue = GridSlot(row: 0, col: 0, rowSpan: 1, colSpan: 2)
}

extension View {
    func bentoGridSlot(_ slot: GridSlot) -> some View {
        layoutValue(key: BentoSlotLayoutKey.self, value: slot)
    }
}

/// Custom 2-column BentoGrid layout placing `1x1`, `2x1`, and `2x2` NoteBlocks at exact
/// Rust-validated `GridSlot` coordinates, mirroring column 0 to the right edge under RTL layout.
public struct TwoColumnBentoLayout: Layout {
    public var rowCount: Int
    public var isRTL: Bool
    public var columnGap: CGFloat = 10
    public var rowGap: CGFloat = 10
    public var unitRowHeight: CGFloat = 158

    public init(
        rowCount: Int,
        isRTL: Bool,
        columnGap: CGFloat = 10,
        rowGap: CGFloat = 10,
        unitRowHeight: CGFloat = 158
    ) {
        self.rowCount = rowCount
        self.isRTL = isRTL
        self.columnGap = columnGap
        self.rowGap = rowGap
        self.unitRowHeight = unitRowHeight
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = max(240, proposal.width ?? 360)
        guard rowCount > 0, !subviews.isEmpty else {
            return CGSize(width: width, height: 0)
        }
        let totalHeight =
            (CGFloat(rowCount) * unitRowHeight) + (CGFloat(max(0, rowCount - 1)) * rowGap)
        return CGSize(width: width, height: totalHeight)
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        let colWidth = max(100, (bounds.width - columnGap) / 2.0)

        for subview in subviews {
            let slot = subview[BentoSlotLayoutKey.self]
            let colSpan = max(1, min(2, Int(slot.colSpan)))
            let rowSpan = max(1, Int(slot.rowSpan))
            let logicalCol = max(0, min(1, Int(slot.col)))
            let visualCol = isRTL ? max(0, 2 - logicalCol - colSpan) : logicalCol

            let itemWidth =
                (CGFloat(colSpan) * colWidth) + (CGFloat(colSpan - 1) * columnGap)
            let itemHeight =
                (CGFloat(rowSpan) * unitRowHeight) + (CGFloat(rowSpan - 1) * rowGap)

            let x = bounds.minX + (CGFloat(visualCol) * (colWidth + columnGap))
            let y = bounds.minY + (CGFloat(slot.row) * (unitRowHeight + rowGap))

            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemWidth, height: itemHeight)
            )
        }
    }
}

public struct BentoGridView: View {
    @ObservedObject var store: WorkspaceStore
    @State private var draggedBlockId: String?
    @State private var dropTargetBlockId: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot
        let isRTL = snapshot.settings.uiLocale == .fa

        if snapshot.blocks.isEmpty {
            EmptyBentoStateView(store: store)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                TwoColumnBentoLayout(
                    rowCount: Int(snapshot.gridRowCount),
                    isRTL: isRTL
                ) {
                    ForEach(Array(snapshot.blocks.enumerated()), id: \.element.id) { index, block in
                        NoteBlockCardView(
                            store: store,
                            block: block,
                            visualIndex: index,
                            isDropTarget: dropTargetBlockId == block.id,
                            onBeginDrag: {
                                draggedBlockId = block.id
                                return NSItemProvider(object: block.id as NSString)
                            }
                        )
                        .bentoGridSlot(block.slot)
                        .onDrop(
                            of: [UTType.plainText],
                            delegate: BentoBlockDropDelegate(
                                targetBlockId: block.id,
                                targetIndex: UInt32(index),
                                draggedBlockId: $draggedBlockId,
                                dropTargetBlockId: $dropTargetBlockId,
                                onCommitReorder: { sourceId, destIndex in
                                    withAnimation(KenarMotion.dragSettle(reduceMotion: reduceMotion)) {
                                        store.reorderBlock(sourceId, toVisualIndex: destIndex)
                                    }
                                }
                            )
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .animation(
                    KenarMotion.tapTransition(reduceMotion: reduceMotion),
                    value: snapshot.blocks.map { "\($0.id):\($0.slot.row):\($0.slot.col):\($0.size)" }
                )
            }
        }
    }
}

private struct BentoBlockDropDelegate: DropDelegate {
    let targetBlockId: String
    let targetIndex: UInt32
    @Binding var draggedBlockId: String?
    @Binding var dropTargetBlockId: String?
    let onCommitReorder: (String, UInt32) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedBlockId, draggedBlockId != targetBlockId else { return }
        dropTargetBlockId = targetBlockId
    }

    func dropExited(info: DropInfo) {
        if dropTargetBlockId == targetBlockId {
            dropTargetBlockId = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            dropTargetBlockId = nil
            draggedBlockId = nil
        }
        guard let sourceId = draggedBlockId, sourceId != targetBlockId else {
            return false
        }
        onCommitReorder(sourceId, targetIndex)
        return true
    }
}

private struct EmptyBentoStateView: View {
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        let strings = store.snapshot.strings
        let isSearching = !store.snapshot.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty

        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isSearching ? "magnifyingglass" : "square.grid.2x2")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            Text(isSearching ? strings.emptySearchTitle : strings.emptyFolderTitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))

            if !isSearching {
                Text(strings.emptyFolderHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Button {
                    store.createBlock()
                } label: {
                    Label(strings.newBlockLabel, systemImage: "plus")
                        .font(.system(size: 12.5, weight: .medium))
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
    }
}
