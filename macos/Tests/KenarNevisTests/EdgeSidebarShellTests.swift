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

    func testOpenBarCapsuleDimensionsPlacementAndFractionalClamping() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = NSRect(x: 0, y: 70, width: 1512, height: 887)
        let rightPanel = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            width: 300,
            open: true
        )

        // Open on right edge: 6x56 capsule sits 6pt outside panel's inner (left) edge.
        let rightOpenCapsule = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            panelFrame: rightPanel,
            isSidebarOpen: true,
            verticalOffsetFraction: 0.5
        )
        XCTAssertEqual(rightOpenCapsule.width, 6, accuracy: 0.01, "OpenBar capsule width must be 6pt")
        XCTAssertEqual(rightOpenCapsule.height, 56, accuracy: 0.01, "OpenBar capsule height must be 56pt")
        XCTAssertEqual(
            rightPanel.minX - rightOpenCapsule.maxX,
            6,
            accuracy: 0.01,
            "Open right-edge OpenBar must sit 6pt outside the panel's inner edge"
        )
        XCTAssertEqual(
            rightOpenCapsule.midY,
            rightPanel.midY,
            accuracy: 0.5,
            "Vertical offset 0.5 must center the capsule along the panel"
        )

        // Collapsed on right edge: capsule sits 2pt from the right screen edge.
        let rightCollapsedCapsule = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            panelFrame: nil,
            isSidebarOpen: false,
            verticalOffsetFraction: 0.5
        )
        XCTAssertEqual(
            screenFrame.maxX - rightCollapsedCapsule.maxX,
            2,
            accuracy: 0.01,
            "Collapsed right-edge OpenBar must sit 2pt from the screen edge"
        )

        // Left edge mirrors completely: 6pt outside right (inner) edge when open, 2pt from left edge when collapsed.
        let leftPanel = EdgePanelController.computeFrame(
            for: visibleFrame,
            screenFrame: screenFrame,
            side: .left,
            width: 300,
            open: true
        )
        let leftOpenCapsule = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .left,
            panelFrame: leftPanel,
            isSidebarOpen: true,
            verticalOffsetFraction: 0.25
        )
        XCTAssertEqual(
            leftOpenCapsule.minX - leftPanel.maxX,
            6,
            accuracy: 0.01,
            "Open left-edge OpenBar must sit 6pt outside the panel's inner edge"
        )
        let leftCollapsedCapsule = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .left,
            panelFrame: nil,
            isSidebarOpen: false,
            verticalOffsetFraction: 0.25
        )
        XCTAssertEqual(
            leftCollapsedCapsule.minX - screenFrame.minX,
            2,
            accuracy: 0.01,
            "Collapsed left-edge OpenBar must sit 2pt from the screen edge"
        )

        // Out-of-bounds fractions clamp cleanly alongside the cards and round-trip across resolution changes.
        let topClamped = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            panelFrame: rightPanel,
            isSidebarOpen: true,
            verticalOffsetFraction: 1.5
        )
        XCTAssertLessThanOrEqual(
            topClamped.maxY,
            rightPanel.maxY,
            "Vertical offset above 1.0 must clamp capsule top within panel cards"
        )
        let bottomClamped = OpenBarController.computeCapsuleFrame(
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            side: .right,
            panelFrame: rightPanel,
            isSidebarOpen: true,
            verticalOffsetFraction: -0.4
        )
        XCTAssertGreaterThanOrEqual(
            bottomClamped.minY,
            rightPanel.minY,
            "Vertical offset below 0.0 must clamp capsule bottom within panel cards"
        )

        let roundTrippedFraction = OpenBarController.verticalOffsetFraction(
            forCapsuleMinY: leftOpenCapsule.minY,
            panelFrame: leftPanel
        )
        XCTAssertEqual(
            roundTrippedFraction,
            0.25,
            accuracy: 0.001,
            "Fractional vertical offset must round-trip cleanly from capsule minY"
        )
    }

    func testOpenBarGestureDisambiguatesClickVerticalDragAndHorizontalResize() {
        // Movement < 4pt acts as a click toggle.
        var clickMachine = OpenBarGestureStateMachine()
        clickMachine.begin(at: NSPoint(x: 100, y: 400))
        XCTAssertEqual(
            clickMachine.drag(to: NSPoint(x: 102, y: 401)),
            .pending,
            "Movement under 4pt must stay pending before mouseUp"
        )
        XCTAssertEqual(
            clickMachine.end(at: NSPoint(x: 102, y: 401)),
            .click,
            "Releasing under 4pt movement must disambiguate as a click toggle"
        )

        // Movement >= 6pt predominantly vertical locks to vertical reposition.
        var verticalMachine = OpenBarGestureStateMachine()
        verticalMachine.begin(at: NSPoint(x: 100, y: 400))
        XCTAssertEqual(
            verticalMachine.drag(to: NSPoint(x: 101, y: 403)),
            .pending,
            "Movement under 6pt must not lock drag axis yet"
        )
        XCTAssertEqual(
            verticalMachine.drag(to: NSPoint(x: 102, y: 408)),
            .verticalDrag(deltaY: 8),
            "Predominantly vertical movement >= 6pt must emit verticalDrag"
        )
        XCTAssertEqual(
            verticalMachine.lockedAxis,
            .vertical,
            "Axis must lock to .vertical after 6pt vertical motion"
        )
        // Subsequent horizontal motion stays locked to vertical.
        XCTAssertEqual(
            verticalMachine.drag(to: NSPoint(x: 150, y: 420)),
            .verticalDrag(deltaY: 20),
            "Locked vertical drag must ignore subsequent horizontal drift"
        )
        XCTAssertEqual(
            verticalMachine.end(at: NSPoint(x: 150, y: 420)),
            .verticalDragEnded(totalDeltaY: 20),
            "Ending a locked vertical drag must report total vertical delta"
        )

        // Movement >= 6pt predominantly horizontal locks to horizontal resize.
        var horizontalMachine = OpenBarGestureStateMachine()
        horizontalMachine.begin(at: NSPoint(x: 100, y: 400))
        XCTAssertEqual(
            horizontalMachine.drag(to: NSPoint(x: 92, y: 402)),
            .horizontalDrag(deltaX: -8),
            "Predominantly horizontal movement >= 6pt must emit horizontalDrag"
        )
        XCTAssertEqual(
            horizontalMachine.lockedAxis,
            .horizontal,
            "Axis must lock to .horizontal after 6pt horizontal motion"
        )
        XCTAssertEqual(
            horizontalMachine.drag(to: NSPoint(x: 60, y: 450)),
            .horizontalDrag(deltaX: -40),
            "Locked horizontal drag must ignore subsequent vertical drift"
        )
        XCTAssertEqual(
            horizontalMachine.end(at: NSPoint(x: 60, y: 450)),
            .horizontalDragEnded(totalDeltaX: -40),
            "Ending a locked horizontal drag must report total horizontal delta"
        )

        // Movement between 4pt and 6pt does not accidentally toggle or lock.
        var deadZoneMachine = OpenBarGestureStateMachine()
        deadZoneMachine.begin(at: NSPoint(x: 100, y: 400))
        XCTAssertEqual(
            deadZoneMachine.drag(to: NSPoint(x: 104.5, y: 400)),
            .pending,
            "Movement in 4pt..6pt dead zone must remain pending"
        )
        XCTAssertEqual(
            deadZoneMachine.end(at: NSPoint(x: 104.5, y: 400)),
            .cancelled,
            "Releasing in 4pt..6pt dead zone must cancel without toggling"
        )
    }

    func testOpenBarHasAccessibilityLabelAndStaysVisibleWhenSidebarIsOpen() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        XCTAssertFalse(
            controller.openBarAccessibilityLabel.isEmpty,
            "OpenBar must expose a non-empty accessibilityLabel"
        )
        controller.showSidebar(reduceMotionOverride: true)
        XCTAssertTrue(
            controller.isOpenBarVisible,
            "OpenBar must remain visible outside the panel's inner edge while the sidebar is open"
        )
    }

    func testSidebarWidthClampingResizeDirectionAndPerDisplayPersistenceAcrossRelaunch() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let laptopVisible = NSRect(x: 0, y: 70, width: 1440, height: 830) // 50% = 720
        let ultrawideVisible = NSRect(x: 0, y: 0, width: 2560, height: 1415) // 50% = 1280

        // First launch defaults to 300pt on any display.
        XCTAssertEqual(
            EdgePanelController.resolvedSidebarWidth(
                settings: store.snapshot.settings,
                displayId: "display-laptop",
                visibleFrame: laptopVisible
            ),
            300,
            accuracy: 0.01,
            "First launch sidebar width must default to 300pt"
        )

        // Clamping enforces 220pt minimum and 50% visibleFrame.width maximum.
        XCTAssertEqual(
            EdgePanelController.clampedSidebarWidth(120, visibleFrame: laptopVisible),
            220,
            accuracy: 0.01,
            "Width below 220pt must clamp to 220pt"
        )
        XCTAssertEqual(
            EdgePanelController.clampedSidebarWidth(900, visibleFrame: laptopVisible),
            720,
            accuracy: 0.01,
            "Width above 50% of visibleFrame.width must clamp to 50%"
        )

        // Right-edge drag left (negative deltaX) widens; left-edge drag right (positive deltaX) widens.
        XCTAssertEqual(
            EdgePanelController.resizedSidebarWidth(
                startWidth: 300,
                horizontalDelta: -80,
                side: .right,
                visibleFrame: laptopVisible
            ),
            380,
            accuracy: 0.01,
            "Dragging inner edge or OpenBar left on a right-anchored panel must widen it"
        )
        XCTAssertEqual(
            EdgePanelController.resizedSidebarWidth(
                startWidth: 300,
                horizontalDelta: 60,
                side: .left,
                visibleFrame: laptopVisible
            ),
            360,
            accuracy: 0.01,
            "Dragging inner edge or OpenBar right on a left-anchored panel must widen it"
        )

        // Persist distinct widths per display and verify across store/engine relaunch.
        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        controller.persistSidebarWidth(340, forDisplayId: "display-laptop", visibleFrame: laptopVisible)
        controller.persistSidebarWidth(520, forDisplayId: "display-ultrawide", visibleFrame: ultrawideVisible)

        let configPath = root.appendingPathComponent("config", isDirectory: true).path
        let vaultPath = root.appendingPathComponent("vault", isDirectory: true).path
        let relaunchedStore = try WorkspaceStore(
            configDir: configPath,
            vaultOverride: vaultPath,
            seedIfEmpty: false
        )

        XCTAssertEqual(
            EdgePanelController.resolvedSidebarWidth(
                settings: relaunchedStore.snapshot.settings,
                displayId: "display-laptop",
                visibleFrame: laptopVisible
            ),
            340,
            accuracy: 0.01,
            "Laptop display width must persist across relaunch"
        )
        XCTAssertEqual(
            EdgePanelController.resolvedSidebarWidth(
                settings: relaunchedStore.snapshot.settings,
                displayId: "display-ultrawide",
                visibleFrame: ultrawideVisible
            ),
            520,
            accuracy: 0.01,
            "Ultrawide display width must persist independently across relaunch"
        )
        XCTAssertEqual(
            EdgePanelController.resolvedSidebarWidth(
                settings: relaunchedStore.snapshot.settings,
                displayId: "display-unvisited",
                visibleFrame: laptopVisible
            ),
            300,
            accuracy: 0.01,
            "Unvisited display must still start at 300pt default after resizing other displays"
        )
    }

    func testEdgeHoverRevealOpensAfterThreeHundredMillisecondsWithoutStealingFocus() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertTrue(
            store.snapshot.settings.edgeHoverReveal,
            "Edge-hover reveal must be enabled by default per D3"
        )

        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let rightEdgePoint = NSPoint(x: 1511, y: 500)
        let centerPoint = NSPoint(x: 750, y: 500)

        // Pushing against anchor edge starts dwell timer; < 300ms must not reveal yet.
        let t0 = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 10.0,
            reduceMotionOverride: true
        )
        XCTAssertEqual(t0, .wait(remaining: 0.30), "Initial edge contact must start 300ms dwell timer")
        XCTAssertFalse(store.isSidebarVisible, "Sidebar must stay hidden at start of dwell")

        let t1 = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 10.20,
            reduceMotionOverride: true
        )
        if case .wait(let remaining) = t1 {
            XCTAssertEqual(remaining, 0.10, accuracy: 0.001, "Remaining dwell time must reflect elapsed 200ms")
        } else {
            XCTFail("Expected .wait before 300ms dwell completes, got \(t1)")
        }
        XCTAssertFalse(store.isSidebarVisible, "Sidebar must stay hidden before 300ms dwell completes")

        // Pulling away resets dwell timer.
        let away = controller.handlePointerActivity(
            mouseLocation: centerPoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 10.25,
            reduceMotionOverride: true
        )
        XCTAssertEqual(away, .none, "Leaving anchor edge must cancel pending dwell")

        // Re-entering and dwelling >= 300ms opens the panel without becoming key or stealing focus.
        _ = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 20.0,
            reduceMotionOverride: true
        )
        let revealAction = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 20.31,
            reduceMotionOverride: true
        )
        XCTAssertEqual(revealAction, .reveal, "Dwelling >= 300ms at anchor edge must trigger .reveal")
        XCTAssertTrue(store.isSidebarVisible, "Holding pointer >= 300ms at anchor edge must reveal sidebar")
        XCTAssertFalse(controller.panel.canBecomeKey, "Edge-hover reveal must not steal focus")
        XCTAssertFalse(controller.panel.isKeyWindow, "Edge-hover reveal must not activate panel as key window")

        // When disabled in Settings, edge-hover does not reveal.
        controller.hideSidebar(reduceMotionOverride: true)
        store.updateSettings { $0.edgeHoverReveal = false }
        _ = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 30.0,
            reduceMotionOverride: true
        )
        let disabledAction = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 31.0,
            reduceMotionOverride: true
        )
        XCTAssertEqual(disabledAction, .none, "Disabled edge-hover setting must suppress hover reveal")
        XCTAssertFalse(store.isSidebarVisible, "Sidebar must stay hidden when edge-hover reveal is disabled")
    }

    func testFileDragTowardAnchorEdgeRevealsCollapsedSidebar() throws {
        let (root, store) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        // Even if standard edge-hover reveal is turned off, dragging a file toward the edge reveals the panel.
        store.updateSettings { $0.edgeHoverReveal = false }
        let controller = EdgePanelController(store: store) {
            EdgeSidebarRootView(store: store)
        }
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)

        let action = controller.handlePointerActivity(
            mouseLocation: NSPoint(x: 1502, y: 500),
            screenFrame: screenFrame,
            isFileDragActive: true,
            now: 50.0,
            reduceMotionOverride: true
        )
        XCTAssertEqual(action, .reveal)
        XCTAssertTrue(
            store.isSidebarVisible,
            "Dragging a file toward the anchor screen edge must reveal the collapsed panel"
        )
        XCTAssertFalse(controller.panel.canBecomeKey, "File-drag reveal must not steal focus")
    }

    func testLaunchKeepsEdgeSidebarHiddenWithOpenBarAndMenuBarReadyUntilUserTrigger() throws {
        let (root, isolatedStore) = try makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordinator = AppCoordinator(storeFactory: { isolatedStore })
        defer {
            coordinator.panelController?.hideSidebar(reduceMotionOverride: true)
            coordinator.applicationWillTerminate(
                Notification(name: NSApplication.willTerminateNotification)
            )
        }

        coordinator.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )

        let store = try XCTUnwrap(coordinator.store, "Launch must initialize WorkspaceStore")
        let controller = try XCTUnwrap(
            coordinator.panelController,
            "Launch must initialize EdgePanelController"
        )

        func resetSidebar(before nextTrigger: String) {
            controller.hideSidebar(reduceMotionOverride: true)
            XCTAssertFalse(
                store.isSidebarVisible,
                "Sidebar must hide before testing \(nextTrigger)"
            )
        }

        XCTAssertFalse(
            store.isSidebarVisible,
            "Launching KenarNevis must keep EdgeSidebar hidden per Spec §7"
        )
        XCTAssertFalse(
            controller.panel.isVisible,
            "EdgeSidebar NSPanel must remain ordered out on launch until triggered"
        )
        XCTAssertTrue(
            controller.isOpenBarVisible,
            "OpenBar must be initialized and visible along the active screen edge on launch"
        )
        let statusItem = try XCTUnwrap(
            coordinator.statusItem,
            "Menu bar status item must be initialized on launch"
        )
        let statusButton = try XCTUnwrap(
            statusItem.button,
            "Menu bar status item button must be ready on launch"
        )
        XCTAssertEqual(
            coordinator.hotkeyRegistrar.registeredSpec,
            "opt+cmd+n",
            "Global shortcut ⌥⌘N must be registered on launch"
        )

        // 1. Menu bar toggle reveals EdgeSidebar.
        statusButton.performClick(nil)
        XCTAssertTrue(
            store.isSidebarVisible,
            "Clicking the menu bar item after launch must reveal EdgeSidebar"
        )
        XCTAssertTrue(
            controller.panel.isVisible,
            "EdgeSidebar panel must become visible when revealed via menu bar item"
        )
        resetSidebar(before: "OpenBar click trigger")

        // 2. OpenBar click reveals EdgeSidebar through the live OpenBar view's press action.
        let openBarView = try XCTUnwrap(
            NSApplication.shared.windows
                .filter { $0.isVisible && $0.frame.contains(controller.openBarCapsuleFrame) }
                .compactMap(\.contentView)
                .last(where: { $0.accessibilityLabel() == controller.openBarAccessibilityLabel }),
            "Visible OpenBar interaction view must be mounted at openBarCapsuleFrame on launch"
        )
        XCTAssertTrue(
            openBarView.accessibilityPerformPress(),
            "Pressing the live OpenBar view must handle the click action"
        )
        XCTAssertTrue(
            store.isSidebarVisible,
            "Clicking OpenBar after launch must reveal EdgeSidebar"
        )
        resetSidebar(before: "global hotkey trigger")

        // 3. Global hotkey ⌥⌘N reveals EdgeSidebar.
        coordinator.hotkeyRegistrar.triggerRegisteredHotkey()
        XCTAssertTrue(
            store.isSidebarVisible,
            "Triggering the registered ⌥⌘N global hotkey after launch must reveal EdgeSidebar"
        )
        resetSidebar(before: "edge-hover trigger")

        // 4. Screen-edge hover (>= 300ms) reveals EdgeSidebar.
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let rightEdgePoint = NSPoint(x: 1511, y: 500)
        _ = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 100.0,
            reduceMotionOverride: true
        )
        let hoverResult = controller.handlePointerActivity(
            mouseLocation: rightEdgePoint,
            screenFrame: screenFrame,
            isFileDragActive: false,
            now: 100.35,
            reduceMotionOverride: true
        )
        XCTAssertEqual(hoverResult, .reveal, "Edge hover dwell >= 300ms must trigger reveal")
        XCTAssertTrue(
            store.isSidebarVisible,
            "Edge hover after launch must reveal EdgeSidebar"
        )
        resetSidebar(before: "file-drag trigger")

        // 5. Dragging a file to the screen edge reveals EdgeSidebar.
        let dragResult = controller.handlePointerActivity(
            mouseLocation: NSPoint(x: 1502, y: 500),
            screenFrame: screenFrame,
            isFileDragActive: true,
            now: 110.0,
            reduceMotionOverride: true
        )
        XCTAssertEqual(dragResult, .reveal, "Dragging a file toward the anchor edge must trigger reveal")
        XCTAssertTrue(
            store.isSidebarVisible,
            "File drag toward screen edge after launch must reveal EdgeSidebar"
        )
    }
}
