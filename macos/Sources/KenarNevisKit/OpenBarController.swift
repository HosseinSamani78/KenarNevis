import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Locked drag axis for the `OpenBar` handle after `KenarChromeMetrics.openBarDirectionLockThreshold` (`6pt`).
public enum OpenBarGestureAxis: Equatable, Sendable {
    case vertical
    case horizontal
}

/// Live drag update produced by `OpenBarGestureStateMachine`.
public enum OpenBarGestureUpdate: Equatable, Sendable {
    case pending
    case verticalDrag(deltaY: CGFloat)
    case horizontalDrag(deltaX: CGFloat)
}

/// Terminal outcome when a pointer gesture on the `OpenBar` ends.
public enum OpenBarGestureCompletion: Equatable, Sendable {
    case click
    case verticalDragEnded(totalDeltaY: CGFloat)
    case horizontalDragEnded(totalDeltaX: CGFloat)
    case cancelled
}

/// Pure, deterministic gesture disambiguator for `OpenBar` (`docs/specs/edge-sidebar-shell.md` §3.2):
/// - Movement `< 4pt` acts as a click to toggle the `EdgeSidebar`.
/// - After `6pt` of movement, locks direction to predominantly vertical (reposition) or horizontal (live width resize).
public struct OpenBarGestureStateMachine: Equatable, Sendable {
    public private(set) var startPoint: NSPoint = .zero
    public private(set) var lockedAxis: OpenBarGestureAxis?
    private var maxDistance: CGFloat = 0
    private var isActive: Bool = false

    public init() {}

    public mutating func begin(at point: NSPoint) {
        startPoint = point
        lockedAxis = nil
        maxDistance = 0
        isActive = true
    }

    public mutating func drag(to point: NSPoint) -> OpenBarGestureUpdate {
        guard isActive else { return .pending }
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let distance = hypot(dx, dy)
        if distance > maxDistance {
            maxDistance = distance
        }

        if lockedAxis == nil && distance >= KenarChromeMetrics.openBarDirectionLockThreshold {
            lockedAxis = abs(dy) >= abs(dx) ? .vertical : .horizontal
        }

        switch lockedAxis {
        case .vertical:
            return .verticalDrag(deltaY: dy)
        case .horizontal:
            return .horizontalDrag(deltaX: dx)
        case nil:
            return .pending
        }
    }

    public mutating func end(at point: NSPoint) -> OpenBarGestureCompletion {
        guard isActive else { return .cancelled }
        defer { isActive = false }

        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let distance = max(maxDistance, hypot(dx, dy))

        switch lockedAxis {
        case .vertical:
            return .verticalDragEnded(totalDeltaY: dy)
        case .horizontal:
            return .horizontalDragEnded(totalDeltaX: dx)
        case nil:
            if distance < KenarChromeMetrics.openBarClickThreshold {
                return .click
            }
            return .cancelled
        }
    }
}

/// Thin floating vertical capsule handle (`≈6 × 56pt`) for `EdgeSidebar` (`OpenBar` in GLOSSARY.md).
/// Remains visible `≈6pt` outside the panel's inner edge when open and `2pt` from the anchor edge when collapsed.
@MainActor
public final class OpenBarController {
    private final class OpenBarPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let panel: OpenBarPanel
    private let interactionView: OpenBarInteractionView
    private var edgeSide: EdgeSide
    private var verticalOffsetFraction: CGFloat
    private var isSidebarOpen: Bool = false
    private var trackedPanelFrame: NSRect?

    public private(set) var capsuleFrame: NSRect = .zero
    public var frame: NSRect { panel.frame }
    public var isVisible: Bool { panel.isVisible }

    public var accessibilityLabel: String {
        didSet {
            interactionView.setAccessibilityLabel(accessibilityLabel)
            interactionView.updateVisualState(
                accessibilityLabel: accessibilityLabel,
                capsuleOriginInWindow: capsuleOriginInWindow
            )
        }
    }

    public var onToggle: (() -> Void)?
    public var onVerticalDragEnded: ((CGFloat) -> Void)?
    public var onHorizontalResizeBegan: (() -> Void)?
    public var onHorizontalResizeChanged: ((CGFloat) -> Void)?
    public var onHorizontalResizeEnded: ((CGFloat) -> Void)?
    public var onFileDragReveal: (() -> Void)?

    private var capsuleOriginInWindow: NSPoint = .zero
    private var verticalDragStartCapsuleMinY: CGFloat = 0
    private var verticalDragPanelFrame: NSRect = .zero

