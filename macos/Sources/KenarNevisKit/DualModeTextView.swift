import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Mode-aware clipboard serializer satisfying ADR-0005:
/// - `BlockEditMode.rendered`: strips Markdown syntax markers and writes clean plain text.
/// - `BlockEditMode.markdownFormat`: writes exact raw Markdown syntax.
public enum DualModePasteboard {
    public static func textForCopy(selectedRawText: String, mode: BlockEditMode) -> String {
        switch mode {
        case .markdownFormat:
            return selectedRawText
        case .rendered:
            let trimmedDangling = cleanPartialSelectionDelimiters(selectedRawText)
            return markdownToPlainText(markdown: trimmedDangling)
        }
    }

    @discardableResult
    public static func writeToPasteboard(
        selectedRawText: String,
        mode: BlockEditMode,
        pasteboard: NSPasteboard = .general
    ) -> String {
        let payload = textForCopy(selectedRawText: selectedRawText, mode: mode)
        pasteboard.clearContents()
        pasteboard.setString(payload, forType: .string)
        return payload
    }

    @discardableResult
    public static func copyFullBlock(
        markdown: String,
        mode: BlockEditMode,
        pasteboard: NSPasteboard = .general
    ) -> String {
        writeToPasteboard(selectedRawText: markdown, mode: mode, pasteboard: pasteboard)
    }

    /// Cleans unbalanced inline Markdown delimiters when a user drags a partial selection inside
    /// a hidden-syntax `Rendered` block (e.g. `"**متن مهم"` or `"پیوند](https://...)"`).
    private static func cleanPartialSelectionDelimiters(_ raw: String) -> String {
        var s = raw

        // Strip trailing `](url)` when the opening `[` was outside the drag range.
        if let closeBracketRange = s.range(of: "]("),
           !s[..<closeBracketRange.lowerBound].contains("["),
           let closeParen = s[closeBracketRange.upperBound...].firstIndex(of: ")")
        {
            s.removeSubrange(closeBracketRange.lowerBound...closeParen)
        }

        let pairTokens = ["**", "__", "`", "*"]
        for token in pairTokens {
            let count = s.components(separatedBy: token).count - 1
            if count % 2 != 0 {
                if s.hasPrefix(token) {
                    s.removeFirst(token.count)
                } else if s.hasSuffix(token) {
                    s.removeLast(token.count)
                }
            }
        }
        return s
    }
}

/// Custom AppKit `NSTextView` supporting live editing in both `Rendered` and `MarkdownFormat`
/// modes, interactive checklist clicking, and mode-aware `⌘C` clipboard serialization.
public final class DualModeNSTextView: NSTextView {
    public var editMode: BlockEditMode = .rendered
    public var onFocusAcquired: (() -> Void)?
    public var onToggleChecklistLine: ((UInt32) -> Void)?

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            onFocusAcquired?()
        }
        return ok
    }

    public override func copy(_ sender: Any?) {
        let nsText = string as NSString
        let sel = selectedRange()
        let rawSelected: String
        if sel.length > 0, sel.location + sel.length <= nsText.length {
            rawSelected = nsText.substring(with: sel)
        } else {
            rawSelected = string
        }
        DualModePasteboard.writeToPasteboard(selectedRawText: rawSelected, mode: editMode)
    }

    public override func writeSelection(
        to pboard: NSPasteboard,
        types: [NSPasteboard.PasteboardType]
    ) -> Bool {
        let nsText = string as NSString
        let sel = selectedRange()
        guard sel.length > 0, sel.location + sel.length <= nsText.length else {
            return false
        }
        let rawSelected = nsText.substring(with: sel)
        DualModePasteboard.writeToPasteboard(
            selectedRawText: rawSelected,
            mode: editMode,
            pasteboard: pboard
        )
        return true
    }

    public override func mouseDown(with event: NSEvent) {
        // In Rendered mode, clicking on a checklist prefix (`- [ ]` / `- [x]`) toggles it directly
        // without entering edit mode or stealing focus.
        if editMode == .rendered,
           let layoutManager,
           let textContainer
        {
            let localPoint = convert(event.locationInWindow, from: nil)
            let containerPoint = NSPoint(
                x: localPoint.x - textContainerOrigin.x,
                y: localPoint.y - textContainerOrigin.y
            )
            var fraction: CGFloat = 0
            let charIdx = layoutManager.characterIndex(
                for: containerPoint,
                in: textContainer,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            if let lineIndex = checklistLineIndexIfClickedCheckbox(atCharacterIndex: charIdx) {
                onToggleChecklistLine?(UInt32(lineIndex))
                return
            }
        }
        onFocusAcquired?()
        super.mouseDown(with: event)
    }

    private func checklistLineIndexIfClickedCheckbox(atCharacterIndex charIndex: Int) -> Int? {
        let nsText = string as NSString
        guard nsText.length > 0, charIndex < nsText.length else { return nil }

        var currentLoc = 0
        let lines = string.components(separatedBy: "\n")
        for (idx, line) in lines.enumerated() {
            let lineUTF16Len = (line as NSString).length
            let lineEnd = currentLoc + lineUTF16Len
            if charIndex >= currentLoc && charIndex <= lineEnd {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let isTask =
                    trimmed.hasPrefix("- [ ]")
                    || trimmed.hasPrefix("- [x]")
                    || trimmed.hasPrefix("- [X]")
                    || trimmed.hasPrefix("* [ ]")
                    || trimmed.hasPrefix("* [x]")
                    || trimmed.hasPrefix("* [X]")
                if isTask {
                    let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" }).utf16.count
                    let checkboxPrefixEnd = currentLoc + leadingSpaces + 6
                    if charIndex <= checkboxPrefixEnd {
                        return idx
                    }
                }
                return nil
            }
            currentLoc = lineEnd + 1
        }
        return nil
    }
}

