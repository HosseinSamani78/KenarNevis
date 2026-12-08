import SwiftUI
import UniformTypeIdentifiers
import KenarNevisCoreBindings

/// Single-column full-width Folder View displaying each `NoteBlock` as its own floating card
/// stacked vertically with a 10pt gap directly below the Header Card (`docs/specs/edge-sidebar-shell.md` §5.1).
public struct FolderView: View {
    @ObservedObject var store: WorkspaceStore
    @State private var draggedBlockId: String?
    @State private var dropTargetBlockId: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot

        if snapshot.blocks.isEmpty {
            EmptyFolderStateView(store: store)
        } else {
            GeometryReader { proxy in
                let cardWidth = max(KenarChromeMetrics.minSidebarWidth, proxy.size.width)

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: KenarChromeMetrics.cardGap) {
                        ForEach(Array(snapshot.blocks.enumerated()), id: \.element.id) { index, block in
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
                                of: [UTType.plainText],
                                delegate: NoteBlockDropDelegate(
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
                    .padding(.bottom, KenarChromeMetrics.cardGap)
                    .animation(
                        KenarMotion.tapTransition(reduceMotion: reduceMotion),
                        value: snapshot.blocks.map { "\($0.id):\($0.orderIndex):\($0.pinned)" }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct NoteBlockDropDelegate: DropDelegate {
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

private struct EmptyFolderStateView: View {
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        let strings = store.snapshot.strings
        let isSearching = !store.snapshot.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty

        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isSearching ? "magnifyingglass" : "note.text")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            Text(isSearching ? strings.emptySearchTitle : strings.emptyFolderTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))

            if !isSearching {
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
    }
}
