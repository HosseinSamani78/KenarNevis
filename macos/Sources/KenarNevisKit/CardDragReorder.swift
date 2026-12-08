import CoreGraphics
import Foundation
import SwiftUI
import KenarNevisCoreBindings

/// Shared coordinate space name for the floating `EdgeSidebar` root view so card frames,
/// the Header Card back chevron, and Folder List rows align cleanly during drag-reorder
/// and cross-folder transitions.
public enum EdgeSidebarCoordinateSpace {
    public static let name = "kenar.edgeSidebarRoot"
}

public struct BackChevronFramePreferenceKey: PreferenceKey {
    public static let defaultValue: CGRect = .zero
    public static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty {
            value = next
        }
    }
}

public struct FolderCardFramesPreferenceKey: PreferenceKey {
    public static let defaultValue: [String: CGRect] = [:]
    public static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

public struct FolderRowFramesPreferenceKey: PreferenceKey {
    public static let defaultValue: [String: CGRect] = [:]
    public static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Layout, timing, and physics constants for card drag-reorder and cross-folder drag
/// (`docs/specs/edge-sidebar-shell.md` §5.6.1, §5.6.2, D9, D10).
public enum CardDragMetrics {
    public static let liftScale: CGFloat = 1.03
    public static let liftedShadowY: CGFloat = 8.0
    public static let liftedShadowBlur: CGFloat = 20.0
    public static let liftedShadowRadius: CGFloat = liftedShadowBlur / 2.0
    public static let liftedShadowOpacity: Double = 0.18
    public static let holdToDragDuration: TimeInterval = 0.30
    public static let backChevronDwellDuration: TimeInterval = 0.50
    public static let autoScrollEdgeBand: CGFloat = 40.0
    public static let autoScrollMaxStepPerTick: CGFloat = 14.0
    public static let dragMovementThreshold: CGFloat = 4.0
}

/// Hit-test zone where a pointer-down gesture begins on a `NoteBlock` card.
public enum CardDragStartZone: Equatable, Sendable {
    case titleArea
    case emptyPadding
    case bodyText
}

/// Pure policy determining whether a pointer-down on a card starts a drag immediately
/// or after a `300ms` press-and-hold, respecting edit mode (`§5.6.1`).
public enum CardDragGesturePolicy {
    /// Immediate drag on pointer movement (> 4pt):
    /// - Not editing: title area or empty padding (body text selects text instead).
    /// - Editing: title area only.
    public static func canStartImmediateDrag(
        zone: CardDragStartZone,
        isEditing: Bool
    ) -> Bool {
        if isEditing {
            return zone == .titleArea
        }
        switch zone {
        case .titleArea, .emptyPadding:
            return true
        case .bodyText:
            return false
        }
    }

    /// `300ms` press-and-hold drag initiation:
    /// - Not editing: anywhere on the card (including body text).
    /// - Editing: title area only (body text and padding never hijack editing).
    public static func canStartHoldDrag(
        zone: CardDragStartZone,
        isEditing: Bool
    ) -> Bool {
        if isEditing {
            return zone == .titleArea
        }
        return true
    }
}

/// Lightweight slot metadata used by `CardDragReorderStateMachine` so ephemeral ordering
/// and pinned-boundary clamping are testable without UI dependencies.
public struct CardDragSlotItem: Equatable, Sendable {
    public let id: String
    public let pinned: Bool

    public init(id: String, pinned: Bool) {
        self.id = id
        self.pinned = pinned
    }
}

public enum BackChevronHoverAction: Equatable, Sendable {
    case idle
    case waiting(remaining: TimeInterval)
    case springToFolderList
}

public struct CardReorderCommit: Equatable, Sendable {
    public let blockId: String
    public let targetVisualIndex: UInt32

    public init(blockId: String, targetVisualIndex: UInt32) {
        self.blockId = blockId
        self.targetVisualIndex = targetVisualIndex
    }
}

public struct CrossFolderMoveCommit: Equatable, Sendable {
    public let blockId: String
    public let targetFolderId: String

