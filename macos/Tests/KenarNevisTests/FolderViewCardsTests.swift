import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class FolderViewCardsTests: XCTestCase {
    func testSquareCappedCardHeightClampsShortAndLongNotesAndReflowsOnResize() {
        XCTAssertEqual(NoteCardLayoutMetrics.minHeight, 76, accuracy: 0.01)
        XCTAssertEqual(NoteCardLayoutMetrics.innerPadding, 16, accuracy: 0.01)
        XCTAssertEqual(NoteCardLayoutMetrics.bottomFadeHeight, 28, accuracy: 0.01)
        XCTAssertEqual(KenarChromeMetrics.noteCardCornerRadius, 16, accuracy: 0.01)
        XCTAssertEqual(KenarChromeMetrics.cardGap, 8, accuracy: 0.01)

        // Empty note clamps to minHeight (76pt, reserving top padding, one line, and dedicated 32pt footer).
        let emptyResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 0,
            cardWidth: 280
        )
        XCTAssertEqual(emptyResult.cardHeight, 76, accuracy: 0.01, "Empty note must clamp to 76pt minHeight")
        XCTAssertFalse(emptyResult.isOverflowing, "Empty note must not overflow")

        // One-line short note clamps safely to 76pt so title descenders never clip and footer never overlaps.
        let shortResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 20,
            cardWidth: 280
        )
        XCTAssertEqual(shortResult.cardHeight, 76, accuracy: 0.01, "Short 1-line note must clamp to 76pt minHeight")
        XCTAssertFalse(shortResult.isOverflowing, "Short note must not overflow")

        // Medium multi-line note grows to exact content + 48pt vertical chrome (12 top + 4 gap + 32 footer).
        let mediumResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 80,
            cardWidth: 280
        )
        XCTAssertEqual(mediumResult.cardHeight, 128, accuracy: 0.01, "Medium note must fit content + 48pt vertical chrome")
        XCTAssertFalse(mediumResult.isOverflowing, "Medium note must not overflow")

        // Long note exceeding cardWidth caps at exact square (height == width ±1pt) and overflows.
        let longResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 600,
            cardWidth: 280
        )
        XCTAssertEqual(longResult.cardHeight, 280, accuracy: 1.0, "Long note must cap at square (height == width)")
        XCTAssertTrue(longResult.isOverflowing, "Long note exceeding cardWidth must report overflow")

        // Typing even more text never grows the card past square.
        let longerResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 950,
            cardWidth: 280
        )
        XCTAssertEqual(longerResult.cardHeight, 280, accuracy: 1.0, "Additional typing must not grow card past square")
        XCTAssertTrue(longerResult.isOverflowing, "Additional typing must keep overflow true")

        // Widening the panel reflows card height live: a 340pt content height overflows at 280pt
        // width (square-capped at 280) and fits without overflow at 420pt width (340 + 48 = 388).
        let narrow = NoteCardLayoutMetrics.resolve(intrinsicContentHeight: 340, cardWidth: 280)
        XCTAssertEqual(narrow.cardHeight, 280, accuracy: 1.0, "At 280pt width, 340pt content must cap at 280pt")
        XCTAssertTrue(narrow.isOverflowing, "At 280pt width, 340pt content must overflow")

        let wide = NoteCardLayoutMetrics.resolve(intrinsicContentHeight: 340, cardWidth: 420)
        XCTAssertEqual(wide.cardHeight, 388, accuracy: 0.01, "At 420pt width, 340pt content must reflow to 388pt")
        XCTAssertFalse(wide.isOverflowing, "At 420pt width, 340pt content must no longer overflow")
    }

    func testEightTintPaletteProvidesSurfaceTintsAndLightDarkTitleColors() {
        let expectedTints: [AccentTint] = [
            .none, .blue, .pink, .green, .yellow, .purple, .orange, .gray,
        ]
        XCTAssertEqual(KenarPalette.allTints.map(\.tint), expectedTints)

        // Untinted light-mode title must be navy (blue channel clearly exceeds red channel).
        let lightUntintedTitle = KenarPalette.titleNSColor(for: .none, isDarkMode: false)
            .usingColorSpace(.sRGB)
        XCTAssertNotNil(lightUntintedTitle)
        if let navy = lightUntintedTitle {
            XCTAssertGreaterThan(
                navy.blueComponent,
                navy.redComponent + 0.15,
                "Untinted light-mode card title must be navy"
            )
        }

        // Colored tints must use 12–18% surface tint opacity and distinct title colors.
        for tint in expectedTints where tint != .none {
            let restingOpacity = KenarPalette.surfaceTintOpacity(for: tint, isFocused: false, isDarkMode: false)
            let focusedOpacity = KenarPalette.surfaceTintOpacity(for: tint, isFocused: true, isDarkMode: false)
            XCTAssertGreaterThanOrEqual(restingOpacity, 0.12, "Resting tint \(tint) must be >= 12%")
            XCTAssertLessThanOrEqual(restingOpacity, 0.18, "Resting tint \(tint) must be <= 18%")
            XCTAssertGreaterThanOrEqual(focusedOpacity, 0.12, "Focused tint \(tint) must be >= 12%")
            XCTAssertLessThanOrEqual(focusedOpacity, 0.18, "Focused tint \(tint) must be <= 18%")

            let lightTitle = KenarPalette.titleNSColor(for: tint, isDarkMode: false)
            let darkTitle = KenarPalette.titleNSColor(for: tint, isDarkMode: true)
            XCTAssertNotEqual(
                lightTitle.usingColorSpace(.sRGB),
                darkTitle.usingColorSpace(.sRGB),
                "Tint \(tint) must provide distinct light and dark title colors"
            )
        }
    }

    func testTypographyMetricsAndFirstLineTitleTintingInDualModeStyler() throws {
        XCTAssertEqual(KenarTypographyMetrics.defaultBodyFontSize, 14.5, accuracy: 0.01)
        XCTAssertEqual(KenarTypographyMetrics.cardTitleFontSize, 16.0, accuracy: 0.01)
        XCTAssertEqual(KenarTypographyMetrics.paragraphSpacing, 6.0, accuracy: 0.01)
        XCTAssertEqual(KenarTypographyMetrics.settingsBodyFontSize, 13.0, accuracy: 0.01)
        XCTAssertEqual(KenarTypographyMetrics.settingsCaptionFontSize, 12.0, accuracy: 0.01)

        let textView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 280))
        textView.string = "Hello!\nThis is the body paragraph."
        let defaultPairing = FontPairing(
            persianFamily: "Vazirmatn",
            latinFamily: "SF Pro Text",
            fontSize: 14.5,
            lineSpacing: 5.5,
            writingDirection: .auto
        )

        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .rendered,
            pairing: defaultPairing,
            blockOverride: nil,
            effectiveDirection: .leftToRight,
            tint: .blue,
            isDarkMode: false
        )

        let storage = try XCTUnwrap(textView.textStorage)
        let titleFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(
            titleFont.pointSize,
            16.0,
            accuracy: 0.1,
            "First-line card title must be 16pt at default 14.5pt body size"
        )

        let titleColor = try XCTUnwrap(
            storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        )
        let expectedBlue = KenarPalette.titleNSColor(for: .blue, isDarkMode: false)
        XCTAssertEqual(
            titleColor.usingColorSpace(.sRGB),
            expectedBlue.usingColorSpace(.sRGB),
            "First-line card title must take the note's tint color"
        )

        let bodyIndex = ("Hello!\n" as NSString).length
        let bodyFont = try XCTUnwrap(
            storage.attribute(.font, at: bodyIndex, effectiveRange: nil) as? NSFont
        )
        XCTAssertEqual(bodyFont.pointSize, 14.5, accuracy: 0.1, "Body text must default to 14.5pt")

        let bodyPara = try XCTUnwrap(
            storage.attribute(.paragraphStyle, at: bodyIndex, effectiveRange: nil) as? NSParagraphStyle
        )
        XCTAssertEqual(
            bodyPara.paragraphSpacing,
            6.0,
            accuracy: 0.01,
            "Body paragraph spacing must be 6pt"
        )

        // Inline **bold** on the first line must preserve the 16pt title size.
        textView.string = "**Bold Title**\nBody text"
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .rendered,
            pairing: defaultPairing,
            blockOverride: nil,
            effectiveDirection: .leftToRight,
            tint: .pink,
            isDarkMode: false
        )
        let boldTitleFont = try XCTUnwrap(
            storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        )
        XCTAssertEqual(
            boldTitleFont.pointSize,
            16.0,
            accuracy: 0.1,
            "Inline bold on the first line must keep the 16pt title font size"
        )
    }

    func testNonCapturingScrollViewOnlyCapturesScrollWhenEnabled() {
        let scrollView = NonCapturingScrollView()
        XCTAssertFalse(
            scrollView.isInternalScrollEnabled,
            "Card scroll view must not capture scroll events by default when unfocused"
        )
        scrollView.isInternalScrollEnabled = true
        XCTAssertTrue(scrollView.isInternalScrollEnabled)
    }

    func testDualModeTextViewMeasuresMultiLineNotesAndAppliesPinExclusionWithoutCollapse() {
        let pairing = FontPairing(
            persianFamily: "Dastkhat",
            latinFamily: "Dastkhat",
            fontSize: 14.5,
            lineSpacing: 5.5,
            writingDirection: .auto
        )
        var measuredLTR: CGFloat = 0
        let ltrView = DualModeTextView(
            markdown: "Daily Tasks\n- [x] Ship release notes\n- [ ] Review RTL card spacing\n- [ ] Check empty state",
            editMode: .rendered,
            globalPairing: pairing,
            blockOverride: nil,
            effectiveDirection: .leftToRight,
            tint: .green,
            isDarkMode: false,
            isBlockFocused: false,
            isOverflowing: false,
            availableWidth: 268,
            pinExclusionCorner: .topRight,
            onIntrinsicHeightChanged: { measuredLTR = $0 },
            onFocusAcquired: {},
            onMarkdownChanged: { _ in },
            onToggleChecklistLine: { _ in }
        )
        let ltrCoordinator = ltrView.makeCoordinator()
        let ltrTextView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 268, height: 28))
        _ = ltrTextView.layoutManager
        ltrTextView.textContainer?.widthTracksTextView = false
        ltrTextView.textContainer?.lineFragmentPadding = 0
        DualModeMarkdownStyler.applyStyling(
            to: ltrTextView,
            markdown: ltrView.markdown,
            mode: .rendered,
            pairing: pairing,
            blockOverride: nil,
            effectiveDirection: .leftToRight,
            tint: .green,
            isDarkMode: false
        )
        ltrCoordinator.reportIntrinsicHeight(for: ltrTextView, width: 268, async: false)

        XCTAssertGreaterThan(
            measuredLTR,
            80,
            "Multi-line checklist note must measure full intrinsic height instead of collapsing to single-line strip"
        )
        XCTAssertEqual(
            ltrTextView.textContainer?.exclusionPaths.count,
            1,
            "LTR card must install a top-right pin exclusion path so title text never overlaps the pin"
        )
        if let exBounds = ltrTextView.textContainer?.exclusionPaths.first?.bounds {
            XCTAssertGreaterThan(exBounds.minX, 200, "LTR pin exclusion path must sit at top-right")
        }

        let rtlView = DualModeTextView(
            markdown: "کارهای امروز\n- [x] بررسی فاصله‌گذاری",
            editMode: .rendered,
            globalPairing: pairing,
            blockOverride: nil,
            effectiveDirection: .rightToLeft,
            tint: .yellow,
            isDarkMode: true,
            isBlockFocused: false,
            isOverflowing: false,
            availableWidth: 268,
            pinExclusionCorner: .topLeft,
            onIntrinsicHeightChanged: { _ in },
            onFocusAcquired: {},
            onMarkdownChanged: { _ in },
            onToggleChecklistLine: { _ in }
        )
        let rtlCoordinator = rtlView.makeCoordinator()
        let rtlTextView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 268, height: 28))
        _ = rtlTextView.layoutManager
        rtlTextView.textContainer?.widthTracksTextView = false
        rtlCoordinator.syncTextContainerGeometry(for: rtlTextView, width: 268, pinCorner: .topLeft)
        if let exBounds = rtlTextView.textContainer?.exclusionPaths.first?.bounds {
            XCTAssertEqual(exBounds.minX, 0, accuracy: 0.01, "RTL pin exclusion path must sit at top-left")
        } else {
            XCTFail("RTL card must install a top-left pin exclusion path")
        }

        // Verify first-line direction resolution keeps English LTR notes pinned on visual top-right
        // even when displayed inside a Persian RTL interface.
        XCTAssertFalse(
            NoteBlockCardView.resolveFirstLineIsRTL(
                markdown: "Occaecat labore irure dolore adipisicing.",
                explicitDirection: .auto,
                fallbackDirection: .rightToLeft
            ),
            "English first line must resolve as LTR so pin stays on visual top-right and never overlaps 'Occaecat'"
        )
        XCTAssertTrue(
            NoteBlockCardView.resolveFirstLineIsRTL(
                markdown: "# به کنارنویس خوش آمدید\nEnglish second line",
                explicitDirection: .auto,
                fallbackDirection: .leftToRight
            ),
            "Persian first line must resolve as RTL so pin stays on visual top-left"
        )
        XCTAssertTrue(
            NoteBlockCardView.resolveFirstLineIsRTL(
                markdown: "English line",
                explicitDirection: .rightToLeft,
                fallbackDirection: .leftToRight
            ),
            "Explicit RTL override must take precedence over first-line detection"
        )

        // Verify native menu builder propagates RTL/LTR recursively to all nested submenus.
        let rtlMenu = KenarNativeMenuBuilder.buildMenu(
            items: [
                .action(title: "سنجاق", handler: {}),
                .submenu(
                    title: "رنگ کارت",
                    items: [.action(title: "آبی", isChecked: true, handler: {})]
                ),
            ],
            layoutDirection: .rightToLeft
        )
        XCTAssertEqual(rtlMenu.userInterfaceLayoutDirection, .rightToLeft, "Root menu must be RTL in Persian locale")
        XCTAssertEqual(
            rtlMenu.items[1].submenu?.userInterfaceLayoutDirection,
            .rightToLeft,
            "Nested submenus must inherit RTL userInterfaceLayoutDirection"
        )

        let ltrMenu = KenarNativeMenuBuilder.buildMenu(
            items: [
                .submenu(
                    title: "Tint",
                    items: [.action(title: "Blue", handler: {})]
                ),
            ],
            layoutDirection: .leftToRight
        )
        XCTAssertEqual(ltrMenu.userInterfaceLayoutDirection, .leftToRight, "Root menu must be LTR in English locale")
        XCTAssertEqual(
            ltrMenu.items[0].submenu?.userInterfaceLayoutDirection,
            .leftToRight,
            "Nested submenus must inherit LTR userInterfaceLayoutDirection"
        )
    }
}
