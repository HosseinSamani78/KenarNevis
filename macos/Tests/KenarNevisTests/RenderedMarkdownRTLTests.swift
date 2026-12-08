import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class RenderedMarkdownRTLTests: XCTestCase {
    private let defaultPairing = FontPairing(
        persianFamily: "Vazirmatn",
        latinFamily: "SF Pro Text",
        fontSize: 14.5,
        lineSpacing: 5.5,
        writingDirection: .auto
    )

    private func makeTextView(
        markdown: String,
        mode: BlockEditMode = .rendered,
        effectiveDirection: WritingDirection = .rightToLeft,
        tint: AccentTint = .blue,
        isDarkMode: Bool = false,
        numeralKind: NumeralKind = .persian
    ) -> DualModeNSTextView {
        let textView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        textView.textContainer?.containerSize = NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            markdown: markdown,
            mode: mode,
            pairing: defaultPairing,
            blockOverride: nil,
            effectiveDirection: effectiveDirection,
            tint: tint,
            isDarkMode: isDarkMode,
            numeralKind: numeralKind
        )
        if let layoutManager = textView.layoutManager, let textContainer = textView.textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }
        return textView
    }

    func testRenderedModeEliminatesAllRawSyntaxAndHiddenFontHack() throws {
        let markdown = """
        ###### عنوان شش
        - [ ] خرید نان
        - [x] ارسال پیام
        * مورد اول
        + مورد دوم
        1. گام اول
        > نقل‌قول مهم
        متن **ضخیم** __پررنگ__ *کج* _مورب_ `کد` ==هایلایت== ~~خط‌خورده~~ [کنارنویس](https://kenarnevis.app)
        """
        let textView = makeTextView(markdown: markdown)
        let storage = try XCTUnwrap(textView.textStorage)
        let rendered = storage.string

        for forbidden in ["######", "- [ ]", "- [x]", "**", "__", "==", "~~", "](https://", "> ", "1. ", "* ", "+ "] {
            XCTAssertFalse(
                rendered.contains(forbidden),
                "Rendered text must never leak raw syntax token `\(forbidden)`"
            )
        }

        // Verify zero 0.1pt hidden-syntax font attributes remain anywhere in storage.
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let font = value as? NSFont {
                XCTAssertGreaterThanOrEqual(
                    font.pointSize,
                    10.0,
                    "Rendered storage must not use tiny hidden-syntax fonts at range \(range)"
                )
            }
        }
    }

    func testRTLMixedShortcutListItemStaysRTLWithBulletOnRightAndBidiIsolates() throws {
        let markdown = "- `⌘E` نمای خوانا"
        let textView = makeTextView(markdown: markdown, effectiveDirection: .leftToRight)
        let storage = try XCTUnwrap(textView.textStorage)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let textContainer = try XCTUnwrap(textView.textContainer)

        let para = try XCTUnwrap(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(
            para.baseWritingDirection,
            .rightToLeft,
            "Persian list item starting with Latin shortcut `⌘E` must stay RTL"
        )
        XCTAssertEqual(para.alignment, .right, "RTL list item must right-align")
        XCTAssertGreaterThan(para.headIndent, 0, "RTL list item must have hanging indent")

        // Verify inline code `⌘E` is wrapped in Unicode LRI (U+2066) and PDI (U+2069).
        XCTAssertTrue(
            storage.string.contains("\(KenarBidiIsolate.lri)⌘E\(KenarBidiIsolate.pdi)"),
            "Inline code must be isolated with LRI/PDI so Latin never scrambles Persian text"
        )

        // Verify via TextKit glyph geometry that the bullet `•` sits to the RIGHT of the Persian text.
        let bulletGlyphRange = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: 0, length: 1),
            actualCharacterRange: nil
        )
        let bulletRect = layoutManager.boundingRect(forGlyphRange: bulletGlyphRange, in: textContainer)
        let persianIdx = (storage.string as NSString).range(of: "نمای").location
        XCTAssertNotEqual(persianIdx, NSNotFound)
        let textGlyphRange = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: persianIdx, length: 4),
            actualCharacterRange: nil
        )
        let textRect = layoutManager.boundingRect(forGlyphRange: textGlyphRange, in: textContainer)
        XCTAssertGreaterThan(
            bulletRect.midX,
            textRect.midX,
            "In RTL list items, the bullet dot must render on the RIGHT side of the text"
        )
    }

    func testRTLAndLTRChecklistsRender14ptCircularCheckboxesWithoutStrikethroughAndToggleWithoutFocus() throws {
        let markdown = "- [ ] کار اول\n- [x] کار انجام‌شده\n- [ ] English task"
        let textView = makeTextView(markdown: markdown, tint: .green)
        let storage = try XCTUnwrap(textView.textStorage)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let textContainer = try XCTUnwrap(textView.textContainer)

        var checkboxes: [(range: NSRange, attachment: ChecklistCheckboxAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let cb = value as? ChecklistCheckboxAttachment {
                checkboxes.append((range, cb))
            }
        }
        XCTAssertEqual(checkboxes.count, 3, "All 3 checklist lines must render ChecklistCheckboxAttachment badges")

        for (_, cb) in checkboxes {
            XCTAssertEqual(cb.bounds.width, 14.0, accuracy: 0.01, "Checkbox must be 14pt wide")
            XCTAssertEqual(cb.bounds.height, 14.0, accuracy: 0.01, "Checkbox must be 14pt tall")
        }
        XCTAssertFalse(checkboxes[0].attachment.isChecked)
        XCTAssertTrue(checkboxes[1].attachment.isChecked)
        XCTAssertFalse(checkboxes[2].attachment.isChecked)

        // Checked item body must have NO strikethrough (spec §5.3).
        let checkedWordRange = (storage.string as NSString).range(of: "انجام‌شده")
        XCTAssertNotEqual(checkedWordRange.location, NSNotFound)
        let strike = storage.attribute(.strikethroughStyle, at: checkedWordRange.location, effectiveRange: nil)
        XCTAssertNil(strike, "Checked checklist items must NOT apply strikethrough")

        // RTL checklist badge must be on the RIGHT of its text; LTR badge must be on the LEFT.
        let rtlBadgeRect = try XCTUnwrap(textView.checkboxBoundingRect(atCharacterIndex: checkboxes[0].range.location))
        let rtlTextRange = (storage.string as NSString).range(of: "کار اول")
        let rtlTextGlyphs = layoutManager.glyphRange(forCharacterRange: rtlTextRange, actualCharacterRange: nil)
        let rtlTextRect = layoutManager.boundingRect(forGlyphRange: rtlTextGlyphs, in: textContainer)
        XCTAssertGreaterThan(
            rtlBadgeRect.midX,
            rtlTextRect.midX,
            "RTL checklist 14pt circle must render on the RIGHT side of the text"
        )

        let ltrBadgeRect = try XCTUnwrap(textView.checkboxBoundingRect(atCharacterIndex: checkboxes[2].range.location))
        let ltrTextRange = (storage.string as NSString).range(of: "English task")
        let ltrTextGlyphs = layoutManager.glyphRange(forCharacterRange: ltrTextRange, actualCharacterRange: nil)
        let ltrTextRect = layoutManager.boundingRect(forGlyphRange: ltrTextGlyphs, in: textContainer)
        XCTAssertLessThan(
            ltrBadgeRect.midX,
            ltrTextRect.midX,
            "LTR checklist 14pt circle must render on the LEFT side of the text"
        )

        // Hit-testing the checkbox point toggles the line without invoking focus acquisition.
        var toggledLine: UInt32?
        var focusAcquired = false
        textView.onToggleChecklistLine = { toggledLine = $0 }
        textView.onFocusAcquired = { focusAcquired = true }

        let hitLine = textView.checklistLineIndex(atViewPoint: NSPoint(x: rtlBadgeRect.midX, y: rtlBadgeRect.midY))
        XCTAssertEqual(hitLine, 0, "Clicking the first 14pt checkbox must resolve line index 0")
        XCTAssertFalse(focusAcquired, "Hit-testing checkbox must not steal focus")

        // Accessibility children expose each checklist item as a toggleable checkbox.
        let children = try XCTUnwrap(textView.accessibilityChildren())
        let a11yToggles = children.compactMap { $0 as? ChecklistAccessibilityElement }
        XCTAssertEqual(a11yToggles.count, 3, "Each checklist item must be exposed as an accessibility toggle")
        XCTAssertEqual(a11yToggles[0].accessibilityRole(), .checkBox)
        XCTAssertEqual(a11yToggles[0].accessibilityValue() as? NSNumber, NSNumber(value: 0))
        XCTAssertEqual(a11yToggles[1].accessibilityValue() as? NSNumber, NSNumber(value: 1))
        XCTAssertEqual(a11yToggles[0].accessibilityLabel(), "کار اول")

        XCTAssertTrue(a11yToggles[1].accessibilityPerformPress())
        XCTAssertEqual(toggledLine, 1, "Accessibility press on second checklist item must toggle line 1")
    }

    func testOrderedListUsesPersianNumeralsUnderFaAndLatinUnderEnWithDirectionalPlacement() throws {
        let rtlView = makeTextView(markdown: "1. مورد اول", numeralKind: .persian)
        let rtlStorage = try XCTUnwrap(rtlView.textStorage)
        XCTAssertTrue(rtlStorage.string.hasPrefix("۱.\t"), "Ordered list under fa must format Persian numeral ۱.")

        let ltrView = makeTextView(markdown: "1. First step", numeralKind: .latin)
        let ltrStorage = try XCTUnwrap(ltrView.textStorage)
        XCTAssertTrue(ltrStorage.string.hasPrefix("1.\t"), "Ordered list under en must format Latin numeral 1.")

        let ltrLayout = try XCTUnwrap(ltrView.layoutManager)
        let ltrContainer = try XCTUnwrap(ltrView.textContainer)
        let numRect = ltrLayout.boundingRect(
            forGlyphRange: ltrLayout.glyphRange(forCharacterRange: NSRange(location: 0, length: 2), actualCharacterRange: nil),
            in: ltrContainer
        )
        let wordRange = (ltrStorage.string as NSString).range(of: "First")
        let wordRect = ltrLayout.boundingRect(
            forGlyphRange: ltrLayout.glyphRange(forCharacterRange: wordRange, actualCharacterRange: nil),
            in: ltrContainer
        )
        XCTAssertLessThan(numRect.midX, wordRect.midX, "LTR ordered numeral must render on the LEFT of the text")
    }

    func testHighlightAndColorSwatchRenderingAndCopyBehavior() throws {
        let markdown = "نکته ==بسیار مهم== با رنگ #3b82f6 در کنارنویس"
        let lightView = makeTextView(markdown: markdown, isDarkMode: false)
        let lightStorage = try XCTUnwrap(lightView.textStorage)

        // 1. ==highlight== has yellow-green background fill and no `==` delimiters.
        XCTAssertFalse(lightStorage.string.contains("=="))
        let hiRange = (lightStorage.string as NSString).range(of: "بسیار مهم")
        XCTAssertNotEqual(hiRange.location, NSNotFound)
        let lightBg = try XCTUnwrap(lightStorage.attribute(.backgroundColor, at: hiRange.location, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(
            lightBg.usingColorSpace(.sRGB),
            KenarPalette.highlightNSColor(isDarkMode: false).usingColorSpace(.sRGB),
            "Highlight must use light yellow-green highlighter fill"
        )

        let darkView = makeTextView(markdown: markdown, isDarkMode: true)
        let darkStorage = try XCTUnwrap(darkView.textStorage)
        let darkHiRange = (darkStorage.string as NSString).range(of: "بسیار مهم")
        let darkBg = try XCTUnwrap(darkStorage.attribute(.backgroundColor, at: darkHiRange.location, effectiveRange: nil) as? NSColor)
        XCTAssertNotEqual(
            lightBg.usingColorSpace(.sRGB),
            darkBg.usingColorSpace(.sRGB),
            "Highlight must provide distinct light and dark variants"
        )

        // 2. #3b82f6 renders as a 10pt circular ColorSwatchAttachment isolated with LRI/PDI.
        var foundSwatch: ColorSwatchAttachment?
        lightStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: lightStorage.length)) { value, _, _ in
            if let sw = value as? ColorSwatchAttachment {
                foundSwatch = sw
            }
        }
        let swatch = try XCTUnwrap(foundSwatch, "#3b82f6 must render as an inline ColorSwatchAttachment")
        XCTAssertEqual(swatch.hex, "#3b82f6")
        XCTAssertEqual(swatch.bounds.width, 10.0, accuracy: 0.01, "Color swatch must be 10pt wide")
        XCTAssertEqual(swatch.bounds.height, 10.0, accuracy: 0.01, "Color swatch must be 10pt tall")

        // 3. Copying in Rendered mode strips `==` AND emits exact `#3b82f6` hex text (without LRI/PDI).
        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }

        lightView.setSelectedRange(NSRange(location: 0, length: lightStorage.length))
        XCTAssertTrue(lightView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(
            pboard.string(forType: .string),
            "نکته بسیار مهم با رنگ #3b82f6 در کنارنویس",
            "Rendered copy must strip == delimiters, emit exact #rrggbb hex, and strip LRI/PDI"
        )

        // 4. Copying in MarkdownFormat mode preserves `==` and `#3b82f6` verbatim.
        let rawView = makeTextView(markdown: markdown, mode: .markdownFormat)
        rawView.setSelectedRange(NSRange(location: 0, length: rawView.textStorage?.length ?? 0))
        XCTAssertTrue(rawView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(pboard.string(forType: .string), markdown)
    }

    func testLinksAndBareURLsStyleInAccentBlueAndResolveOnHitTest() throws {
        let markdown = "مستندات [کنارنویس](https://kenarnevis.app) و https://example.org/guide"
        let textView = makeTextView(markdown: markdown)
        let storage = try XCTUnwrap(textView.textStorage)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let textContainer = try XCTUnwrap(textView.textContainer)

        let labelRange = (storage.string as NSString).range(of: "کنارنویس")
        XCTAssertNotEqual(labelRange.location, NSNotFound)
        let linkColor = storage.attribute(.foregroundColor, at: labelRange.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(linkColor, NSColor.controlAccentColor, "Markdown link must render in accent blue")
        XCTAssertEqual(
            storage.attribute(.kenarLinkURL, at: labelRange.location, effectiveRange: nil) as? String,
            "https://kenarnevis.app"
        )

        let bareRange = (storage.string as NSString).range(of: "https://example.org/guide")
        XCTAssertNotEqual(bareRange.location, NSNotFound)
        let bareColor = storage.attribute(.foregroundColor, at: bareRange.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(bareColor, NSColor.controlAccentColor, "Bare URL must render in accent blue")

        let bareGlyphRange = layoutManager.glyphRange(forCharacterRange: bareRange, actualCharacterRange: nil)
        let bareRect = layoutManager.boundingRect(forGlyphRange: bareGlyphRange, in: textContainer)
        let resolvedURL = textView.linkURL(atViewPoint: NSPoint(x: bareRect.midX, y: bareRect.midY))
        XCTAssertEqual(resolvedURL?.absoluteString, "https://example.org/guide")
    }

    func testRenderedToMarkdownSerializationRoundTripsStructuredElements() throws {
        let markdown = """
        # عنوان
        - [ ] کار باز
        - [x] کار انجام‌شده
        - مورد فهرست
        1. گام اول
        > نقل‌قول
        متن **ضخیم** و ==مهم== و #3b82f6 و `کد` و [پیوند](https://example.com)
        """
        let textView = makeTextView(markdown: markdown)
        let storage = try XCTUnwrap(textView.textStorage)
        let serialized = DualModeMarkdownStyler.serializeRenderedToMarkdown(storage)

        XCTAssertEqual(
            serialized,
            markdown,
            "Serializing Rendered NSTextStorage back to Markdown must round-trip cleanly"
        )
    }
}