/// `NSScrollView` subclass that forwards scroll-wheel events to the outer Folder View stack
/// whenever internal card scrolling is disabled (unfocused or non-overflowing cards).
public final class NonCapturingScrollView: NSScrollView {
    public var isInternalScrollEnabled: Bool = false {
        didSet {
            hasVerticalScroller = isInternalScrollEnabled
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        if isInternalScrollEnabled {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

/// Applies non-destructive typography, RTL/LTR paragraph direction, and hidden-syntax styling
/// (`Rendered` mode) vs visible syntax styling (`MarkdownFormat` mode) onto `NSTextStorage`.
@MainActor
public enum DualModeMarkdownStyler {
    private static let inlineBoldRegex = try! NSRegularExpression(pattern: #"(\*\*)([^\*\n]+)(\*\*)"#)
    private static let inlineItalicRegex = try! NSRegularExpression(pattern: #"(?<!\*)(\*)([^\*\n]+)(\*)(?!\*)"#)
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"(`)([^`\n]+)(`)"#)
    private static let inlineLinkRegex = try! NSRegularExpression(pattern: #"(\[)([^\]\n]+)(\])(\([^\)\n]+\))"#)

    public static func applyStyling(
        to textView: DualModeNSTextView,
        mode: BlockEditMode,
        pairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint = .none,
        isDarkMode: Bool = false
    ) {
        guard let storage = textView.textStorage else { return }
        let fullText = storage.string
        let fullNS = fullText as NSString
        let fullRange = NSRange(location: 0, length: fullNS.length)

        let baseSize = CGFloat(blockOverride?.fontSize ?? pairing.fontSize)
        let titleScale = (baseSize + KenarTypographyMetrics.titleSizeDelta) / max(1.0, baseSize)
        let baseFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride
        )
        let titleFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            sizeScale: titleScale,
            bold: true
        )
        let titleColor = KenarPalette.titleNSColor(for: tint, isDarkMode: isDarkMode)
        let boldFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            bold: true
        )
        let italicFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            italic: true
        )
        let monoFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            sizeScale: 0.93,
            monospaced: true
        )
        let hiddenSyntaxFont = NSFont.systemFont(ofSize: 0.1)
        let explicitDirection = blockOverride?.writingDirection ?? pairing.writingDirection

        storage.beginEditing()
        if fullRange.length > 0 {
            storage.setAttributes(
                [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                ],
                range: fullRange
            )
        }

        var inCodeFence = false
        var styledFirstLine = false
        var cursor = 0
        let lines = fullText.components(separatedBy: "\n")

        for line in lines {
            let lineLen = (line as NSString).length
            let lineRange = NSRange(location: cursor, length: lineLen)
            defer { cursor += lineLen + 1 }
            guard lineLen > 0 else { continue }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isFenceDelimiter = trimmed.hasPrefix("```")

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = CGFloat(pairing.lineSpacing)
            paragraph.paragraphSpacing = KenarTypographyMetrics.paragraphSpacing

            let lineDir: WritingDirection = if inCodeFence || isFenceDelimiter {
                .leftToRight
            } else if explicitDirection != .auto {
                explicitDirection
            } else {
                switch detectWritingDirection(text: line) {
                case .auto: effectiveDirection
                case let strong: strong
                }
            }

            if lineDir == .rightToLeft {
                paragraph.baseWritingDirection = .rightToLeft
                paragraph.alignment = .right
            } else {
                paragraph.baseWritingDirection = .leftToRight
                paragraph.alignment = .left
            }
            storage.addAttribute(.paragraphStyle, value: paragraph, range: lineRange)

            if isFenceDelimiter {
                inCodeFence.toggle()
                if mode == .rendered {
                    hideRange(lineRange, in: storage, hiddenFont: hiddenSyntaxFont)
                } else {
                    storage.addAttributes(
                        [
                            .font: monoFont,
                            .foregroundColor: NSColor.tertiaryLabelColor,
                        ],
                        range: lineRange
                    )
                }
                continue
            }

            if inCodeFence {
                storage.addAttributes(
                    [
                        .font: monoFont,
                        .foregroundColor: NSColor.labelColor.withAlphaComponent(0.92),
                        .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.35),
                    ],
                    range: lineRange
                )
                continue
            }

            // First non-empty line acts as the 16pt semibold tinted card title (spec §5.2).
            let isTitleLine = !styledFirstLine && !trimmed.isEmpty
            if isTitleLine {
                styledFirstLine = true
                storage.addAttributes(
                    [
                        .font: titleFont,
                        .foregroundColor: titleColor,
                    ],
                    range: lineRange
                )
                if let (prefixLen, _) = headingPrefix(for: line) {
                    let prefixRange = NSRange(location: lineRange.location, length: prefixLen)
                    if mode == .rendered {
                        hideRange(prefixRange, in: storage, hiddenFont: hiddenSyntaxFont)
                    } else {
                        storage.addAttribute(
                            .foregroundColor,
                            value: NSColor.tertiaryLabelColor,
                            range: prefixRange
                        )
                    }
                }
            } else if let (prefixLen, scale) = headingPrefix(for: line) {
                // Subsequent Headings (`# `, `## `, `### `)
                let headingFont = FontCascadeManager.shared.cascadedFont(
                    pairing: pairing,
                    blockOverride: blockOverride,
                    sizeScale: scale,
                    bold: true
                )
                storage.addAttribute(.font, value: headingFont, range: lineRange)
                let prefixRange = NSRange(location: lineRange.location, length: prefixLen)
                if mode == .rendered {
                    hideRange(prefixRange, in: storage, hiddenFont: hiddenSyntaxFont)
                } else {
                    storage.addAttribute(
                        .foregroundColor,
                        value: NSColor.tertiaryLabelColor,
                        range: prefixRange
                    )
                }
            }

            // Interactive Checklists (`- [ ] `, `- [x] `)
            if let (prefixRange, isChecked) = checklistPrefix(for: line, lineOffset: lineRange.location) {
                storage.addAttributes(
                    [
                        .font: monoFont,
                        .foregroundColor: isChecked
                            ? NSColor.controlAccentColor
                            : NSColor.secondaryLabelColor,
                    ],
                    range: prefixRange
                )
                if isChecked {
                    let bodyStart = prefixRange.location + prefixRange.length
                    let bodyLen = max(0, (lineRange.location + lineRange.length) - bodyStart)
                    if bodyLen > 0 {
                        let bodyRange = NSRange(location: bodyStart, length: bodyLen)
                        storage.addAttributes(
                            [
                                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                .foregroundColor: NSColor.secondaryLabelColor,
                            ],
                            range: bodyRange
                        )
                    }
                }
            }

            // Inline spans: `code`, **bold**, *italic*, [label](url)
            applyInlineMatches(
                regex: inlineCodeRegex,
                in: fullText,
                range: lineRange,
                mode: mode,
                hiddenFont: hiddenSyntaxFont,
                storage: storage
            ) { contentRange in
                storage.addAttributes(
                    [
                        .font: monoFont,
                        .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.45),
                    ],
                    range: contentRange
                )
            }

            applyInlineMatches(
                regex: inlineBoldRegex,
                in: fullText,
                range: lineRange,
                mode: mode,
                hiddenFont: hiddenSyntaxFont,
                storage: storage
            ) { contentRange in
                if !isTitleLine {
                    storage.addAttribute(.font, value: boldFont, range: contentRange)
                }
            }

            applyInlineMatches(
                regex: inlineItalicRegex,
                in: fullText,
                range: lineRange,
                mode: mode,
                hiddenFont: hiddenSyntaxFont,
                storage: storage
            ) { contentRange in
                storage.addAttribute(.font, value: italicFont, range: contentRange)
            }

            for match in inlineLinkRegex.matches(in: fullText, range: lineRange) {
                let openBracket = match.range(at: 1)
                let labelRange = match.range(at: 2)
                let closeBracket = match.range(at: 3)
                let urlParenRange = match.range(at: 4)

                storage.addAttributes(
                    [
                        .foregroundColor: NSColor.controlAccentColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                    ],
                    range: labelRange
                )

                if mode == .rendered {
                    hideRange(openBracket, in: storage, hiddenFont: hiddenSyntaxFont)
                    hideRange(closeBracket, in: storage, hiddenFont: hiddenSyntaxFont)
                    hideRange(urlParenRange, in: storage, hiddenFont: hiddenSyntaxFont)
                } else {
                    for syntaxRange in [openBracket, closeBracket, urlParenRange] {
                        storage.addAttribute(
                            .foregroundColor,
                            value: NSColor.tertiaryLabelColor,
                            range: syntaxRange
                        )
                    }
                }
            }
        }
        storage.endEditing()

        let defaultPara = NSMutableParagraphStyle()
        defaultPara.lineSpacing = CGFloat(pairing.lineSpacing)
        defaultPara.paragraphSpacing = KenarTypographyMetrics.paragraphSpacing
        if effectiveDirection == .rightToLeft {
            defaultPara.baseWritingDirection = .rightToLeft
            defaultPara.alignment = .right
        } else {
            defaultPara.baseWritingDirection = .leftToRight
            defaultPara.alignment = .left
        }
        textView.typingAttributes = [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: defaultPara,
        ]
    }