    public init(
        edgeSide: EdgeSide,
        verticalOffsetFraction: CGFloat = 0.5,
        accessibilityLabel: String = "Toggle KenarNevis Sidebar"
    ) {
        self.edgeSide = edgeSide
        self.verticalOffsetFraction = min(max(verticalOffsetFraction, 0), 1)
        self.accessibilityLabel = accessibilityLabel

        let initialRect = NSRect(
            x: 0,
            y: 0,
            width: KenarChromeMetrics.openBarCapsuleWidth + 8,
            height: KenarChromeMetrics.openBarCapsuleHeight + 8
        )
        let p = OpenBarPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.panel = p

        let interaction = OpenBarInteractionView(
            frame: NSRect(origin: .zero, size: initialRect.size),
            accessibilityLabel: accessibilityLabel
        )
        self.interactionView = interaction
        p.contentView = interaction

        wireInteractionCallbacks()
        reposition(on: nil)
    }

    private func wireInteractionCallbacks() {
        interactionView.onClick = { [weak self] in
            self?.onToggle?()
        }
        interactionView.onVerticalDragBegan = { [weak self] in
            guard let self else { return }
            self.verticalDragStartCapsuleMinY = self.capsuleFrame.minY
            self.verticalDragPanelFrame = self.activeReferencePanelFrame(on: self.panel.screen ?? Self.activeScreen())
        }
        interactionView.onVerticalDragChanged = { [weak self] deltaY in
            _ = self?.applyVerticalDrag(deltaY: deltaY)
        }
        interactionView.onVerticalDragEnded = { [weak self] deltaY in
            guard let self else { return }
            let fraction = self.applyVerticalDrag(deltaY: deltaY)
            self.onVerticalDragEnded?(fraction)
        }
        interactionView.onHorizontalDragBegan = { [weak self] in
            self?.onHorizontalResizeBegan?()
        }
        interactionView.onHorizontalDragChanged = { [weak self] deltaX in
            self?.onHorizontalResizeChanged?(deltaX)
        }
        interactionView.onHorizontalDragEnded = { [weak self] deltaX in
            self?.onHorizontalResizeEnded?(deltaX)
        }
        interactionView.onFileDragEntered = { [weak self] in
            guard let self, !self.isSidebarOpen else { return }
            self.onFileDragReveal?()
        }
    }

    private func applyVerticalDrag(deltaY: CGFloat) -> CGFloat {
        let proposedMinY = verticalDragStartCapsuleMinY + deltaY
        let fraction = Self.verticalOffsetFraction(
            forCapsuleMinY: proposedMinY,
            panelFrame: verticalDragPanelFrame
        )
        verticalOffsetFraction = fraction
        reposition(
            on: panel.screen ?? Self.activeScreen(),
            panelFrame: trackedPanelFrame,
            isSidebarOpen: isSidebarOpen
        )
        return fraction
    }