    public init(blockId: String, targetFolderId: String) {
        self.blockId = blockId
        self.targetFolderId = targetFolderId
    }
}

/// Ephemeral Swift state machine for live spring-apart card drag-reordering and
/// `500ms` back-chevron cross-folder dragging (`ADR-0002`, spec §5.6.1, §5.6.2).
/// Mutations are committed once to `CoreBridge` on drop; `Esc` or outside drop cancels cleanly.
public struct CardDragReorderStateMachine: Equatable, Sendable {
    public let draggedBlockId: String
    public let sourceFolderId: String
    public let isDraggedPinned: Bool
    public let pinnedCount: Int
    public let originalOrder: [String]
    public private(set) var ephemeralOrder: [String]
    public let draggedCardHeight: CGFloat
    public var pointerLocation: CGPoint
    public let grabOffset: CGSize
    public private(set) var isHoveringBackChevron: Bool = false
    public private(set) var backChevronHoverStart: TimeInterval?
    public private(set) var didSpringToFolderList: Bool = false
    public private(set) var hoveredTargetFolderId: String?

    public init(
        draggedBlockId: String,
        sourceFolderId: String,
        items: [CardDragSlotItem],
        draggedCardHeight: CGFloat,
        pointerLocation: CGPoint,
        grabOffset: CGSize
    ) {
        self.draggedBlockId = draggedBlockId
        self.sourceFolderId = sourceFolderId
        self.pinnedCount = items.prefix(while: \.pinned).count
        self.isDraggedPinned = items.first(where: { $0.id == draggedBlockId })?.pinned ?? false
        self.originalOrder = items.map(\.id)
        self.ephemeralOrder = items.map(\.id)
        self.draggedCardHeight = max(NoteCardLayoutMetrics.minHeight, draggedCardHeight)
        self.pointerLocation = pointerLocation
        self.grabOffset = grabOffset
    }

    /// Shared pinned-boundary clamp used by both drag-reorder and `⌥⌘↑`/`⌥⌘↓` keyboard reordering:
    /// - Pinned cards reorder only within `0..<pinnedCount`.
    /// - Unpinned cards reorder only within `pinnedCount..<totalCount`.
    public static func clampedIndex(
        proposedIndex: Int,
        isPinned: Bool,
        pinnedCount: Int,
        totalCount: Int
    ) -> Int {
        guard totalCount > 0 else { return 0 }
        if isPinned {
            let maxPinnedIndex = max(0, pinnedCount - 1)
            return max(0, min(proposedIndex, maxPinnedIndex))
        } else {
            let minUnpinnedIndex = min(pinnedCount, max(0, totalCount - 1))
            return max(minUnpinnedIndex, min(proposedIndex, totalCount - 1))
        }
    }

    public func clampedTargetIndex(_ proposedIndex: Int) -> Int {
        Self.clampedIndex(
            proposedIndex: proposedIndex,
            isPinned: isDraggedPinned,
            pinnedCount: pinnedCount,
            totalCount: ephemeralOrder.count
        )
    }

    /// Moves `draggedBlockId` inside `ephemeralOrder` to the clamped `proposedIndex`.
    /// Returns `true` when the ephemeral order changed.
    @discardableResult
    public mutating func updateProposedIndex(_ proposedIndex: Int) -> Bool {
        guard let currentIndex = ephemeralOrder.firstIndex(of: draggedBlockId) else {
            return false
        }
        let targetIndex = clampedTargetIndex(proposedIndex)
        guard targetIndex != currentIndex else { return false }
        let moved = ephemeralOrder.remove(at: currentIndex)
        ephemeralOrder.insert(moved, at: targetIndex)
        return true
    }

    /// Resolves a proposed slot index from the live pointer Y position and the measured
    /// frames of cards in the Folder View coordinate space, then updates `ephemeralOrder`.
    @discardableResult
    public mutating func updateProposedIndex(
        forPointerY pointerY: CGFloat,
        slotFrames: [String: CGRect]
    ) -> Bool {
        guard let currentIndex = ephemeralOrder.firstIndex(of: draggedBlockId) else {
            return false
        }

        var proposed = currentIndex
        for (index, id) in ephemeralOrder.enumerated() {
            guard id != draggedBlockId, let frame = slotFrames[id] else { continue }
            if index < currentIndex && pointerY < frame.midY {
                proposed = min(proposed, index)
            } else if index > currentIndex && pointerY > frame.midY {
                proposed = max(proposed, index)
            }
        }
        return updateProposedIndex(proposed)
    }