    private static func hideRange(
        _ range: NSRange,
        in storage: NSTextStorage,
        hiddenFont: NSFont
    ) {
        guard range.length > 0 else { return }
        storage.addAttributes(
            [
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
            ],
            range: range
        )
    }

    private static func headingPrefix(for line: String) -> (Int, CGFloat)? {
        if line.hasPrefix("### ") { return (4, 1.08) }
        if line.hasPrefix("## ") { return (3, 1.16) }
        if line.hasPrefix("# ") { return (2, 1.26) }
        return nil
    }

    private static func checklistPrefix(for line: String, lineOffset: Int) -> (NSRange, Bool)? {
        let leadingUTF16 = line.prefix(while: { $0 == " " || $0 == "\t" }).utf16.count
        let rest = String(line.drop(while: { $0 == " " || $0 == "\t" }))
        for bullet in ["- ", "* ", "+ "] {
            if rest.hasPrefix("\(bullet)[ ]") {
                return (NSRange(location: lineOffset + leadingUTF16, length: 5), false)
            }
            if rest.hasPrefix("\(bullet)[x]") || rest.hasPrefix("\(bullet)[X]") {
                return (NSRange(location: lineOffset + leadingUTF16, length: 5), true)
            }
        }
        return nil
    }

    private static func applyInlineMatches(
        regex: NSRegularExpression,
        in fullText: String,
        range: NSRange,
        mode: BlockEditMode,
        hiddenFont: NSFont,
        storage: NSTextStorage,
        styleContent: (NSRange) -> Void
    ) {
        for match in regex.matches(in: fullText, range: range) {
            let openRange = match.range(at: 1)
            let contentRange = match.range(at: 2)
            let closeRange = match.range(at: 3)
            styleContent(contentRange)
            if mode == .rendered {
                hideRange(openRange, in: storage, hiddenFont: hiddenFont)
                hideRange(closeRange, in: storage, hiddenFont: hiddenFont)
            } else {
                storage.addAttribute(
                    .foregroundColor,
                    value: NSColor.tertiaryLabelColor,
                    range: openRange
                )
                storage.addAttribute(
                    .foregroundColor,
                    value: NSColor.tertiaryLabelColor,
                    range: closeRange
                )
            }
        }
    }
}