    public func update(
        edgeSide: EdgeSide,
        verticalOffsetFraction: CGFloat,
        panelFrame: NSRect?,
        isSidebarOpen: Bool,
        visible: Bool,
        targetScreen: NSScreen? = nil
    ) {
        self.edgeSide = edgeSide
        self.verticalOffsetFraction = min(max(verticalOffsetFraction, 0), 1)
        self.trackedPanelFrame = panelFrame
        self.isSidebarOpen = isSidebarOpen
        reposition(on: targetScreen, panelFrame: panelFrame, isSidebarOpen: isSidebarOpen)
        if visible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    public func reposition(
        on targetScreen: NSScreen? = nil,
        panelFrame: NSRect? = nil,
        isSidebarOpen: Bool? = nil
    ) {
        guard let screen = targetScreen ?? Self.activeScreen() else { return }
        let openState = isSidebarOpen ?? self.isSidebarOpen
        let effectivePanelFrame = panelFrame ?? self.trackedPanelFrame
        self.trackedPanelFrame = effectivePanelFrame
        self.isSidebarOpen = openState

        let capsule = Self.computeCapsuleFrame(
            visibleFrame: screen.visibleFrame,
            screenFrame: screen.frame,
            side: edgeSide,
            panelFrame: effectivePanelFrame,
            isSidebarOpen: openState,
            verticalOffsetFraction: verticalOffsetFraction
        )
        self.capsuleFrame = capsule

        let windowFrame = Self.computeWindowFrame(
            forCapsuleFrame: capsule,
            screenFrame: screen.frame
        )
        let originInWindow = NSPoint(
            x: capsule.minX - windowFrame.minX,
            y: capsule.minY - windowFrame.minY
        )
        self.capsuleOriginInWindow = originInWindow
        panel.setFrame(windowFrame, display: true)
        interactionView.frame = NSRect(origin: .zero, size: windowFrame.size)
        interactionView.updateVisualState(
            accessibilityLabel: accessibilityLabel,
            capsuleOriginInWindow: originInWindow
        )
    }

    private func activeReferencePanelFrame(on screen: NSScreen?) -> NSRect {
        if let trackedPanelFrame, isSidebarOpen {
            return trackedPanelFrame
        }
        guard let screen else {
            return NSRect(x: 0, y: 0, width: KenarChromeMetrics.defaultSidebarWidth, height: 700)
        }
        return EdgePanelController.computeFrame(
            for: screen,
            side: edgeSide,
            width: KenarChromeMetrics.defaultSidebarWidth,
            open: true
        )
    }

    /// Valid vertical travel range for the `56pt` capsule's `minY` so it always stays alongside the cards.
    public static func verticalTravelRange(for panelFrame: NSRect) -> ClosedRange<CGFloat> {
        let margin = KenarChromeMetrics.outerInset
        let minY = panelFrame.minY + margin
        let maxY = max(
            minY,
            panelFrame.maxY - margin - KenarChromeMetrics.openBarCapsuleHeight
        )
        return minY...maxY
    }

    /// Exact `6 × 56pt` visual capsule frame in screen coordinates.
    public static func computeCapsuleFrame(
        visibleFrame: NSRect,
        screenFrame: NSRect,
        side: EdgeSide,
        panelFrame: NSRect?,
        isSidebarOpen: Bool,
        verticalOffsetFraction: CGFloat
    ) -> NSRect {
        let capsuleWidth = KenarChromeMetrics.openBarCapsuleWidth
        let capsuleHeight = KenarChromeMetrics.openBarCapsuleHeight

        let referencePanel = panelFrame ?? EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: side,
            width: KenarChromeMetrics.defaultSidebarWidth,
            open: true
        )
        let travel = verticalTravelRange(for: referencePanel)
        let clampedFraction = min(max(verticalOffsetFraction, 0), 1)
        let y = travel.lowerBound + (travel.upperBound - travel.lowerBound) * clampedFraction

        let x: CGFloat
        if isSidebarOpen, let panelFrame {
            switch side {
            case .right:
                let collapsedMaxX = screenFrame.maxX - KenarChromeMetrics.openBarCollapsedInset - capsuleWidth
                x = min(collapsedMaxX, panelFrame.minX - KenarChromeMetrics.openBarOpenGap - capsuleWidth)
            case .left:
                let collapsedMinX = screenFrame.minX + KenarChromeMetrics.openBarCollapsedInset
                x = max(collapsedMinX, panelFrame.maxX + KenarChromeMetrics.openBarOpenGap)
            }
        } else {
            switch side {
            case .right:
                x = screenFrame.maxX - KenarChromeMetrics.openBarCollapsedInset - capsuleWidth
            case .left:
                x = screenFrame.minX + KenarChromeMetrics.openBarCollapsedInset
            }
        }

        return NSRect(x: x, y: y, width: capsuleWidth, height: capsuleHeight)
    }

    /// Converts a capsule `minY` back into a normalized `0...1` vertical offset fraction.
    public static func verticalOffsetFraction(
        forCapsuleMinY minY: CGFloat,
        panelFrame: NSRect
    ) -> CGFloat {
        let travel = verticalTravelRange(for: panelFrame)
        let span = travel.upperBound - travel.lowerBound
        guard span > 0.001 else { return 0.5 }
        return min(max((minY - travel.lowerBound) / span, 0), 1)
    }