    /// Computes vertical scroll delta (negative = scroll up, positive = scroll down) when
    /// `pointerY` is within `edgeBand` (`40pt`) inside the top or bottom viewport edge,
    /// scaling speed linearly with proximity. Returns `0` when the pointer is outside the
    /// stack viewport (e.g. hovering over the Header Card's back chevron).
    public static func autoScrollDelta(
        pointerY: CGFloat,
        viewportMinY: CGFloat,
        viewportMaxY: CGFloat,
        edgeBand: CGFloat = CardDragMetrics.autoScrollEdgeBand,
        maxStep: CGFloat = CardDragMetrics.autoScrollMaxStepPerTick
    ) -> CGFloat {
        guard edgeBand > 0,
              viewportMaxY > viewportMinY,
              pointerY >= viewportMinY,
              pointerY <= viewportMaxY
        else {
            return 0
        }
        let distanceFromTop = pointerY - viewportMinY
        if distanceFromTop < edgeBand {
            let proximity = 1.0 - (distanceFromTop / edgeBand)
            return -(maxStep * proximity)
        }
        let distanceFromBottom = viewportMaxY - pointerY
        if distanceFromBottom < edgeBand {
            let proximity = 1.0 - (distanceFromBottom / edgeBand)
            return maxStep * proximity
        }
        return 0
    }

    /// Evaluates `500ms` back-chevron dwell for cross-folder dragging (`§5.6.2`, D9).
    @discardableResult
    public mutating func evaluateBackChevronHover(
        isOverChevron: Bool,
        now: TimeInterval
    ) -> BackChevronHoverAction {
        guard !didSpringToFolderList else {
            isHoveringBackChevron = false
            return .idle
        }
        guard isOverChevron else {
            isHoveringBackChevron = false
            backChevronHoverStart = nil
            return .idle
        }

        isHoveringBackChevron = true
        if let start = backChevronHoverStart {
            let elapsed = now - start
            if elapsed >= CardDragMetrics.backChevronDwellDuration {
                didSpringToFolderList = true
                isHoveringBackChevron = false
                backChevronHoverStart = nil
                return .springToFolderList
            }
            return .waiting(remaining: max(0, CardDragMetrics.backChevronDwellDuration - elapsed))
        } else {
            backChevronHoverStart = now
            return .waiting(remaining: CardDragMetrics.backChevronDwellDuration)
        }
    }

    /// Updates which Folder row is highlighted during a cross-folder drag in Folder List.
    /// The note's source Folder is never highlighted as a move destination.
    public mutating func updateHoveredFolderRow(_ folderId: String?) {
        guard didSpringToFolderList else {
            hoveredTargetFolderId = nil
            return
        }
        if let folderId, folderId != sourceFolderId {
            hoveredTargetFolderId = folderId
        } else {
            hoveredTargetFolderId = nil
        }
    }

    /// Returns the `CoreBridge` reorder commit if the card moved to a new slot in Folder View.
    public func commitReorderTarget() -> CardReorderCommit? {
        guard !didSpringToFolderList,
              let originalIndex = originalOrder.firstIndex(of: draggedBlockId),
              let finalIndex = ephemeralOrder.firstIndex(of: draggedBlockId),
              finalIndex != originalIndex
        else {
            return nil
        }
        return CardReorderCommit(
            blockId: draggedBlockId,
            targetVisualIndex: UInt32(finalIndex)
        )
    }

    /// Returns the `CoreBridge` cross-folder move commit if dropped on a destination Folder row.
    public func commitCrossFolderMoveTarget() -> CrossFolderMoveCommit? {
        guard didSpringToFolderList,
              let targetFolderId = hoveredTargetFolderId,
              targetFolderId != sourceFolderId
        else {
            return nil
        }
        return CrossFolderMoveCommit(
            blockId: draggedBlockId,
            targetFolderId: targetFolderId
        )
    }

    /// Orders `blocks` according to the current `ephemeralOrder`, preserving any blocks
    /// not in `ephemeralOrder` at the end.
    public func orderedBlocks(from blocks: [NoteBlock]) -> [NoteBlock] {
        let byId = Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0) })
        var result: [NoteBlock] = []
        result.reserveCapacity(blocks.count)
        var seen = Set<String>()
        for id in ephemeralOrder {
            if let block = byId[id] {
                result.append(block)
                seen.insert(id)
            }
        }
        for block in blocks where !seen.contains(block.id) {
            result.append(block)
        }
        return result
    }
}