/// SwiftUI wrapper hosting `DualModeNSTextView` inside each `NoteBlockCardView`.
public struct DualModeTextView: NSViewRepresentable {
    public let markdown: String
    public let editMode: BlockEditMode
    public let globalPairing: FontPairing
    public let blockOverride: BlockFontOverride?
    public let effectiveDirection: WritingDirection
    public let tint: AccentTint
    public let isDarkMode: Bool
    public let isBlockFocused: Bool
    public let isOverflowing: Bool
    public let availableWidth: CGFloat
    public let shouldAcquireFirstResponder: Bool
    public let onIntrinsicHeightChanged: (CGFloat) -> Void
    public let onFocusAcquired: () -> Void
    public let onFocusEnded: () -> Void
    public let onEditorFocusConsumed: () -> Void
    public let onMarkdownChanged: (String) -> Void
    public let onToggleChecklistLine: (UInt32) -> Void

    public init(
        markdown: String,
        editMode: BlockEditMode,
        globalPairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint = .none,
        isDarkMode: Bool = false,
        isBlockFocused: Bool,
        isOverflowing: Bool = false,
        availableWidth: CGFloat = 260,
        shouldAcquireFirstResponder: Bool = false,
        onIntrinsicHeightChanged: @escaping (CGFloat) -> Void = { _ in },
        onFocusAcquired: @escaping () -> Void,
        onFocusEnded: @escaping () -> Void = {},
        onEditorFocusConsumed: @escaping () -> Void = {},
        onMarkdownChanged: @escaping (String) -> Void,
        onToggleChecklistLine: @escaping (UInt32) -> Void
    ) {
        self.markdown = markdown
        self.editMode = editMode
        self.globalPairing = globalPairing
        self.blockOverride = blockOverride
        self.effectiveDirection = effectiveDirection
        self.tint = tint
        self.isDarkMode = isDarkMode
        self.isBlockFocused = isBlockFocused
        self.isOverflowing = isOverflowing
        self.availableWidth = availableWidth
        self.shouldAcquireFirstResponder = shouldAcquireFirstResponder
        self.onIntrinsicHeightChanged = onIntrinsicHeightChanged
        self.onFocusAcquired = onFocusAcquired
        self.onFocusEnded = onFocusEnded
        self.onEditorFocusConsumed = onEditorFocusConsumed
        self.onMarkdownChanged = onMarkdownChanged
        self.onToggleChecklistLine = onToggleChecklistLine
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NonCapturingScrollView {
        let scrollView = NonCapturingScrollView()
        scrollView.drawsBackground = false
        scrollView.isInternalScrollEnabled = isBlockFocused && isOverflowing
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = DualModeNSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(
            width: max(40, availableWidth),
            height: .greatestFiniteMagnitude
        )

        textView.editMode = editMode
        textView.onFocusAcquired = onFocusAcquired
        textView.onToggleChecklistLine = onToggleChecklistLine
        textView.string = markdown

        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: editMode,
            pairing: globalPairing,
            blockOverride: blockOverride,
            effectiveDirection: effectiveDirection,
            tint: tint,
            isDarkMode: isDarkMode
        )

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastAppliedSignature = styleSignature
        context.coordinator.lastMeasuredWidth = availableWidth
        context.coordinator.reportIntrinsicHeight(for: textView, width: availableWidth, async: true)
        return scrollView
    }

