import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Non-activating borderless floating NSPanel implementing the SideNotes-style `EdgeSidebar`.
@MainActor
public final class EdgePanelController {
    private final class SlidingPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    public let panel: NSPanel
    private let backdropView = SidebarBackdropContainerView()
    private let store: WorkspaceStore
    private let openBar: OpenBarController
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var hideGeneration: UInt64 = 0

    public init<Content: View>(store: WorkspaceStore, @ViewBuilder content: () -> Content) {
        self.store = store

        let p = SlidingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 392, height: 740),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = backdropView
        self.panel = p
        self.openBar = OpenBarController(edgeSide: store.snapshot.settings.edgeSide)
        self.openBar.onActivate = { [weak self] in
            self?.showSidebar()
        }

        backdropView.embedSwiftUIView(content())
        syncOpenBarVisibility()
        installMonitors()
    }

    deinit {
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

    public func toggleSidebar() {
        if store.isSidebarVisible {
            hideSidebar()
        } else {
            showSidebar()
        }
    }

    public func showSidebar() {
        guard let screen = Self.activeScreen() else { return }
        hideGeneration &+= 1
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

        if !panel.isVisible {
            panel.setFrame(closedRect, display: false)
        }

        store.isSidebarVisible = true
        syncOpenBarVisibility()
        panel.makeKeyAndOrderFront(nil)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = KenarMotion.panelSlideDuration(reduceMotion: reduceMotion)
            ctx.timingFunction = KenarMotion.criticallyDampedTiming
            panel.animator().setFrame(openRect, display: true)
        }
    }

    public func hideSidebar() {
        guard store.isSidebarVisible else { return }
        let currentGen = hideGeneration &+ 1
        hideGeneration = currentGen
        store.isSidebarVisible = false
        store.isSettingsPresented = false

        let screen = panel.screen ?? Self.activeScreen()
        guard let screen else {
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

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = KenarMotion.panelSlideDuration(reduceMotion: reduceMotion)
            ctx.timingFunction = KenarMotion.criticallyDampedTiming
            panel.animator().setFrame(closedRect, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.hideGeneration == currentGen, !self.store.isSidebarVisible else {
                    return
                }
                self.panel.orderOut(nil)
                self.syncOpenBarVisibility()
            }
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
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = KenarMotion.panelSlideDuration(reduceMotion: reduceMotion)
                ctx.timingFunction = KenarMotion.criticallyDampedTiming
                panel.animator().setFrame(target, display: true)
            }
        }
    }

    public static func computeFrame(
        for screen: NSScreen,
        side: EdgeSide,
        width: CGFloat,
        open: Bool
    ) -> NSRect {
        let vis = screen.visibleFrame
        let verticalInset: CGFloat = 10
        let edgeMargin: CGFloat = 8
        let height = max(420, vis.height - (verticalInset * 2))
        let y = vis.minY + verticalInset

        let x: CGFloat = switch (side, open) {
        case (.right, true):
            vis.maxX - width - edgeMargin
        case (.right, false):
            screen.frame.maxX + 6
        case (.left, true):
            vis.minX + edgeMargin
        case (.left, false):
            screen.frame.minX - width - 6
        }
        return NSRect(x: x, y: y, width: width, height: height)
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

            if flags == .command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "n":
                    self.store.createBlock()
                    return nil
                case "e":
                    self.store.toggleFocusedBlockEditMode()
                    return nil
                case "f":
                    self.store.isSearchFocusedRequested = true
                    return nil
                case ",":
                    self.store.isSettingsPresented.toggle()
                    return nil
                default:
                    break
                }
            }

            if event.keyCode == 53 { // Escape
                if self.store.isSettingsPresented {
                    self.store.isSettingsPresented = false
                    return nil
                }
                if !self.store.snapshot.searchQuery.isEmpty {
                    self.store.setSearchQuery("")
                    return nil
                }
                if !self.store.snapshot.settings.keepSidebarOpen {
                    self.hideSidebar()
                    return nil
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

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
