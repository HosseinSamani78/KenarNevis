import AppKit
import Carbon
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class EdgeSidebarShellTests: XCTestCase {
    private func makeIsolatedStore() throws -> (root: URL, store: WorkspaceStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KenarNevisShellTests-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let store = try WorkspaceStore(
            configDir: config.path,
            vaultOverride: vault.path,
            seedIfEmpty: false
        )
        return (root, store)
    }

    func testDefaultShortcutPresetIsOptionCommandN() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(
            store.snapshot.settings.globalHotkey,
            "opt+cmd+n",
            "Fresh vault settings must default global shortcut to opt+cmd+n"
        )
        XCTAssertEqual(
            GlobalHotkeyRegistrar.defaultSpec,
            "opt+cmd+n",
            "GlobalHotkeyRegistrar defaultSpec must match opt+cmd+n"
        )
        XCTAssertTrue(
            GlobalHotkeyRegistrar.presetSpecs.contains(where: { $0.spec == "opt+cmd+n" && $0.label == "⌥⌘N" }),
            "Shortcut presets must include ⌥⌘N (opt+cmd+n)"
        )

        let parsed = GlobalHotkeyRegistrar.parse(spec: "opt+cmd+n")
        XCTAssertEqual(parsed.displayLabel, "⌥⌘N", "opt+cmd+n must format as ⌥⌘N")
        XCTAssertEqual(parsed.keyCode, UInt32(kVK_ANSI_N), "opt+cmd+n must bind kVK_ANSI_N")
        XCTAssertEqual(
            parsed.carbonModifiers,
            UInt32(optionKey | cmdKey),
            "opt+cmd+n must use Option + Command Carbon modifiers"
        )
    }

    func testStatusMenuExposesShowAndPinActionsWithState() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        store.updateSettings { settings in
            settings.uiLocale = .en
            settings.keepSidebarOpen = false
        }
        store.isSidebarVisible = false

        let coordinator = AppCoordinator()
        let hiddenMenu = coordinator.buildStatusMenu(for: store)

        let showItem = try XCTUnwrap(
            hiddenMenu.items.first(where: { $0.title.contains("Show KenarNevis") }),
            "Menu bar extra must expose a Show action when EdgeSidebar is hidden"
        )
        XCTAssertTrue(
            showItem.title.contains("⌥⌘N"),
            "Show action should display the active ⌥⌘N global shortcut"
        )

        let pinItem = try XCTUnwrap(
            hiddenMenu.items.first(where: { $0.title == "Pin KenarNevis" }),
            "Menu bar extra must expose a Pin toggle action"
        )
        XCTAssertEqual(pinItem.state, .off, "Pin item must be unchecked when keepSidebarOpen is false")

        // Pin via store and verify menu reflects checked state and Hide label when visible.
        store.toggleKeepSidebarOpen()
        store.isSidebarVisible = true

        let visiblePinnedMenu = coordinator.buildStatusMenu(for: store)
        XCTAssertNotNil(
            visiblePinnedMenu.items.first(where: { $0.title.contains("Hide KenarNevis") }),
            "Menu bar extra must switch to Hide when EdgeSidebar is visible"
        )
        let checkedPinItem = try XCTUnwrap(
            visiblePinnedMenu.items.first(where: { $0.title == "Pin KenarNevis" }),
            "Menu bar extra must retain Pin toggle when sidebar is visible"
        )
        XCTAssertEqual(checkedPinItem.state, .on, "Pin item must be checked when keepSidebarOpen is true")
    }

    func testPanelMotionParametersAndInterruptibleSpringPhysics() {
        XCTAssertEqual(KenarMotion.panelSpringResponse, 0.35, accuracy: 0.0001)
        XCTAssertEqual(KenarMotion.panelSpringDamping, 0.88, accuracy: 0.0001)
        XCTAssertEqual(KenarMotion.reduceMotionCrossfadeDuration, 0.15, accuracy: 0.0001)

        XCTAssertEqual(
            KenarMotion.panelTransitionStyle(reduceMotion: false),
            .spring(response: 0.35, damping: 0.88),
            "Standard motion must use response 0.35, damping 0.88 spring"
        )
        XCTAssertEqual(
            KenarMotion.panelTransitionStyle(reduceMotion: true),
            .crossfade(duration: 0.15),
            "Reduce Motion must degrade panel show/hide to a 150ms crossfade"
        )

        // Simulate sliding in from offscreen (1440) toward open position (1100),
        // then interrupting mid-flight to retarget back to 1440.
        var spring = EdgePanelSpringState(position: 1440, target: 1100)
        for _ in 0..<8 {
            _ = spring.step(deltaTime: 1.0 / 120.0)
        }
        let midPosition = spring.position
        let midVelocity = spring.velocity
        XCTAssertLessThan(midPosition, 1440, "Spring should have moved toward open target")
        XCTAssertGreaterThan(midPosition, 1100, "Spring should still be mid-flight after 66ms")
        XCTAssertLessThan(midVelocity, 0, "Spring velocity should point toward open target")

        spring.retarget(to: 1440)
        XCTAssertEqual(
            spring.position,
            midPosition,
            accuracy: 0.0001,
            "Interrupting mid-flight must preserve current on-screen position without jumping"
        )
        XCTAssertEqual(
            spring.velocity,
            midVelocity,
            accuracy: 0.0001,
            "Interrupting mid-flight must preserve live velocity for smooth reversal"
        )

        for _ in 0..<240 where !spring.isSettled {
            _ = spring.step(deltaTime: 1.0 / 120.0)
        }
        XCTAssertTrue(spring.isSettled, "Spring must converge cleanly after reversal")
        XCTAssertEqual(spring.position, 1440, accuracy: 0.01)
    }

    func testSharedSurfacePrimitivesRespectAccessibilityAndChromeMetrics() {
        XCTAssertEqual(KenarChromeMetrics.outerInset, 8)
        XCTAssertEqual(KenarChromeMetrics.headerHeight, 52)
        XCTAssertEqual(KenarChromeMetrics.cardGap, 10)
        XCTAssertEqual(KenarChromeMetrics.headerButtonDiameter, 32)
        XCTAssertGreaterThanOrEqual(KenarChromeMetrics.minimumHitTarget, 28)

        let standardChrome = KenarSurfaceStyle.resolveFallback(
            role: .chromeCard,
            reduceTransparency: false,
            increasedContrast: false
        )
        XCTAssertEqual(standardChrome.backing, .regularMaterial)
        XCTAssertFalse(standardChrome.usesSemanticBorderEmphasis)

        let opaqueChrome = KenarSurfaceStyle.resolveFallback(
            role: .chromeCard,
            reduceTransparency: true,
            increasedContrast: false
        )
        XCTAssertEqual(
            opaqueChrome.backing,
            .opaqueWindowBackground,
            "Reduce Transparency must switch chrome fallback from material to opaque semantic window background"
        )

        let highContrastChrome = KenarSurfaceStyle.resolveFallback(
            role: .chromeCard,
            reduceTransparency: false,
            increasedContrast: true
        )
        XCTAssertTrue(
            highContrastChrome.usesSemanticBorderEmphasis,
            "Increase Contrast must emphasize semantic borders"
        )
        XCTAssertGreaterThan(
            highContrastChrome.borderLineWidth,
            standardChrome.borderLineWidth,
            "Increase Contrast must thicken border stroke"
        )

        let opaqueButton = KenarSurfaceStyle.resolveFallback(
            role: .chromeButton,
            reduceTransparency: true,
            increasedContrast: true
        )
        XCTAssertEqual(opaqueButton.backing, .opaqueControlBackground)
        XCTAssertTrue(opaqueButton.usesSemanticBorderEmphasis)
    }

    func testEdgePanelConfigurationIsTransparentShadowlessNonActivatingFloating() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        let panel = controller.panel

        XCTAssertTrue(panel.styleMask.contains(.borderless), "Panel must be borderless")
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel), "Panel must be non-activating")
        XCTAssertTrue(panel.isFloatingPanel, "Panel must be a floating NSPanel")
        XCTAssertEqual(panel.level, .floating, "Panel window level must be .floating")
        XCTAssertFalse(panel.isOpaque, "Panel must be non-opaque so desktop wallpaper shows through gaps")
        XCTAssertEqual(panel.backgroundColor, .clear, "Panel backgroundColor must be .clear")
        XCTAssertFalse(panel.hasShadow, "Window-level shadow must be disabled; cards render their own shadows")
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded, "Panel must set becomesKeyOnlyIfNeeded = true")
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces), "Panel must join all Spaces")
        XCTAssertTrue(
            panel.collectionBehavior.contains(.fullScreenAuxiliary),
            "Panel must appear over full-screen apps"
        )
        XCTAssertTrue(panel.collectionBehavior.contains(.stationary), "Panel must be stationary")
    }

    func testEdgePanelFrameUsesEightPointOuterInsetsOnBothEdges() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        // Simulate 25pt menu bar at top and 70pt Dock at bottom.
        let visibleFrame = NSRect(x: 0, y: 70, width: 1512, height: 887)
        let width: CGFloat = 340

        let rightOpen = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            width: width,
            open: true
        )
        XCTAssertEqual(rightOpen.width, width, accuracy: 0.01)
        XCTAssertEqual(
            visibleFrame.maxX - rightOpen.maxX,
            8,
            accuracy: 0.01,
            "Right-anchored panel must have 8pt inset from right edge"
        )
        XCTAssertEqual(
            rightOpen.minY - visibleFrame.minY,
            8,
            accuracy: 0.01,
            "Panel must have 8pt inset from bottom of visibleFrame"
        )
        XCTAssertEqual(
            visibleFrame.maxY - rightOpen.maxY,
            8,
            accuracy: 0.01,
            "Panel must have 8pt inset below menu bar"
        )

        let leftOpen = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .left,
            width: width,
            open: true
        )
        XCTAssertEqual(
            leftOpen.minX - visibleFrame.minX,
            8,
            accuracy: 0.01,
            "Left-anchored panel must have 8pt inset from left edge"
        )
        XCTAssertEqual(leftOpen.height, visibleFrame.height - 16, accuracy: 0.01)

        let rightClosed = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            width: width,
            open: false
        )
        XCTAssertGreaterThan(rightClosed.minX, screenFrame.maxX, "Closed right panel starts offscreen")

        let leftClosed = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .left,
            width: width,
            open: false
        )
        XCTAssertLessThan(leftClosed.maxX, screenFrame.minX, "Closed left panel starts offscreen")
    }

    func testEdgePanelDoesNotBecomeKeyOnShowUntilTextInputFocused() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        let panel = controller.panel

        XCTAssertFalse(panel.canBecomeKey, "Panel must not allow becoming key before text input focus")
        XCTAssertFalse(panel.canBecomeMain, "Panel must never become main window")

        controller.showSidebar(reduceMotionOverride: true)
        XCTAssertTrue(store.isSidebarVisible)
        XCTAssertFalse(
            panel.canBecomeKey,
            "Showing EdgeSidebar must not enable key-window eligibility until text input is focused"
        )
        XCTAssertFalse(panel.isKeyWindow, "Showing EdgeSidebar must never steal key focus")
        XCTAssertEqual(
            controller.lastTransitionStyle,
            .crossfade(duration: 0.15),
            "Reduce Motion show must use 150ms crossfade"
        )

        // Focus a text input -> panel becomes eligible for key focus.
        controller.beginTextInputFocus()
        XCTAssertTrue(panel.canBecomeKey, "Panel must allow key focus while text input is active")

        // Ending text input focus revokes key eligibility.
        controller.endTextInputFocus()
        XCTAssertFalse(panel.canBecomeKey, "Ending text input focus must revoke key-window eligibility")

        // Verify hit-test classification distinguishes editable text controls from buttons/containers.
        let editableField = NSTextField(string: "")
        editableField.isEditable = true
        let labelField = NSTextField(labelWithString: "Title")
        let button = NSButton(title: "Click", target: nil, action: nil)
        let textView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))

        XCTAssertTrue(
            EdgeSidebarPanel.viewRequiresTextInputKeyWindow(editableField),
            "Editable NSTextField must require key window for typing"
        )
        XCTAssertTrue(
            EdgeSidebarPanel.viewRequiresTextInputKeyWindow(textView),
            "DualModeNSTextView must require key window for note editing"
        )
        XCTAssertFalse(
            EdgeSidebarPanel.viewRequiresTextInputKeyWindow(labelField),
            "Non-editable label NSTextField must not trigger key window"
        )
        XCTAssertFalse(
            EdgeSidebarPanel.viewRequiresTextInputKeyWindow(button),
            "NSButton click must not steal key focus"
        )
        XCTAssertFalse(
            EdgeSidebarPanel.viewRequiresTextInputKeyWindow(NSView()),
            "Plain container NSView click must not steal key focus"
        )

        controller.hideSidebar(reduceMotionOverride: false)
        XCTAssertEqual(
            controller.lastTransitionStyle,
            .spring(response: 0.35, damping: 0.88),
            "Standard hide must use response 0.35, damping 0.88 spring"
        )
    }

    func testCollapsibleSearchTogglesFocusAndClearsQueryOnDismiss() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.showSidebar(reduceMotionOverride: true)

        XCTAssertFalse(
            store.isSearchVisible,
            "Search field must be collapsed by default rather than permanently visible"
        )
        XCTAssertFalse(controller.panel.canBecomeKey, "Panel must stay non-key while search is collapsed")

        // Clicking magnifyingglass or pressing ⌘F reveals and focuses the collapsible search field.
        store.toggleSearch()
        XCTAssertTrue(store.isSearchVisible, "Toggling search must reveal collapsible search field")
        XCTAssertTrue(store.isSearchFocusedRequested, "Revealing search must request field focus")
        XCTAssertTrue(
            controller.panel.canBecomeKey,
            "Revealing search must allow the panel to become key for typing"
        )

        store.setSearchQuery("invoice")
        XCTAssertEqual(store.snapshot.searchQuery, "invoice")

        // Toggling search off collapses it, clears query, and revokes key focus.
        store.toggleSearch()
        XCTAssertFalse(store.isSearchVisible, "Second toggle must collapse search field")
        XCTAssertEqual(store.snapshot.searchQuery, "", "Collapsing search must clear active query")
        XCTAssertFalse(
            controller.panel.canBecomeKey,
            "Collapsing search must revoke key-window eligibility"
        )
    }

    func testInterfaceLocaleSwitchesBetweenPersianAndEnglishFromSettings() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(store.snapshot.settings.uiLocale, .fa, "Default locale must start as Persian (fa)")
        XCTAssertEqual(store.uiLayoutDirection, .rightToLeft, "Persian locale must use RTL layout direction")

        store.setInterfaceLocale(.en)
        XCTAssertEqual(store.snapshot.settings.uiLocale, .en, "Switching to English must update uiLocale")
        XCTAssertEqual(
            store.snapshot.settings.calendarKind,
            .gregorian,
            "Switching to English must default calendarKind to Gregorian"
        )
        XCTAssertEqual(
            store.snapshot.settings.numeralKind,
            .latin,
            "Switching to English must default numeralKind to Latin"
        )
        XCTAssertEqual(store.uiLayoutDirection, .leftToRight, "English locale must use LTR layout direction")
        XCTAssertEqual(store.snapshot.strings.appName, "KenarNevis", "English strings must load after switch")

        store.setInterfaceLocale(.fa)
        XCTAssertEqual(store.snapshot.settings.uiLocale, .fa, "Switching back to Persian must update uiLocale")
        XCTAssertEqual(
            store.snapshot.settings.calendarKind,
            .jalali,
            "Switching back to Persian must restore Jalali calendarKind"
        )
        XCTAssertEqual(
            store.snapshot.settings.numeralKind,
            .persian,
            "Switching back to Persian must restore Persian numeralKind"
        )
        XCTAssertEqual(store.uiLayoutDirection, .rightToLeft, "Persian locale must restore RTL layout direction")
        XCTAssertEqual(store.snapshot.strings.appName, "کنارنویس", "Persian strings must reload after switch")
    }

    func testHeaderCardSpecHasStrictTwoButtonsAndFiftyTwoPointHeight() {
        XCTAssertEqual(EdgeSidebarHeaderCard.trailingButtonSymbols, ["magnifyingglass", "plus"])
        XCTAssertEqual(EdgeSidebarHeaderCard.capsuleHeight, 52)
        XCTAssertEqual(EdgeSidebarHeaderCard.buttonDiameter, 32)
        XCTAssertGreaterThanOrEqual(EdgeSidebarHeaderCard.buttonDiameter, 28)
    }
}