    public func updateNSView(_ scrollView: NonCapturingScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }

        scrollView.isInternalScrollEnabled = isBlockFocused && isOverflowing
        if !isOverflowing && scrollView.contentView.bounds.origin != .zero {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        textView.editMode = editMode
        textView.onFocusAcquired = onFocusAcquired
        textView.onToggleChecklistLine = onToggleChecklistLine

        var needsRestyle = context.coordinator.lastAppliedSignature != styleSignature
        let widthChanged = abs(context.coordinator.lastMeasuredWidth - availableWidth) > 0.5

        // Avoid clobbering active IME/marked-text composition during Persian/CJK typing.
        if !textView.hasMarkedText() && textView.string != markdown {
            let selected = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.string = markdown
            let clampedLoc = min(selected.location, (markdown as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            context.coordinator.isProgrammaticUpdate = false
            needsRestyle = true
        }

        if needsRestyle && !textView.hasMarkedText() {
            DualModeMarkdownStyler.applyStyling(
                to: textView,
                mode: editMode,
                pairing: globalPairing,
                blockOverride: blockOverride,
                effectiveDirection: effectiveDirection,
                tint: tint,
                isDarkMode: isDarkMode
            )
            context.coordinator.lastAppliedSignature = styleSignature
        }

        if needsRestyle || widthChanged {
            context.coordinator.lastMeasuredWidth = availableWidth
            context.coordinator.reportIntrinsicHeight(for: textView, width: availableWidth, async: true)
        }

        if shouldAcquireFirstResponder, let window = textView.window {
            if window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
            let consume = onEditorFocusConsumed
            DispatchQueue.main.async {
                consume()
            }
        }
    }

    private var styleSignature: String {
        "\(editMode)|\(globalPairing.persianFamily)|\(globalPairing.latinFamily)|\(globalPairing.fontSize)|\(globalPairing.lineSpacing)|\(globalPairing.writingDirection)|\(String(describing: blockOverride))|\(effectiveDirection)|\(tint)|\(isDarkMode)"
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DualModeTextView
        weak var textView: DualModeNSTextView?
        var isProgrammaticUpdate = false
        var lastAppliedSignature = ""
        var lastMeasuredWidth: CGFloat = 0
        var lastReportedHeight: CGFloat = -1

        init(parent: DualModeTextView) {
            self.parent = parent
        }

        func reportIntrinsicHeight(for textView: DualModeNSTextView, width: CGFloat, async: Bool) {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else {
                return
            }
            let targetWidth = max(40, width)
            if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
                textContainer.containerSize = NSSize(
                    width: targetWidth,
                    height: .greatestFiniteMagnitude
                )
            }
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let measured = ceil(usedRect.height + textView.textContainerInset.height * 2)
            guard abs(measured - lastReportedHeight) > 0.5 else { return }
            lastReportedHeight = measured
            let callback = parent.onIntrinsicHeightChanged
            if async {
                DispatchQueue.main.async {
                    callback(measured)
                }
            } else {
                callback(measured)
            }
        }

        public func textDidBeginEditing(_ notification: Notification) {
            parent.onFocusAcquired()
        }

        public func textDidEndEditing(_ notification: Notification) {
            parent.onFocusEnded()
        }

        public func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            let updated = textView.string
            parent.onMarkdownChanged(updated)
            if !textView.hasMarkedText() {
                let savedSelection = textView.selectedRange()
                DualModeMarkdownStyler.applyStyling(
                    to: textView,
                    mode: parent.editMode,
                    pairing: parent.globalPairing,
                    blockOverride: parent.blockOverride,
                    effectiveDirection: parent.effectiveDirection,
                    tint: parent.tint,
                    isDarkMode: parent.isDarkMode
                )
                if savedSelection.location + savedSelection.length <= (updated as NSString).length {
                    textView.setSelectedRange(savedSelection)
                }
                reportIntrinsicHeight(for: textView, width: parent.availableWidth, async: false)
            }
        }
    }
}
