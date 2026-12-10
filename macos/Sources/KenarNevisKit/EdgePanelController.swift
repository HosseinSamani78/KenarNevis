import AppKit
import QuartzCore
import SwiftUI
import KenarNevisCoreBindings

/// Borderless, non-activating floating `NSPanel` for `EdgeSidebar`.
/// Remains non-key when displayed so it never steals focus from the frontmost app,
/// becoming key only while a text input (note editing, search, or rename) is actively focused.
@MainActor
public final class EdgeSidebarPanel: NSPanel {
    public var isTextInputFocusAllowed: Bool = false
    public var isKeyboardNavigationFocusAllowed: Bool = false
    public var onResignKey: (() -> Void)?
    public var onRelinquishKeyRequested: (() -> Void)?
    public var onExitTextInputToNavigation: (() -> Void)?

    public override var canBecomeKey: Bool {
        isTextInputFocusAllowed || isKeyboardNavigationFocusAllowed
    }
    public override var canBecomeMain: Bool { false }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let hitView = contentView?.hitTest(event.locationInWindow)
            if Self.viewRequiresTextInputKeyWindow(hitView) {
                isTextInputFocusAllowed = true
                isKeyboardNavigationFocusAllowed = true
            } else if hitView != nil {
                if let onExitTextInputToNavigation {
                    onExitTextInputToNavigation()
                } else {
                    isTextInputFocusAllowed = false
                    isKeyboardNavigationFocusAllowed = true
                    if !isKeyWindow {
                        makeKey()
                    }
                }
            } else if isKeyWindow {
                onRelinquishKeyRequested?()
            }
        }
        super.sendEvent(event)
    }

    public override func resignKey() {
        super.resignKey()
        isTextInputFocusAllowed = false
        isKeyboardNavigationFocusAllowed = false
        onResignKey?()
    }

    public static func viewRequiresTextInputKeyWindow(_ view: NSView?) -> Bool {
        var cursor = view
        while let current = cursor {
            if current is NSTextView || current is NSText {
                return true
            }
            if let textField = current as? NSTextField, textField.isEditable {
                return true
            }
            cursor = current.superview
        }
        return false
    }
}

/// Manages the transparent floating `EdgeSidebar` `NSPanel`, its `8pt` screen-edge placement,
/// non-stealing key-window focus lifecycle, and interruptible spring / Reduce Motion transitions.
@MainActor
public final class EdgePanelController: NSObject {
    public let panel: NSPanel
    private let sidebarPanel: EdgeSidebarPanel
    private let store: WorkspaceStore
    private let openBar: OpenBarController
    private let reduceMotionProvider: () -> Bool
    private let innerEdgeResizeView: InnerEdgeResizeView
    private var innerEdgePinConstraint: NSLayoutConstraint?
    private var globalMouseMonitor: Any?
    private var globalHoverMonitor: Any?
    private var localHoverMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var hideGeneration: UInt64 = 0
    private var isPreservingNavigationFocus: Bool = false

    private var activeResizeStartWidth: CGFloat?
    private var activeResizeScreen: NSScreen?
    private var hoverRevealMachine = EdgeHoverRevealStateMachine()
    private var hoverDwellTimer: Timer?

    private struct ActiveSpringTransition {
        var spring: EdgePanelSpringState
        var targetFrame: NSRect
        var targetScreen: NSScreen
        var edgeSide: EdgeSide
        var hideGenerationOnSettle: UInt64?
    }

    private var activeSpringTransition: ActiveSpringTransition?
    private var springDisplayLink: CADisplayLink?
    private var springDisplayLinkScreenId: String?
    private var lastDisplayLinkTimestamp: CFTimeInterval?
    private var activeSidebarScreen: NSScreen?

    public private(set) var lastTransitionStyle: KenarMotion.PanelTransitionStyle?
    var isSpringAnimationActive: Bool { springDisplayLink != nil }
    public var isOpenBarVisible: Bool { openBar.isVisible }
    public var openBarAccessibilityLabel: String { openBar.accessibilityLabel }
    public var openBarCapsuleFrame: NSRect { openBar.capsuleFrame }

