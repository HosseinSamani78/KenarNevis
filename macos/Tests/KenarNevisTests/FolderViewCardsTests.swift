import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class FolderViewCardsTests: XCTestCase {
    func testSquareCappedCardHeightClampsShortAndLongNotesAndReflowsOnResize() {
        XCTAssertEqual(NoteCardLayoutMetrics.minHeight, 44, accuracy: 0.01)
        XCTAssertEqual(NoteCardLayoutMetrics.innerPadding, 14, accuracy: 0.01)
        XCTAssertEqual(NoteCardLayoutMetrics.bottomFadeHeight, 32, accuracy: 0.01)
        XCTAssertEqual(KenarChromeMetrics.noteCardCornerRadius, 16, accuracy: 0.01)
        XCTAssertEqual(KenarChromeMetrics.cardGap, 10, accuracy: 0.01)

        // Empty note clamps to minHeight (44pt).
        let emptyResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 0,
            cardWidth: 280
        )
        XCTAssertEqual(emptyResult.cardHeight, 44, accuracy: 0.01, "Empty note must clamp to 44pt minHeight")
        XCTAssertFalse(emptyResult.isOverflowing, "Empty note must not overflow")

        // One-line short note shrinks tightly to content + vertical padding (20 + 28 = 48pt).
        let shortResult = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: 20,
            cardWidth: 280
        )
        XCTAssertEqual(shortResult.cardHeight, 48, accuracy: 0.01, "Short note must shrink to content + 28pt padding")
        XCTAssertFalse(shortResult.isOverflowing, "Short note must not overflow")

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
        // width (square-capped at 280) and fits without overflow at 420pt width (340 + 28 = 368).
        let narrow = NoteCardLayoutMetrics.resolve(intrinsicContentHeight: 340, cardWidth: 280)
        XCTAssertEqual(narrow.cardHeight, 280, accuracy: 1.0, "At 280pt width, 340pt content must cap at 280pt")
        XCTAssertTrue(narrow.isOverflowing, "At 280pt width, 340pt content must overflow")

        let wide = NoteCardLayoutMetrics.resolve(intrinsicContentHeight: 340, cardWidth: 420)
        XCTAssertEqual(wide.cardHeight, 368, accuracy: 0.01, "At 420pt width, 340pt content must reflow to 368pt")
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
        XCTAssertEqual(KenarTypographyMetrics.settingsCaptionFontSize, 11.5, accuracy: 0.01)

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
}
