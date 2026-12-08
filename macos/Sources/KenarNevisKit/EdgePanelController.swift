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
    public var onResignKey: (() -> Void)?
    public var onRelinquishKeyRequested: (() -> Void)?

    public override var canBecomeKey: Bool { isTextInputFocusAllowed }
    public override var canBecomeMain: Bool { false }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let hitView = contentView?.hitTest(event.locationInWindow)
            if Self.viewRequiresTextInputKeyWindow(hitView) {
                isTextInputFocusAllowed = true
            } else if isKeyWindow {
                onRelinquishKeyRequested?()
            }
        }
        super.sendEvent(event)
    }

    public override func resignKey() {
        super.resignKey()
        isTextInputFocusAllowed = false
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
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var hideGeneration: UInt64 = 0

    private var activeSpring: EdgePanelSpringState?
    private var springTargetFrame: NSRect = .zero
    private var springDisplayLink: CADisplayLink?
    private var lastDisplayLinkTimestamp: CFTimeInterval?
    private var pendingHideGeneration: UInt64?

    public private(set) var lastTransitionStyle: KenarMotion.PanelTransitionStyle?

    public init<Content: View>(store: WorkspaceStore, @ViewBuilder content: () -> Content) {
        self.store = store

        let p = EdgeSidebarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 392, height: 740),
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
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: rootContainer.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: rootContainer.bottomAnchor),
        ])

        p.contentView = rootContainer
        self.sidebarPanel = p
        self.panel = p
        self.openBar = OpenBarController(edgeSide: store.snapshot.settings.edgeSide)

        super.init()

        self.openBar.onActivate = { [weak self] in
            self?.showSidebar()
        }
        self.sidebarPanel.onResignKey = { [weak self] in
            self?.store.handleTextInputFocusEnded()
        }
        self.sidebarPanel.onRelinquishKeyRequested = { [weak self] in
            self?.endTextInputFocus()
        }
        self.store.onTextInputFocusChanged = { [weak self] isActive in
            guard let self else { return }
            if isActive {
                self.beginTextInputFocus()
            } else {
                self.endTextInputFocus()
            }
        }

        syncOpenBarVisibility()
        installMonitors()
    }

    deinit {
        springDisplayLink?.invalidate()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    public func beginTextInputFocus() {
        sidebarPanel.isTextInputFocusAllowed = true
        if panel.isVisible && !panel.isKeyWindow {
            panel.makeKey()
        }
    }

    public func endTextInputFocus() {
        sidebarPanel.isTextInputFocusAllowed = false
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
        pendingHideGeneration = nil
        store.reloadFromDisk()

        let settings = store.snapshot.settings
        let openRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: CGFloat(settings.sidebarWidth),
            open: true
        )
        let closedRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: CGFloat(settings.sidebarWidth),
            open: false
        )

        let wasVisible = panel.isVisible
        let reduceMotion = reduceMotionOverride
            ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        lastTransitionStyle = KenarMotion.panelTransitionStyle(reduceMotion: reduceMotion)

        endTextInputFocus()
        store.isSidebarVisible = true
        syncOpenBarVisibility()

        if reduceMotion {
            stopSpringAnimation()
            panel.setFrame(openRect, display: false)
            if !wasVisible {
                panel.alphaValue = 0.0
            }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = KenarMotion.reduceMotionCrossfadeDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.alphaValue = 1.0
            if !wasVisible {
                panel.setFrame(closedRect, display: false)
            }
            panel.orderFrontRegardless()
            startOrRetargetSpring(to: openRect, hideGenerationOnSettle: nil)
        }
    }

    public func hideSidebar(reduceMotionOverride: Bool? = nil) {
        guard store.isSidebarVisible else { return }
        let currentGen = hideGeneration &+ 1
        hideGeneration = currentGen
        endTextInputFocus()
        store.isSidebarVisible = false
        store.isSettingsPresented = false

        let screen = panel.screen ?? Self.activeScreen()
        guard let screen else {
            stopSpringAnimation()
            panel.orderOut(nil)
            syncOpenBarVisibility()
            return
        }

        let settings = store.snapshot.settings
        let closedRect = Self.computeFrame(
            for: screen,
            side: settings.edgeSide,
            width: CGFloat(settings.sidebarWidth),
            open: false
        )

        let reduceMotion = reduceMotionOverride
            ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        lastTransitionStyle = KenarMotion.panelTransitionStyle(reduceMotion: reduceMotion)

        if reduceMotion {
            stopSpringAnimation()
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
                    self.syncOpenBarVisibility()
                }
            }
        } else {
            startOrRetargetSpring(to: closedRect, hideGenerationOnSettle: currentGen)
        }
    }

    public func applyUpdatedChromeSettings(_ settings: AppSettings) {
        openBar.reposition()
        syncOpenBarVisibility()
        if store.isSidebarVisible, let screen = panel.screen ?? Self.activeScreen() {
            let target = Self.computeFrame(
                for: screen,
                side: settings.edgeSide,
                width: CGFloat(settings.sidebarWidth),
                open: true
            )
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if reduceMotion {
                stopSpringAnimation()
                panel.setFrame(target, display: true)
            } else {
                startOrRetargetSpring(to: target, hideGenerationOnSettle: nil)
            }
        }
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

    private func startOrRetargetSpring(to targetRect: NSRect, hideGenerationOnSettle: UInt64?) {
        springTargetFrame = targetRect
        pendingHideGeneration = hideGenerationOnSettle

        if var existing = activeSpring {
            existing.retarget(to: Double(targetRect.origin.x))
            activeSpring = existing
        } else {
            let startX = Double(panel.frame.origin.x)
            activeSpring = EdgePanelSpringState(
                position: startX,
                target: Double(targetRect.origin.x)
            )
        }

        if springDisplayLink == nil {
            let link = panel.displayLink(target: self, selector: #selector(handleSpringFrame(_:)))
            lastDisplayLinkTimestamp = nil
            link.add(to: .main, forMode: .common)
            springDisplayLink = link
        }
    }

    @objc private func handleSpringFrame(_ link: CADisplayLink) {
        guard var spring = activeSpring else {
            stopSpringAnimation()
            return
        }

        let now = link.timestamp
        let dt: TimeInterval
        if let previous = lastDisplayLinkTimestamp {
            dt = max(1.0 / 240.0, min(now - previous, 1.0 / 20.0))
        } else {
            dt = max(1.0 / 240.0, min(link.targetTimestamp - now, 1.0 / 30.0))
        }
        lastDisplayLinkTimestamp = now

        let nextX = spring.step(deltaTime: dt)
        activeSpring = spring

        var frame = springTargetFrame
        frame.origin.x = CGFloat(nextX)
        panel.setFrame(frame, display: true)

        if spring.isSettled {
            let settleHideGen = pendingHideGeneration
            stopSpringAnimation()
            panel.setFrame(springTargetFrame, display: true)

            if let settleHideGen,
               hideGeneration == settleHideGen,
               !store.isSidebarVisible
            {
                panel.orderOut(nil)
                syncOpenBarVisibility()
            }
        }
    }

    private func stopSpringAnimation() {
        springDisplayLink?.invalidate()
        springDisplayLink = nil
        lastDisplayLinkTimestamp = nil
        activeSpring = nil
        pendingHideGeneration = nil
    }

    private func syncOpenBarVisibility() {
        let settings = store.snapshot.settings
        let shouldShow = settings.showOpenBar && !store.isSidebarVisible
        openBar.update(edgeSide: settings.edgeSide, visible: shouldShow)
    }

    private func installMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.store.isSidebarVisible,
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
        public static let returnKey: UInt16 = 36
        public static let deleteKey: UInt16 = 51
        public static let escapeKey: UInt16 = 53
        public static let enterKey: UInt16 = 76
        public static let downArrow: UInt16 = 125
        public static let upArrow: UInt16 = 126
    }

    @discardableResult
    public func handleKeyDown(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        if modifiers == .command {
            if keyCode == KeyCode.deleteKey {
                if store.isOnFolderList,
                   store.editingFolderId == nil,
                   !panel.isKeyWindow,
                   let selectedId = store.selectedFolderId
                {
                    store.requestDeleteFolder(selectedId)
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
            case "f":
                store.presentSearch()
                return true
            case "[":
                if !store.isOnFolderList {
                    store.navigateBackToFolderList()
                    return true
                }
            case ",":
                store.isSettingsPresented.toggle()
                return true
            default:
                break
            }
        }

        if modifiers.isEmpty && store.isOnFolderList && store.editingFolderId == nil && !panel.isKeyWindow {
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
        }

        if keyCode == KeyCode.escapeKey {
            if store.editingFolderId != nil {
                store.cancelFolderRename()
                endTextInputFocus()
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
                store.dismissSearch()
                endTextInputFocus()
                return true
            }
            if panel.isKeyWindow {
                endTextInputFocus()
                return true
            }
            if !store.isOnFolderList {
                store.navigateBackToFolderList()
                return true
            }
            if !store.snapshot.settings.keepSidebarOpen {
                hideSidebar()
                return true
            }
        }
        return false
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