    public init<Content: View>(
        store: WorkspaceStore,
        reduceMotionProvider: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        @ViewBuilder content: () -> Content
    ) {
        self.store = store
        self.reduceMotionProvider = reduceMotionProvider

        let p = EdgeSidebarPanel(
            contentRect: NSRect(x: 0, y: 0, width: KenarChromeMetrics.defaultSidebarWidth, height: 740),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let rootContainer = NSView(frame: NSRect(origin: .zero, size: p.frame.size))
        rootContainer.wantsLayer = true
        rootContainer.layer?.backgroundColor = NSColor.clear.cgColor
        rootContainer.layer?.masksToBounds = false

        let hosting = NSHostingView(rootView: content())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.masksToBounds = false
        rootContainer.addSubview(hosting)

        let resizeHandle = InnerEdgeResizeView(frame: .zero)
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        rootContainer.addSubview(resizeHandle)

        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: rootContainer.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: rootContainer.bottomAnchor),
            resizeHandle.topAnchor.constraint(equalTo: rootContainer.topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: rootContainer.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: KenarChromeMetrics.innerEdgeResizeHitWidth),
        ])

        p.contentView = rootContainer
        self.sidebarPanel = p
        self.panel = p
        self.innerEdgeResizeView = resizeHandle
        self.openBar = OpenBarController(
            edgeSide: store.snapshot.settings.edgeSide,
            verticalOffsetFraction: CGFloat(store.snapshot.settings.openBarVerticalOffset),
            accessibilityLabel: store.snapshot.strings.openBarAccessibilityLabel
        )

        super.init()

        updateInnerEdgeResizeAnchor(for: store.snapshot.settings.edgeSide)
        syncPanelLayoutDirection(for: store.snapshot.settings.uiLocale)

        self.innerEdgeResizeView.onResizeBegan = { [weak self] in
            self?.beginLiveWidthResize()
        }
        self.innerEdgeResizeView.onResizeChanged = { [weak self] deltaX in
            self?.updateLiveWidthResize(horizontalDelta: deltaX)
        }
        self.innerEdgeResizeView.onResizeEnded = { [weak self] deltaX in
            self?.endLiveWidthResize(horizontalDelta: deltaX)
        }

        self.openBar.onToggle = { [weak self] in
            self?.toggleSidebar()
        }
        self.openBar.onVerticalDragEnded = { [weak self] fraction in
            self?.store.updateSettings { settings in
                settings.openBarVerticalOffset = Float(fraction)
            }
        }
        self.openBar.onHorizontalResizeBegan = { [weak self] in
            self?.beginLiveWidthResize()
        }
        self.openBar.onHorizontalResizeChanged = { [weak self] deltaX in
            self?.updateLiveWidthResize(horizontalDelta: deltaX)
        }
        self.openBar.onHorizontalResizeEnded = { [weak self] deltaX in
            self?.endLiveWidthResize(horizontalDelta: deltaX)
        }
        self.openBar.onFileDragReveal = { [weak self] in
            guard let self, !self.store.isSidebarVisible else { return }
            self.showSidebar()
        }
        self.sidebarPanel.onResignKey = { [weak self] in
            self?.store.handleTextInputFocusEnded()
        }
        self.sidebarPanel.onRelinquishKeyRequested = { [weak self] in
            self?.endTextInputFocus()
        }
        self.sidebarPanel.onExitTextInputToNavigation = { [weak self] in
            self?.exitTextInputToNavigationFocus()
        }
        self.store.onTextInputFocusChanged = { [weak self] isActive in
            guard let self else { return }
            if isActive {
                self.beginTextInputFocus()
            } else if self.isPreservingNavigationFocus {
                self.exitTextInputToNavigationFocus()
            } else {
                self.endTextInputFocus()
            }
        }

        syncOpenBarVisibility()
        installMonitors()
    }

    deinit {
        springDisplayLink?.invalidate()
        hoverDwellTimer?.invalidate()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let globalHoverMonitor {
            NSEvent.removeMonitor(globalHoverMonitor)
        }
        if let localHoverMonitor {
            NSEvent.removeMonitor(localHoverMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    private func applyKeyEligibility(textInputAllowed: Bool, navigationAllowed: Bool) {
        sidebarPanel.isTextInputFocusAllowed = textInputAllowed
        sidebarPanel.isKeyboardNavigationFocusAllowed = navigationAllowed
        if (textInputAllowed || navigationAllowed) && panel.isVisible && !panel.isKeyWindow {
            panel.makeKey()
        }
    }

    private func preservingNavigationFocus(_ body: () -> Void) {
        let previous = isPreservingNavigationFocus
        isPreservingNavigationFocus = true
        defer { isPreservingNavigationFocus = previous }
        body()
        exitTextInputToNavigationFocus()
    }

    public func beginTextInputFocus() {
        applyKeyEligibility(textInputAllowed: true, navigationAllowed: true)
    }

    public func beginKeyboardNavigationFocus() {
        applyKeyEligibility(textInputAllowed: false, navigationAllowed: true)
    }

    public func exitTextInputToNavigationFocus() {
        if panel.firstResponder != nil {
            panel.makeFirstResponder(nil)
        }
        store.handleTextInputFocusEnded()
        applyKeyEligibility(textInputAllowed: false, navigationAllowed: true)
    }

    public func endTextInputFocus() {
        sidebarPanel.isTextInputFocusAllowed = false
        sidebarPanel.isKeyboardNavigationFocusAllowed = false
        if panel.firstResponder != nil {
            panel.makeFirstResponder(nil)
        }
        // Never invoke `resignKey()` directly (AppKit reserves it as a system notification).
        // Instead, hand key focus back to the frontmost app while keeping the floating panel visible.
        if panel.isKeyWindow,
           let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            frontmost.activate()
        }
    }

    public func toggleSidebar() {
        if store.isSidebarVisible {
            hideSidebar()
        } else {
            showSidebar()
        }
    }

    public func showSidebar(reduceMotionOverride: Bool? = nil) {
        guard let screen = Self.activeScreen() else { return }
        hideGeneration &+= 1
        activeSpringTransition?.hideGenerationOnSettle = nil
        store.reloadFromDisk()

        let settings = store.snapshot.settings
        let width = Self.resolvedSidebarWidth(
            settings: settings,
            displayId: Self.displayIdentifier(for: screen),
            visibleFrame: screen.visibleFrame
        )
        let openRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: width,
            open: true
        )
        let closedRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: width,
            open: false
        )

        let wasVisible = panel.isVisible
        let targetScreenId = Self.displayIdentifier(for: screen)
        let previousScreenId = resolvedActiveSidebarScreen().map(Self.displayIdentifier(for:))
        let switchedDisplay = previousScreenId != nil && previousScreenId != targetScreenId
        if switchedDisplay {
            stopSpringAnimation()
        }
        let reduceMotion = reduceMotionOverride ?? reduceMotionProvider()
        lastTransitionStyle = KenarMotion.panelTransitionStyle(reduceMotion: reduceMotion)

        endTextInputFocus()
        activeSidebarScreen = screen
        store.isSidebarVisible = true

        if reduceMotion {
            stopSpringAnimation()
            panel.setFrame(openRect, display: false)
            if !wasVisible || switchedDisplay {
                cancelPanelAlphaAnimation(resetTo: 0.0)
            }
            panel.orderFrontRegardless()
            syncOpenBarVisibility(targetScreen: screen)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = KenarMotion.reduceMotionCrossfadeDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            cancelPanelAlphaAnimation(resetTo: 1.0)
            if !wasVisible || switchedDisplay {
                panel.setFrame(closedRect, display: false)
            }
            panel.orderFrontRegardless()
            syncOpenBarVisibility(targetScreen: screen)
            startOrRetargetSpring(
                to: openRect,
                on: screen,
                edgeSide: settings.edgeSide,
                hideGenerationOnSettle: nil
            )
        }
    }

    public func hideSidebar(reduceMotionOverride: Bool? = nil) {
        guard store.isSidebarVisible else { return }
        let currentGen = hideGeneration &+ 1
        hideGeneration = currentGen
        endTextInputFocus()
        store.isSidebarVisible = false
        store.isSettingsPresented = false

        guard let screen = resolvedSidebarScreen() else {
            stopSpringAnimation()
            panel.orderOut(nil)
            activeSidebarScreen = nil
            syncOpenBarVisibility()
            return
        }

        let settings = store.snapshot.settings
        let width = Self.resolvedSidebarWidth(
            settings: settings,
            displayId: Self.displayIdentifier(for: screen),
            visibleFrame: screen.visibleFrame
        )
        let closedRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: width,
            open: false
        )

        let reduceMotion = reduceMotionOverride ?? reduceMotionProvider()
        lastTransitionStyle = KenarMotion.panelTransitionStyle(reduceMotion: reduceMotion)

        if reduceMotion {
            stopSpringAnimation()
            let screenId = Self.displayIdentifier(for: screen)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = KenarMotion.reduceMotionCrossfadeDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 0.0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.hideGeneration == currentGen, !self.store.isSidebarVisible else {
                        return
                    }
                    self.panel.orderOut(nil)
                    self.panel.alphaValue = 1.0
                    self.activeSidebarScreen = nil
                    let matchedScreen = NSScreen.screens.first { Self.displayIdentifier(for: $0) == screenId }
                    self.syncOpenBarVisibility(targetScreen: matchedScreen)
                }
            }
        } else {
            cancelPanelAlphaAnimation(resetTo: 1.0)
            if !panel.isVisible || Self.hasPanelExitedScreen(
                panel.frame,
                screenFrame: screen.frame,
                side: settings.edgeSide
            ) {
                stopSpringAnimation()
                panel.orderOut(nil)
                panel.setFrame(closedRect, display: false)
                activeSidebarScreen = nil
                syncOpenBarVisibility(targetScreen: screen)
                return
            }
            startOrRetargetSpring(
                to: closedRect,
                on: screen,
                edgeSide: settings.edgeSide,
                hideGenerationOnSettle: currentGen
            )
        }
    }

    public func applyUpdatedChromeSettings(_ settings: AppSettings) {
        updateInnerEdgeResizeAnchor(for: settings.edgeSide)
        syncPanelLayoutDirection(for: settings.uiLocale)
        if store.isSidebarVisible, let screen = resolvedSidebarScreen() {
            activeSidebarScreen = screen
            let width = Self.resolvedSidebarWidth(
                settings: settings,
                displayId: Self.displayIdentifier(for: screen),
                visibleFrame: screen.visibleFrame
            )
            let target = Self.computeFrame(
                for: screen,
                side: settings.edgeSide,
                width: width,
                open: true
            )
            let reduceMotion = reduceMotionProvider()
            if reduceMotion {
                stopSpringAnimation()
                panel.setFrame(target, display: true)
            } else {
                startOrRetargetSpring(
                    to: target,
                    on: screen,
                    edgeSide: settings.edgeSide,
                    hideGenerationOnSettle: nil
                )
            }
        } else if !store.isSidebarVisible && activeSpringTransition != nil {
            stopSpringAnimation()
            panel.orderOut(nil)
            activeSidebarScreen = nil
        }
        syncOpenBarVisibility()
    }

    public static func displayIdentifier(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "display-\(number.uint32Value)"
        }
        return "display-main"
    }

    public static func clampedSidebarWidth(_ proposed: CGFloat, visibleFrame: NSRect) -> CGFloat {
        let minWidth = KenarChromeMetrics.minSidebarWidth
        let maxWidth = max(minWidth, floor(visibleFrame.width * KenarChromeMetrics.maxSidebarWidthFraction))
        return min(max(proposed, minWidth), maxWidth)
    }

    public static func resolvedSidebarWidth(
        settings: AppSettings,
        displayId: String,
        visibleFrame: NSRect
    ) -> CGFloat {
        let stored = settings.sidebarWidthsByDisplay[displayId].map(CGFloat.init)
            ?? CGFloat(settings.sidebarWidth)
        return clampedSidebarWidth(stored, visibleFrame: visibleFrame)
    }

    public static func resizedSidebarWidth(
        startWidth: CGFloat,
        horizontalDelta: CGFloat,
        side: EdgeSide,
        visibleFrame: NSRect
    ) -> CGFloat {
        let proposed: CGFloat = switch side {
        case .right:
            startWidth - horizontalDelta
        case .left:
            startWidth + horizontalDelta
        }
        return clampedSidebarWidth(proposed, visibleFrame: visibleFrame)
    }

    public func persistSidebarWidth(
        _ width: CGFloat,
        forDisplayId displayId: String,
        visibleFrame: NSRect
    ) {
        let clamped = Self.clampedSidebarWidth(width, visibleFrame: visibleFrame)
        store.updateSettings { settings in
            settings.sidebarWidthsByDisplay[displayId] = Float(clamped)
        }
    }

    private func syncPanelLayoutDirection(for locale: UiLocale) {
        let direction: NSUserInterfaceLayoutDirection = locale == .fa ? .rightToLeft : .leftToRight
        guard let root = panel.contentView else { return }
        root.userInterfaceLayoutDirection = direction
        for subview in root.subviews {
            subview.userInterfaceLayoutDirection = direction
        }
    }

    private func updateInnerEdgeResizeAnchor(for side: EdgeSide) {
        guard let container = panel.contentView else { return }
        innerEdgePinConstraint?.isActive = false
        // Physical screen-edge docking: right-anchored panel's inner edge is its physical left edge, and vice versa.
        let pin: NSLayoutConstraint = switch side {
        case .right:
            innerEdgeResizeView.leftAnchor.constraint(equalTo: container.leftAnchor)
        case .left:
            innerEdgeResizeView.rightAnchor.constraint(equalTo: container.rightAnchor)
        }
        pin.isActive = true
        innerEdgePinConstraint = pin
    }

    private static func exposedSidebarSpan(
        of panelFrame: NSRect,
        in visibleFrame: NSRect,
        side: EdgeSide
    ) -> CGFloat {
        let inset = KenarChromeMetrics.outerInset
        return switch side {
        case .right:
            visibleFrame.maxX - inset - panelFrame.minX
        case .left:
            panelFrame.maxX - (visibleFrame.minX + inset)
        }
    }

    func beginLiveWidthResize() {
        let wasSpringActive = activeSpringTransition != nil
        let wasPanelVisible = panel.isVisible
        guard let screen = resolvedActiveSidebarScreen()
            ?? (store.isSidebarVisible ? panel.screen : nil)
            ?? Self.activeScreen()
        else { return }

        hideGeneration &+= 1
        stopSpringAnimation()
        cancelPanelAlphaAnimation(resetTo: 1.0)
        activeSidebarScreen = screen

        let settings = store.snapshot.settings
        let displayId = Self.displayIdentifier(for: screen)
        let startWidth: CGFloat
        let shouldSnapOpenFrame: Bool

        if wasPanelVisible && wasSpringActive {
            let exposed = Self.exposedSidebarSpan(
                of: panel.frame,
                in: screen.visibleFrame,
                side: settings.edgeSide
            )
            if exposed > 0 {
                startWidth = Self.clampedSidebarWidth(exposed, visibleFrame: screen.visibleFrame)
            } else {
                startWidth = Self.resolvedSidebarWidth(
                    settings: settings,
                    displayId: displayId,
                    visibleFrame: screen.visibleFrame
                )
            }
            store.isSidebarVisible = true
            shouldSnapOpenFrame = true
        } else if store.isSidebarVisible {
            startWidth = panel.frame.width
            shouldSnapOpenFrame = false
        } else {
            startWidth = Self.resolvedSidebarWidth(
                settings: settings,
                displayId: displayId,
                visibleFrame: screen.visibleFrame
            )
            store.isSidebarVisible = true
            shouldSnapOpenFrame = true
        }

        if shouldSnapOpenFrame {
            let frame = Self.computeFrame(
                for: screen,
                side: settings.edgeSide,
                width: startWidth,
                open: true
            )
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            syncOpenBarVisibility(targetScreen: screen)
        }

        activeResizeScreen = screen
        activeResizeStartWidth = startWidth
    }

    private func applyResizedWidth(horizontalDelta: CGFloat) -> (screen: NSScreen, width: CGFloat, frame: NSRect)? {
        guard let screen = resolvedSidebarScreen(preferring: activeResizeScreen),
              let startWidth = activeResizeStartWidth
        else { return nil }
        let settings = store.snapshot.settings
        let nextWidth = Self.resizedSidebarWidth(
            startWidth: startWidth,
            horizontalDelta: horizontalDelta,
            side: settings.edgeSide,
            visibleFrame: screen.visibleFrame
        )
        let nextFrame = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: nextWidth,
            open: true
        )
        panel.setFrame(nextFrame, display: true)
        return (screen, nextWidth, panel.frame)
    }

    func updateLiveWidthResize(horizontalDelta: CGFloat) {
        guard let result = applyResizedWidth(horizontalDelta: horizontalDelta) else { return }
        syncOpenBarTracking(panelFrame: result.frame, isSidebarOpen: true, targetScreen: result.screen)
    }

    func endLiveWidthResize(horizontalDelta: CGFloat) {
        defer {
            activeResizeScreen = nil
            activeResizeStartWidth = nil
        }
        guard let result = applyResizedWidth(horizontalDelta: horizontalDelta) else { return }
        syncOpenBarVisibility(targetScreen: result.screen)
        persistSidebarWidth(
            result.width,
            forDisplayId: Self.displayIdentifier(for: result.screen),
            visibleFrame: result.screen.visibleFrame
        )
    }

    public static func computeFrame(
        for screen: NSScreen,
        side: EdgeSide,
        width: CGFloat,
        open: Bool
    ) -> NSRect {
        computeFrame(
            for: screen.visibleFrame,
            screenFrame: screen.frame,
            side: side,
            width: width,
            open: open
        )
    }

    public static func computeFrame(
        for visibleFrame: NSRect,
        screenFrame: NSRect,
        side: EdgeSide,
        width: CGFloat,
        open: Bool
    ) -> NSRect {
        let inset = KenarChromeMetrics.outerInset
        let height = max(0, visibleFrame.height - (inset * 2))
        let y = visibleFrame.minY + inset

        let x: CGFloat = switch (side, open) {
        case (.right, true):
            visibleFrame.maxX - width - inset
        case (.right, false):
            screenFrame.maxX + inset
        case (.left, true):
            visibleFrame.minX + inset
        case (.left, false):
            screenFrame.minX - width - inset
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func resolvedActiveSidebarScreen() -> NSScreen? {
        guard let activeSidebarScreen, NSScreen.screens.contains(activeSidebarScreen) else {
            return nil
        }
        return activeSidebarScreen
    }

    private func resolvedSidebarScreen(preferring preferred: NSScreen? = nil) -> NSScreen? {
        if let preferred, NSScreen.screens.contains(preferred) {
            return preferred
        }
        return resolvedActiveSidebarScreen() ?? panel.screen ?? Self.activeScreen()
    }

    private func cancelPanelAlphaAnimation(resetTo alpha: CGFloat = 1.0) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = alpha
        }
        panel.alphaValue = alpha
    }

    private static func hasPanelExitedScreen(
        _ frame: NSRect,
        screenFrame: NSRect,
        side: EdgeSide
    ) -> Bool {
        switch side {
        case .right:
            frame.minX >= screenFrame.maxX
        case .left:
            frame.maxX <= screenFrame.minX
        }
    }

    private func completeHideSpringIfCurrent(
        settleHideGen: UInt64?,
        closedFrame: NSRect,
        targetScreen: NSScreen?
    ) {
        stopSpringAnimation()
        if let settleHideGen,
           hideGeneration == settleHideGen,
           !store.isSidebarVisible
        {
            panel.orderOut(nil)
            panel.setFrame(closedFrame, display: false)
            activeSidebarScreen = nil
        }
        syncOpenBarVisibility(targetScreen: targetScreen)
    }

    private func startOrRetargetSpring(
        to targetRect: NSRect,
        on targetScreen: NSScreen,
        edgeSide: EdgeSide,
        hideGenerationOnSettle: UInt64?
    ) {
        var spring: EdgePanelSpringState
        if var existing = activeSpringTransition?.spring {
            existing.retarget(to: Double(targetRect.origin.x))
            spring = existing
        } else {
            spring = EdgePanelSpringState(
                position: Double(panel.frame.origin.x),
                target: Double(targetRect.origin.x)
            )
        }

        activeSpringTransition = ActiveSpringTransition(
            spring: spring,
            targetFrame: targetRect,
            targetScreen: targetScreen,
            edgeSide: edgeSide,
            hideGenerationOnSettle: hideGenerationOnSettle
        )

        if spring.isSettled {
            if hideGenerationOnSettle != nil && !store.isSidebarVisible {
                completeHideSpringIfCurrent(
                    settleHideGen: hideGenerationOnSettle,
                    closedFrame: targetRect,
                    targetScreen: targetScreen
                )
            } else {
                stopSpringAnimation()
                panel.setFrame(targetRect, display: true)
                syncOpenBarVisibility(targetScreen: targetScreen)
            }
            return
        }

        let targetScreenId = Self.displayIdentifier(for: targetScreen)
        if springDisplayLink != nil, springDisplayLinkScreenId != targetScreenId {
            springDisplayLink?.invalidate()
            springDisplayLink = nil
            springDisplayLinkScreenId = nil
            lastDisplayLinkTimestamp = nil
        }

        if springDisplayLink == nil {
            let link = targetScreen.displayLink(target: self, selector: #selector(handleSpringFrame(_:)))
            lastDisplayLinkTimestamp = nil
            link.add(to: .main, forMode: .common)
            springDisplayLink = link
            springDisplayLinkScreenId = targetScreenId
        }
    }

    @objc private func handleSpringFrame(_ link: CADisplayLink) {
        guard var transition = activeSpringTransition else {
            stopSpringAnimation()
            return
        }

        let targetScreen = resolvedSidebarScreen(preferring: transition.targetScreen)

        let now = link.timestamp
        let dt: TimeInterval
        if let previous = lastDisplayLinkTimestamp {
            dt = max(1.0 / 240.0, min(now - previous, 1.0 / 20.0))
        } else {
            dt = max(1.0 / 240.0, min(link.targetTimestamp - now, 1.0 / 30.0))
        }
        lastDisplayLinkTimestamp = now

        let nextX = transition.spring.step(deltaTime: dt)
        activeSpringTransition = transition

        let targetFrame = transition.targetFrame
        let settleHideGen = transition.hideGenerationOnSettle
        let side = transition.edgeSide
        let isHiding = settleHideGen != nil && !store.isSidebarVisible

        var frame = targetFrame
        frame.origin.x = CGFloat(nextX)

        if isHiding {
            let hasExited = { (candidate: NSRect) -> Bool in
                targetScreen.map { Self.hasPanelExitedScreen(candidate, screenFrame: $0.frame, side: side) } ?? false
            }
            if !transition.spring.isSettled && !hasExited(frame) {
                panel.setFrame(frame, display: true)
            }
            if transition.spring.isSettled || hasExited(frame) || hasExited(panel.frame) {
                completeHideSpringIfCurrent(
                    settleHideGen: settleHideGen,
                    closedFrame: targetFrame,
                    targetScreen: targetScreen
                )
            } else {
                syncOpenBarTracking(panelFrame: panel.frame, isSidebarOpen: true, targetScreen: targetScreen)
            }
            return
        }

        panel.setFrame(frame, display: true)
        syncOpenBarTracking(panelFrame: panel.frame, isSidebarOpen: true, targetScreen: targetScreen)

        if transition.spring.isSettled {
            stopSpringAnimation()
            panel.setFrame(targetFrame, display: true)
            syncOpenBarVisibility(targetScreen: targetScreen)
        }
    }

    private func stopSpringAnimation() {
        springDisplayLink?.invalidate()
        springDisplayLink = nil
        springDisplayLinkScreenId = nil
        lastDisplayLinkTimestamp = nil
        activeSpringTransition = nil
    }

    private func syncOpenBarTracking(
        panelFrame: NSRect,
        isSidebarOpen: Bool,
        targetScreen: NSScreen? = nil
    ) {
        let settings = store.snapshot.settings
        guard settings.showOpenBar else { return }
        openBar.reposition(
            on: resolvedSidebarScreen(preferring: targetScreen),
            panelFrame: isSidebarOpen ? panelFrame : nil,
            isSidebarOpen: isSidebarOpen
        )
    }

    private func syncOpenBarVisibility(targetScreen: NSScreen? = nil) {
        let settings = store.snapshot.settings
        openBar.accessibilityLabel = store.snapshot.strings.openBarAccessibilityLabel
        let resolvedScreen = resolvedSidebarScreen(preferring: targetScreen)
        let trackedFrame: NSRect? = if store.isSidebarVisible {
            panel.frame
        } else {
            nil
        }
        openBar.update(
            edgeSide: settings.edgeSide,
            verticalOffsetFraction: CGFloat(settings.openBarVerticalOffset),
            panelFrame: trackedFrame,
            isSidebarOpen: store.isSidebarVisible,
            visible: settings.showOpenBar,
            targetScreen: resolvedScreen
        )
    }

    private func installMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp]
        ) { [weak self] event in
            let eventType = event.type
            Task { @MainActor in
                guard let self else { return }
                if eventType == .leftMouseUp {
                    if self.store.activeCardDrag != nil {
                        let inside = NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false)
                        self.store.finishCardDrag(insidePanel: inside)
                    }
                    return
                }
                guard self.store.isSidebarVisible,
                      self.store.activeCardDrag == nil,
                      !self.store.snapshot.settings.keepSidebarOpen,
                      !self.store.isSettingsPresented
                else { return }

                let clickPoint = NSEvent.mouseLocation
                if !NSMouseInRect(clickPoint, self.panel.frame, false)
                    && !NSMouseInRect(clickPoint, self.openBar.frame, false)
                {
                    self.hideSidebar()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.store.isSidebarVisible else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if self.handleKeyDown(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifiers: flags
            ) {
                return nil
            }
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == KeyCode.escapeKey else { return }
            Task { @MainActor in
                guard let self, self.store.activeCardDrag != nil else { return }
                self.store.cancelCardDrag()
            }
        }

        globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { [weak self] event in
            let isDragEvent = event.type == .leftMouseDragged
            Task { @MainActor in
                guard let self else { return }
                if isDragEvent && self.store.activeCardDrag != nil {
                    self.updateActiveCardDragFromScreenPointer()
                    return
                }
                self.processLivePointerEvent(isDragEvent: isDragEvent)
            }
        }

        localHoverMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let eventType = event.type
            Task { @MainActor in
                guard let self else { return }
                if self.store.activeCardDrag != nil {
                    if eventType == .leftMouseDragged {
                        self.updateActiveCardDragFromScreenPointer()
                    } else if eventType == .leftMouseUp {
                        let inside = NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false)
                        self.store.finishCardDrag(insidePanel: inside)
                    }
                    return
                }
                if eventType != .leftMouseUp {
                    self.processLivePointerEvent(isDragEvent: eventType == .leftMouseDragged)
                }
            }
            return event
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.applyUpdatedChromeSettings(self.store.snapshot.settings)
            }
        }
    }

    public enum KeyCode {
        public static let leftBracket: UInt16 = 33
        public static let returnKey: UInt16 = 36
        public static let deleteKey: UInt16 = 51
        public static let escapeKey: UInt16 = 53
        public static let enterKey: UInt16 = 76
        public static let downArrow: UInt16 = 125
        public static let upArrow: UInt16 = 126
    }

    /// Returns `true` only while a text input (`DualModeNSTextView`, search field,
    /// folder rename field, or popover text field) is actively editing text—never
    /// merely because `EdgeSidebarPanel` is the key window.
    public var isEditingTextInput: Bool {
        if store.isTextInputActive || store.editingFolderId != nil {
            return true
        }
        if Self.responderIsActiveTextInput(panel.firstResponder) {
            return true
        }
        if let keyWindow = NSApp?.keyWindow,
           keyWindow !== panel,
           Self.responderIsActiveTextInput(keyWindow.firstResponder)
        {
            return true
        }
        return false
    }

    private static func responderIsActiveTextInput(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if responder is NSText {
            return true
        }
        if let view = responder as? NSView {
            return EdgeSidebarPanel.viewRequiresTextInputKeyWindow(view)
        }
        return false
    }

    @discardableResult
    public func handleKeyDown(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        let relevantModifiers = modifiers.intersection([.command, .option, .control, .shift])
        let isEditingText = isEditingTextInput

        if relevantModifiers == .command {
            if keyCode == KeyCode.deleteKey {
                guard !isEditingText else { return false }
                if store.isOnFolderList {
                    if store.editingFolderId == nil, let selectedId = store.selectedFolderId {
                        store.requestDeleteFolder(selectedId)
                        return true
                    }
                } else if let targetId = store.focusedBlockId ?? store.snapshot.blocks.first?.id {
                    store.deleteBlock(targetId)
                    return true
                }
                return false
            }

            switch charactersIgnoringModifiers?.lowercased() {
            case "n":
                if store.isOnFolderList {
                    _ = store.createFolderInInlineRenameMode()
                } else if let createdId = store.createBlock() {
                    store.requestEditorFocus(for: createdId)
                }
                return true
            case "e":
                if !store.isOnFolderList {
                    store.toggleFocusedBlockEditMode()
                    return true
                }
            case "z":
                if !isEditingText && store.canUndo {
                    store.undoLastWorkspaceAction()
                    return true
                }
            case "f":
                store.presentSearch()
                return true
            case "[":
                if navigateBackOrHideSidebar() {
                    return true
                }
            case ",":
                store.isSettingsPresented.toggle()
                return true
            default:
                break
            }
        }

        if relevantModifiers == [.option, .command],
           !store.isOnFolderList,
           !isEditingText
        {
            switch keyCode {
            case KeyCode.upArrow:
                store.moveSelectedBlock(delta: -1)
                return true
            case KeyCode.downArrow:
                store.moveSelectedBlock(delta: 1)
                return true
            default:
                break
            }
        }

        if relevantModifiers == [.command, .shift],
           charactersIgnoringModifiers?.lowercased() == "m",
           !store.isOnFolderList,
           !isEditingText
        {
            if let targetId = store.focusedBlockId ?? store.snapshot.blocks.first?.id {
                store.movePopoverBlockId = targetId
                return true
            }
        }

        if relevantModifiers.isEmpty && !isEditingText {
            if store.isOnFolderList && store.editingFolderId == nil {
                switch keyCode {
                case KeyCode.upArrow:
                    store.moveFolderSelection(delta: -1)
                    return true
                case KeyCode.downArrow:
                    store.moveFolderSelection(delta: 1)
                    return true
                case KeyCode.returnKey, KeyCode.enterKey:
                    if let selectedId = store.selectedFolderId {
                        store.openFolder(selectedId)
                        return true
                    }
                default:
                    break
                }
            } else if !store.isOnFolderList {
                switch keyCode {
                case KeyCode.upArrow:
                    store.moveBlockSelection(delta: -1)
                    return true
                case KeyCode.downArrow:
                    store.moveBlockSelection(delta: 1)
                    return true
                case KeyCode.returnKey, KeyCode.enterKey:
                    if let targetId = store.focusedBlockId ?? store.snapshot.blocks.first?.id {
                        store.requestEditorFocus(for: targetId)
                        return true
                    }
                default:
                    break
                }
            }
        }

        if keyCode == KeyCode.escapeKey {
            if store.activeCardDrag != nil {
                store.cancelCardDrag()
                return true
            }
            if store.editingFolderId != nil {
                preservingNavigationFocus {
                    store.cancelFolderRename()
                }
                return true
            }
            if store.pendingDeleteFolderId != nil {
                store.pendingDeleteFolderId = nil
                return true
            }
            if store.isSettingsPresented {
                store.isSettingsPresented = false
                return true
            }
            if store.isSearchVisible {
                preservingNavigationFocus {
                    store.dismissSearch()
                }
                return true
            }
            if isEditingText {
                exitTextInputToNavigationFocus()
                return true
            }
            if navigateBackOrHideSidebar() {
                return true
            }
        }
        return false
    }

    private func navigateBackOrHideSidebar() -> Bool {
        if !store.isOnFolderList {
            preservingNavigationFocus {
                store.navigateBackToFolderList()
            }
            return true
        }
        if !store.snapshot.settings.keepSidebarOpen {
            hideSidebar()
            return true
        }
        return false
    }

    private func updateActiveCardDragFromScreenPointer() {
        let screenPoint = NSEvent.mouseLocation
        let panelFrame = panel.frame
        let sidebarPoint = CGPoint(
            x: screenPoint.x - panelFrame.minX,
            y: panelFrame.maxY - screenPoint.y
        )
        store.updateCardDrag(pointerLocation: sidebarPoint)
    }

    private func processLivePointerEvent(isDragEvent: Bool) {
        guard !store.isSidebarVisible, let screen = Self.activeScreen() else {
            cancelHoverDwellTimer()
            hoverRevealMachine.reset()
            return
        }
        let isFileDrag = isDragEvent && Self.dragPasteboardContainsFileURLs()
        _ = handlePointerActivity(
            mouseLocation: NSEvent.mouseLocation,
            screenFrame: screen.frame,
            isFileDragActive: isFileDrag,
            now: ProcessInfo.processInfo.systemUptime
        )
    }

    /// Evaluates edge-hover dwell (`≥300ms`) and Finder file-drag edge approach to reveal the collapsed panel
    /// without activating or stealing focus from the frontmost app.
    @discardableResult
    public func handlePointerActivity(
        mouseLocation: NSPoint,
        screenFrame: NSRect,
        isFileDragActive: Bool,
        now: TimeInterval,
        reduceMotionOverride: Bool? = nil
    ) -> EdgeRevealAction {
        let settings = store.snapshot.settings
        let action = hoverRevealMachine.evaluate(
            mouseLocation: mouseLocation,
            screenFrame: screenFrame,
            edgeSide: settings.edgeSide,
            isSidebarVisible: store.isSidebarVisible,
            isHoverRevealEnabled: settings.edgeHoverReveal,
            isFileDragActive: isFileDragActive,
            now: now
        )

        switch action {
        case .none:
            cancelHoverDwellTimer()
        case .wait(let remaining):
            scheduleHoverDwellTimer(after: remaining)
        case .reveal:
            cancelHoverDwellTimer()
            showSidebar(reduceMotionOverride: reduceMotionOverride)
        }
        return action
    }

    private func scheduleHoverDwellTimer(after delay: TimeInterval) {
        guard hoverDwellTimer == nil else { return }
        let clampedDelay = max(0.01, delay)
        let timer = Timer(timeInterval: clampedDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hoverDwellTimer = nil
                guard !self.store.isSidebarVisible, let screen = Self.activeScreen() else {
                    self.hoverRevealMachine.reset()
                    return
                }
                _ = self.handlePointerActivity(
                    mouseLocation: NSEvent.mouseLocation,
                    screenFrame: screen.frame,
                    isFileDragActive: false,
                    now: ProcessInfo.processInfo.systemUptime
                )
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverDwellTimer = timer
    }

    private func cancelHoverDwellTimer() {
        hoverDwellTimer?.invalidate()
        hoverDwellTimer = nil
    }

    private static func dragPasteboardContainsFileURLs() -> Bool {
        let dragPasteboard = NSPasteboard(name: .drag)
        return dragPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
    }

    static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

/// Outcome of evaluating pointer position for edge-hover or file-drag reveal.
public enum EdgeRevealAction: Equatable, Sendable {
    case none
    case wait(remaining: TimeInterval)
    case reveal
}

/// Pure, deterministic state machine for screen-edge hover dwell (`≥300ms`, D3) and Finder file-drag reveal.
public struct EdgeHoverRevealStateMachine: Equatable, Sendable {
    public let dwellThreshold: TimeInterval
    public let edgeTriggerBand: CGFloat
    public let fileDragApproachBand: CGFloat
    public private(set) var dwellStartTime: TimeInterval?

    public init(
        dwellThreshold: TimeInterval = KenarChromeMetrics.edgeHoverDwellSeconds,
        edgeTriggerBand: CGFloat = KenarChromeMetrics.edgeHoverTriggerBand,
        fileDragApproachBand: CGFloat = KenarChromeMetrics.fileDragEdgeApproachBand
    ) {
        self.dwellThreshold = dwellThreshold
        self.edgeTriggerBand = edgeTriggerBand
        self.fileDragApproachBand = fileDragApproachBand
    }

    public mutating func reset() {
        dwellStartTime = nil
    }

    public mutating func evaluate(
        mouseLocation: NSPoint,
        screenFrame: NSRect,
        edgeSide: EdgeSide,
        isSidebarVisible: Bool,
        isHoverRevealEnabled: Bool,
        isFileDragActive: Bool,
        now: TimeInterval
    ) -> EdgeRevealAction {
        guard !isSidebarVisible else {
            reset()
            return .none
        }

        let withinVerticalBounds =
            mouseLocation.y >= screenFrame.minY && mouseLocation.y <= screenFrame.maxY
        guard withinVerticalBounds else {
            reset()
            return .none
        }

        if isFileDragActive,
           Self.isInEdgeBand(
               x: mouseLocation.x,
               screenFrame: screenFrame,
               edgeSide: edgeSide,
               band: fileDragApproachBand
           )
        {
            reset()
            return .reveal
        }

        guard isHoverRevealEnabled else {
            reset()
            return .none
        }

        guard Self.isInEdgeBand(
            x: mouseLocation.x,
            screenFrame: screenFrame,
            edgeSide: edgeSide,
            band: edgeTriggerBand
        ) else {
            reset()
            return .none
        }

        guard let startedAt = dwellStartTime else {
            dwellStartTime = now
            return .wait(remaining: dwellThreshold)
        }

        let elapsed = now - startedAt
        if elapsed >= dwellThreshold {
            reset()
            return .reveal
        }
        return .wait(remaining: dwellThreshold - elapsed)
    }

    private static func isInEdgeBand(
        x: CGFloat,
        screenFrame: NSRect,
        edgeSide: EdgeSide,
        band: CGFloat
    ) -> Bool {
        switch edgeSide {
        case .right:
            x >= screenFrame.maxX - band && x <= screenFrame.maxX + 1
        case .left:
            x <= screenFrame.minX + band && x >= screenFrame.minX - 1
        }
    }
}

/// Transparent vertical strip along the `EdgeSidebar`'s inner edge enabling direct live width resizing (D1).
@MainActor
private final class InnerEdgeResizeView: NSView {
    private var dragStartX: CGFloat?

    var onResizeBegan: (() -> Void)?
    var onResizeChanged: ((CGFloat) -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartX = NSEvent.mouseLocation.x
        NSCursor.resizeLeftRight.set()
        onResizeBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startX = dragStartX else { return }
        NSCursor.resizeLeftRight.set()
        onResizeChanged?(NSEvent.mouseLocation.x - startX)
    }

    override func mouseUp(with event: NSEvent) {
        guard let startX = dragStartX else { return }
        dragStartX = nil
        NSCursor.arrow.set()
        onResizeEnded?(NSEvent.mouseLocation.x - startX)
    }
}