    /// Enclosing transparent hit-target window frame around the `6 × 56pt` visual capsule, clamped to the screen.
    public static func computeWindowFrame(
        forCapsuleFrame capsule: NSRect,
        screenFrame: NSRect
    ) -> NSRect {
        let horizontalPad: CGFloat = 4
        let verticalPad: CGFloat = 4
        let minX = max(screenFrame.minX, capsule.minX - horizontalPad)
        let maxX = min(screenFrame.maxX, capsule.maxX + horizontalPad)
        let minY = max(screenFrame.minY, capsule.minY - verticalPad)
        let maxY = min(screenFrame.maxY, capsule.maxY + verticalPad)
        return NSRect(
            x: minX,
            y: minY,
            width: max(capsule.width, maxX - minX),
            height: max(capsule.height, maxY - minY)
        )
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

/// AppKit interaction host for `OpenBar` using screen-space coordinates (`NSEvent.mouseLocation`)
/// so dragging the window never jitters from local coordinate shifts. Also accepts Finder `.fileURL`
/// drags to reveal a collapsed `EdgeSidebar`.
@MainActor
private final class OpenBarInteractionView: NSView {
    private var gesture = OpenBarGestureStateMachine()
    private var hasNotifiedDragStart = false
    private let visualModel = OpenBarVisualModel()
    private let hostingView: NSHostingView<OpenBarHandleView>
    private var trackingArea: NSTrackingArea?

    var onClick: (() -> Void)?
    var onVerticalDragBegan: (() -> Void)?
    var onVerticalDragChanged: ((CGFloat) -> Void)?
    var onVerticalDragEnded: ((CGFloat) -> Void)?
    var onHorizontalDragBegan: (() -> Void)?
    var onHorizontalDragChanged: ((CGFloat) -> Void)?
    var onHorizontalDragEnded: ((CGFloat) -> Void)?
    var onFileDragEntered: (() -> Void)?

    init(frame: NSRect, accessibilityLabel: String) {
        self.visualModel.accessibilityLabel = accessibilityLabel
        self.hostingView = NSHostingView(rootView: OpenBarHandleView(model: visualModel))
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityLabel)

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateVisualState(accessibilityLabel: String, capsuleOriginInWindow: NSPoint) {
        visualModel.accessibilityLabel = accessibilityLabel
        visualModel.capsuleOrigin = capsuleOriginInWindow
        visualModel.windowSize = bounds.size
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        visualModel.isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        visualModel.isHovering = false
    }

    override func mouseDown(with event: NSEvent) {
        gesture.begin(at: NSEvent.mouseLocation)
        hasNotifiedDragStart = false
        visualModel.isDragging = true
    }

    override func mouseDragged(with event: NSEvent) {
        let update = gesture.drag(to: NSEvent.mouseLocation)
        switch update {
        case .pending:
            break
        case .verticalDrag(let deltaY):
            if !hasNotifiedDragStart {
                hasNotifiedDragStart = true
                onVerticalDragBegan?()
            }
            NSCursor.closedHand.set()
            onVerticalDragChanged?(deltaY)
        case .horizontalDrag(let deltaX):
            if !hasNotifiedDragStart {
                hasNotifiedDragStart = true
                onHorizontalDragBegan?()
            }
            NSCursor.resizeLeftRight.set()
            onHorizontalDragChanged?(deltaX)
        }
    }

    override func mouseUp(with event: NSEvent) {
        visualModel.isDragging = false
        NSCursor.arrow.set()
        let completion = gesture.end(at: NSEvent.mouseLocation)
        switch completion {
        case .click:
            onClick?()
        case .verticalDragEnded(let totalDeltaY):
            onVerticalDragEnded?(totalDeltaY)
        case .horizontalDragEnded(let totalDeltaX):
            onHorizontalDragEnded?(totalDeltaX)
        case .cancelled:
            break
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            onFileDragEntered?()
            return .copy
        }
        return []
    }
}

@MainActor
private final class OpenBarVisualModel: ObservableObject {
    @Published var isHovering: Bool = false
    @Published var isDragging: Bool = false
    @Published var accessibilityLabel: String = "Toggle KenarNevis Sidebar"
    @Published var capsuleOrigin: NSPoint = .zero
    @Published var windowSize: NSSize = NSSize(
        width: KenarChromeMetrics.openBarCapsuleWidth,
        height: KenarChromeMetrics.openBarCapsuleHeight
    )
}

private struct OpenBarHandleView: View {
    @ObservedObject var model: OpenBarVisualModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let capsuleW = KenarChromeMetrics.openBarCapsuleWidth
        let capsuleH = KenarChromeMetrics.openBarCapsuleHeight
        let isActive = model.isHovering || model.isDragging

        // Convert AppKit bottom-left origin to SwiftUI top-left offset.
        let topOffset = max(0, model.windowSize.height - model.capsuleOrigin.y - capsuleH)
        let leadingOffset = max(0, model.capsuleOrigin.x)

        let fillOpacity: Double = if reduceTransparency {
            isActive ? 0.34 : 0.22
        } else {
            isActive ? 0.16 : 0.06
        }

        let strokeOpacity: Double = if contrast == .increased {
            isActive ? 0.90 : 0.72
        } else {
            isActive ? 0.62 : 0.40
        }

        let strokeWidth: CGFloat = contrast == .increased ? 1.25 : 0.75

        ZStack(alignment: .topLeading) {
            Color.clear
            Capsule()
                .fill(Color.primary.opacity(fillOpacity))
                .overlay {
                    Capsule()
                        .strokeBorder(Color.primary.opacity(strokeOpacity), lineWidth: strokeWidth)
                }
                .frame(width: capsuleW, height: capsuleH)
                .offset(x: leadingOffset, y: topOffset)
                .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: isActive)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }
}
