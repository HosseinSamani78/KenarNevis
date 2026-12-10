import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Coordinates the macOS utility lifecycle: Menu Bar item, global hotkey, standard Edit menu
/// responder chain, font registration, and the floating `EdgePanelController`.
@MainActor
public final class AppCoordinator: NSObject, NSApplicationDelegate {
    public private(set) var store: WorkspaceStore!
    public private(set) var panelController: EdgePanelController!
    internal let hotkeyRegistrar = GlobalHotkeyRegistrar()
    internal private(set) var statusItem: NSStatusItem?
    private let storeFactory: () throws -> WorkspaceStore
    private let reduceMotionProvider: () -> Bool

    public convenience override init() {
        self.init(
            storeFactory: { try WorkspaceStore() },
            reduceMotionProvider: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        )
    }

    internal init(
        storeFactory: @escaping () throws -> WorkspaceStore,
        reduceMotionProvider: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    ) {
        self.storeFactory = storeFactory
        self.reduceMotionProvider = reduceMotionProvider
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Self.installStandardResponderMenus()
        FontCascadeManager.shared.registerBundledFonts()

        do {
            let ws = try storeFactory()
            self.store = ws
            let controller = EdgePanelController(
                store: ws,
                reduceMotionProvider: reduceMotionProvider
            ) {
                EdgeSidebarRootView(store: ws)
            }
            self.panelController = controller

            ws.onChromeSettingsChanged = { [weak self] updated in
                guard let self else { return }
                self.panelController.applyUpdatedChromeSettings(updated)
                self.registerHotkey(spec: updated.globalHotkey)
                self.updateStatusItemIcon(for: updated.edgeSide)
            }

            setupStatusItem()
            registerHotkey(spec: ws.snapshot.settings.globalHotkey)
            // Keep EdgeSidebar hidden on launch per Spec §7; reveal only via documented show triggers.
        } catch {
            let alert = NSAlert()
            alert.messageText = "KenarNevis Failed to Open Vault"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        hotkeyRegistrar.unregister()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func registerHotkey(spec: String) {
        hotkeyRegistrar.register(spec: spec) { [weak self] in
            self?.panelController?.toggleSidebar()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "KenarNevis (کنارنویس)"
        }
        self.statusItem = item
        updateStatusItemIcon(for: store.snapshot.settings.edgeSide)
    }

    private func updateStatusItemIcon(for side: EdgeSide) {
        let symbolName = side == .right ? "sidebar.right" : "sidebar.left"
        if let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: "KenarNevis"
        ) {
            image.isTemplate = true
            statusItem?.button?.image = image
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController?.toggleSidebar()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            presentStatusContextMenu()
        } else {
            panelController?.toggleSidebar()
        }
    }

    public func buildStatusMenu(for store: WorkspaceStore) -> NSMenu {
        let strings = store.snapshot.strings
        let shortcutLabel = GlobalHotkeyRegistrar.parse(
            spec: store.snapshot.settings.globalHotkey
        ).displayLabel

        let menu = NSMenu()
        menu.userInterfaceLayoutDirection =
            store.snapshot.settings.uiLocale == .fa ? .rightToLeft : .leftToRight

        let visibilityTitle = store.isSidebarVisible
            ? strings.menuHideSidebar
            : strings.menuShowSidebar
        let toggleItem = NSMenuItem(
            title: "\(visibilityTitle)  (\(shortcutLabel))",
            action: #selector(menuToggleSidebar),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let pinItem = NSMenuItem(
            title: strings.menuPinSidebar,
            action: #selector(menuTogglePin),
            keyEquivalent: ""
        )
        pinItem.target = self
        pinItem.state = store.snapshot.settings.keepSidebarOpen ? .on : .off
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let newBlockItem = NSMenuItem(
            title: strings.menuNewBlock,
            action: #selector(menuCreateBlock),
            keyEquivalent: "n"
        )
        newBlockItem.target = self
        menu.addItem(newBlockItem)

        let settingsItem = NSMenuItem(
            title: "\(strings.settingsLabel)…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: strings.menuQuit,
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func presentStatusContextMenu() {
        guard let statusItem, let store else { return }
        let menu = buildStatusMenu(for: store)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleSidebar() {
        panelController?.toggleSidebar()
    }

    @objc private func menuTogglePin() {
        store?.toggleKeepSidebarOpen()
    }

    @objc private func menuCreateBlock() {
        panelController?.showSidebar()
        store?.createBlock()
    }

    @objc private func menuOpenSettings() {
        panelController?.showSidebar()
        store?.isSettingsPresented = true
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    /// Ensures `⌘C`, `⌘V`, `⌘X`, `⌘A`, `⌘Z`, and `⇧⌘Z` route through the responder chain inside
    /// non-activating floating `NSPanel` editors when running as a menu-bar `.accessory` app.
    public static func installStandardResponderMenus() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit KenarNevis",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}
