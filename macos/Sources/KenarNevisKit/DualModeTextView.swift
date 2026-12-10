import AppKit
import SwiftUI
import KenarNevisCoreBindings

// MARK: - Custom AttributedString Keys & Block Metadata

extension NSAttributedString.Key {
    static let kenarSynthesizedPrefix = NSAttributedString.Key("kenar.synthesizedPrefix")
    static let kenarBlockMeta = NSAttributedString.Key("kenar.blockMeta")
    static let kenarBlockquoteDepth = NSAttributedString.Key("kenar.blockquoteDepth")
    static let kenarBlockquoteIndent = NSAttributedString.Key("kenar.blockquoteIndent")
    static let kenarInlineBold = NSAttributedString.Key("kenar.inlineBold")
    static let kenarInlineItalic = NSAttributedString.Key("kenar.inlineItalic")
    static let kenarInlineCode = NSAttributedString.Key("kenar.inlineCode")
    static let kenarInlineHighlight = NSAttributedString.Key("kenar.inlineHighlight")
    static let kenarInlineStrikethrough = NSAttributedString.Key("kenar.inlineStrikethrough")
    static let kenarLinkURL = NSAttributedString.Key("kenar.linkURL")
    static let kenarIsBareURL = NSAttributedString.Key("kenar.isBareURL")
    public static let kenarSearchMatch = NSAttributedString.Key("kenar.searchMatch")
}

/// Unicode Bidi Isolate markers preventing embedded LTR runs (inline code, URLs, `#rrggbb`)
/// from scrambling surrounding Persian text or punctuation.
public enum KenarBidiIsolate {
    public static let lri = "\u{2066}" // LEFT-TO-RIGHT ISOLATE
    public static let pdi = "\u{2069}" // POP DIRECTIONAL ISOLATE

    public static func strip(from text: String) -> String {
        text.replacingOccurrences(of: lri, with: "")
            .replacingOccurrences(of: pdi, with: "")
    }
}

final class RenderedBlockMetaBox: NSObject {
    enum Kind {
        case paragraph
        case heading(level: Int)
        case checklist(checked: Bool, bullet: String, indentSpaces: Int, lineIndex: Int)
        case unorderedList(bullet: String, indentSpaces: Int)
        case orderedList(number: Int, indentSpaces: Int)
        case blockquote(depth: Int, indentSpaces: Int)
        case codeFenceBody
    }

    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }
}

// MARK: - Custom Inline Text Attachments (14pt Checkbox & 10pt Color Swatch)

/// Interactive `14pt` circular checkbox attachment rendered in `Rendered` mode (spec §5.3).
/// Unchecked: empty circle outline. Checked: filled tint-colored circle with white checkmark.
public final class ChecklistCheckboxAttachment: NSTextAttachment {
    public static let diameter: CGFloat = 14.0

    public let isChecked: Bool
    public let lineIndex: Int
    public let bullet: String
    public let indentSpaces: Int
    public let tint: AccentTint
    public let isDarkMode: Bool

    public init(
        isChecked: Bool,
        lineIndex: Int,
        bullet: String,
        indentSpaces: Int,
        tint: AccentTint,
        isDarkMode: Bool,
        capHeight: CGFloat
    ) {
        self.isChecked = isChecked
        self.lineIndex = lineIndex
        self.bullet = bullet
        self.indentSpaces = indentSpaces
        self.tint = tint
        self.isDarkMode = isDarkMode
        super.init(data: nil, ofType: nil)

        let size = Self.diameter
        self.image = Self.makeImage(isChecked: isChecked, tint: tint, isDarkMode: isDarkMode)
        let yOffset = round((capHeight - size) / 2.0)
        self.bounds = NSRect(x: 0, y: yOffset, width: size, height: size)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    private static func makeImage(isChecked: Bool, tint: AccentTint, isDarkMode: Bool) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let img = NSImage(size: size, flipped: false) { rect in
            if isChecked {
                let circleRect = rect.insetBy(dx: 0.5, dy: 0.5)
                let fillColor = KenarPalette.checkboxFillNSColor(for: tint, isDarkMode: isDarkMode)
                fillColor.setFill()
                NSBezierPath(ovalIn: circleRect).fill()

                let check = NSBezierPath()
                check.move(to: NSPoint(x: rect.width * 0.28, y: rect.height * 0.50))
                check.line(to: NSPoint(x: rect.width * 0.44, y: rect.height * 0.34))
                check.line(to: NSPoint(x: rect.width * 0.74, y: rect.height * 0.67))
                check.lineWidth = 1.75
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor.white.setStroke()
                check.stroke()
            } else {
                let circleRect = rect.insetBy(dx: 1.0, dy: 1.0)
                let strokePath = NSBezierPath(ovalIn: circleRect)
                strokePath.lineWidth = 1.5
                NSColor.secondaryLabelColor.withAlphaComponent(isDarkMode ? 0.80 : 0.68).setStroke()
                strokePath.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

/// Inline `10pt` circular color swatch dot for `#rrggbb` tokens in `Rendered` mode (spec §5.3).
/// Copying emits the exact original `#rrggbb` hex text.
public final class ColorSwatchAttachment: NSTextAttachment {
    public static let diameter: CGFloat = 10.0

    public let hex: String

    public init(hex: String, capHeight: CGFloat) {
        self.hex = hex
        super.init(data: nil, ofType: nil)

        let size = Self.diameter
        self.image = Self.makeImage(hex: hex)
        let yOffset = round((capHeight - size) / 2.0)
        self.bounds = NSRect(x: 0, y: yOffset, width: size, height: size)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    private static func makeImage(hex: String) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let fillColor = KenarPalette.swatchNSColor(fromHex: hex) ?? .labelColor
        let img = NSImage(size: size, flipped: false) { rect in
            let circleRect = rect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(ovalIn: circleRect)
            fillColor.setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.75
            path.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }
}

// MARK: - Accessibility Element for Checklist Toggles

/// Exposes each rendered checklist item as a native macOS accessibility checkbox toggle (spec §6.3).
@MainActor
public final class ChecklistAccessibilityElement: NSAccessibilityElement {
    public let lineIndex: Int
    public let isChecked: Bool
    public let itemLabel: String
    public let characterLocation: Int
    private weak var ownerTextView: DualModeNSTextView?

    init(
        owner: DualModeNSTextView,
        lineIndex: Int,
        isChecked: Bool,
        itemLabel: String,
        characterLocation: Int
    ) {
        self.ownerTextView = owner
        self.lineIndex = lineIndex
        self.isChecked = isChecked
        self.itemLabel = itemLabel
        self.characterLocation = characterLocation
        super.init()
        setAccessibilityParent(owner)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(itemLabel)
        setAccessibilityValue(NSNumber(value: isChecked ? 1 : 0))
    }

    public override func accessibilityFrame() -> NSRect {
        guard let textView = ownerTextView,
              let rect = textView.checkboxBoundingRect(atCharacterIndex: characterLocation),
              let window = textView.window
        else {
            return .zero
        }
        let inWindow = textView.convert(rect, to: nil)
        return window.convertToScreen(inWindow)
    }

    public override func accessibilityPerformPress() -> Bool {
        guard let textView = ownerTextView else { return false }
        textView.onToggleChecklistLine?(UInt32(lineIndex))
        return true
    }
}

// MARK: - Mode-Aware Pasteboard

/// Mode-aware clipboard serializer satisfying ADR-0005:
/// - `BlockEditMode.rendered`: strips Markdown syntax markers (including `==highlight==`)
///   while preserving `#rrggbb` hex text verbatim.
/// - `BlockEditMode.markdownFormat`: writes exact raw Markdown syntax.
public enum DualModePasteboard {
    public static func textForCopy(selectedRawText: String, mode: BlockEditMode) -> String {
        switch mode {
        case .markdownFormat:
            return selectedRawText
        case .rendered:
            let cleaned = KenarBidiIsolate.strip(from: cleanPartialSelectionDelimiters(selectedRawText))
            return markdownToPlainText(markdown: cleaned)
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
    public static func writePlainTextToPasteboard(
        _ plainText: String,
        pasteboard: NSPasteboard = .general
    ) -> String {
        let payload = KenarBidiIsolate.strip(from: plainText)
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

    /// Cleans unbalanced inline Markdown delimiters when a user copies a partial raw selection.
    private static func cleanPartialSelectionDelimiters(_ raw: String) -> String {
        var s = raw

        if let closeBracketRange = s.range(of: "]("),
           !s[..<closeBracketRange.lowerBound].contains("["),
           let closeParen = s[closeBracketRange.upperBound...].firstIndex(of: ")")
        {
            s.removeSubrange(closeBracketRange.lowerBound...closeParen)
        }

        let pairTokens = ["==", "~~", "**", "__", "`", "*"]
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

// MARK: - DualModeNSTextView

/// Custom AppKit `NSTextView` supporting live editing in both `Rendered` and `MarkdownFormat`
/// modes, interactive `14pt` circular checklist clicking, `⌘`-click URL opening, RTL/LTR
/// blockquote bar drawing, accessibility checklist toggles, and mode-aware `⌘C` copy.
public final class DualModeNSTextView: NSTextView {
    public var editMode: BlockEditMode = .rendered
    public var activeTint: AccentTint = .none
    public var isDarkMode: Bool = false
    public var onFocusAcquired: (() -> Void)?
    public var onToggleChecklistLine: ((UInt32) -> Void)?
    public var onCardDragInitiated: ((CGPoint) -> Void)?
    public var onOpenURL: ((URL) -> Void)? = { url in
        NSWorkspace.shared.open(url)
    }

    /// Authoritative raw Markdown corresponding to the current view contents.
    public internal(set) var sourceMarkdown: String = ""
    /// Snapshot of `textStorage.string` immediately after styling, used to detect external `textView.string = ...` writes.
    internal var lastStyledStorageString: String = ""
    /// Native accessibility toggle elements for checklist items in `Rendered` mode.
    public internal(set) var checklistAccessibilityElements: [ChecklistAccessibilityElement] = []

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            onFocusAcquired?()
        }
        return ok
    }

    public override func accessibilityChildren() -> [Any]? {
        let base = super.accessibilityChildren() ?? []
        guard editMode == .rendered, !checklistAccessibilityElements.isEmpty else {
            return base
        }
        return base + checklistAccessibilityElements
    }

    public override func copy(_ sender: Any?) {
        let sel = selectedRange()
        if editMode == .rendered {
            if sel.length > 0, let storage = textStorage, sel.location + sel.length <= storage.length {
                let sub = storage.attributedSubstring(from: sel)
                let plain = DualModeMarkdownStyler.plainText(fromRendered: sub)
                DualModePasteboard.writePlainTextToPasteboard(plain)
            } else {
                DualModePasteboard.copyFullBlock(markdown: currentMarkdown(), mode: .rendered)
            }
            return
        }

        let nsText = string as NSString
        let rawSelected: String
        if sel.length > 0, sel.location + sel.length <= nsText.length {
            rawSelected = nsText.substring(with: sel)
        } else {
            rawSelected = string
        }
        DualModePasteboard.writeToPasteboard(selectedRawText: rawSelected, mode: .markdownFormat)
    }

    public override func writeSelection(
        to pboard: NSPasteboard,
        types: [NSPasteboard.PasteboardType]
    ) -> Bool {
        let sel = selectedRange()
        guard let storage = textStorage, sel.length > 0, sel.location + sel.length <= storage.length else {
            return false
        }
        if editMode == .rendered {
            let sub = storage.attributedSubstring(from: sel)
            let plain = DualModeMarkdownStyler.plainText(fromRendered: sub)
            DualModePasteboard.writePlainTextToPasteboard(plain, pasteboard: pboard)
            return true
        }
        let rawSelected = (string as NSString).substring(with: sel)
        DualModePasteboard.writeToPasteboard(
            selectedRawText: rawSelected,
            mode: .markdownFormat,
            pasteboard: pboard
        )
        return true
    }

    /// Returns the current Markdown representation of this text view's contents.
    public func currentMarkdown() -> String {
        guard let storage = textStorage else { return sourceMarkdown }
        if editMode == .markdownFormat {
            return storage.string
        }
        if storage.string == lastStyledStorageString {
            return sourceMarkdown
        }
        return DualModeMarkdownStyler.serializeRenderedToMarkdown(storage)
    }

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard editMode == .rendered,
              let storage = textStorage,
              let layoutManager,
              let textContainer,
              storage.length > 0
        else {
            return
        }

        let fullRange = NSRange(location: 0, length: storage.length)
        let barColor = KenarPalette.blockquoteBarNSColor(for: activeTint, isDarkMode: isDarkMode)
        let containerWidth = textContainer.containerSize.width

        storage.enumerateAttribute(.kenarBlockquoteDepth, in: fullRange, options: []) { value, range, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let indent = (storage.attribute(.kenarBlockquoteIndent, at: range.location, effectiveRange: nil) as? CGFloat) ?? 0
            let para = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let isRTL = para?.baseWritingDirection == .rightToLeft

            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }

            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = CGFloat.leastNormalMagnitude
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, _, _ in
                minY = min(minY, lineRect.minY)
                maxY = max(maxY, lineRect.maxY)
            }
            guard maxY > minY else { return }

            let barWidth: CGFloat = 3.0
            let verticalInset: CGFloat = 2.0
            let barHeight = max(6.0, (maxY - minY) - verticalInset * 2)
            let origin = textContainerOrigin

            for level in 0..<depth {
                let offset = indent + CGFloat(level) * 8.0
                let barX: CGFloat = isRTL
                    ? (origin.x + containerWidth - barWidth - offset)
                    : (origin.x + offset)
                let barRect = NSRect(
                    x: barX,
                    y: origin.y + minY + verticalInset,
                    width: barWidth,
                    height: barHeight
                )
                guard barRect.intersects(rect) else { continue }
                let path = NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5)
                barColor.setFill()
                path.fill()
            }
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)

        // 1. In Rendered mode, clicking a 14pt circular checkbox toggles it in place
        //    without entering edit mode or stealing focus.
        if editMode == .rendered,
           let lineIndex = checklistLineIndex(atViewPoint: localPoint)
        {
            onToggleChecklistLine?(UInt32(lineIndex))
            return
        }

        // 2. ⌘-clicking a rendered link or bare URL opens it without entering edit mode.
        if event.modifierFlags.contains(.command),
           let url = linkURL(atViewPoint: localPoint)
        {
            onOpenURL?(url)
            return
        }

        // 3. Card drag-reorder initiation (§5.6.1, D10):
        //    - Title area / empty padding: immediate drag on pointer move (> 4pt).
        //    - Body text (when not editing): 300ms press-and-hold initiates drag; dragging sooner selects text.
        //    - While editing: title area only.
        if event.clickCount == 1,
           let onCardDragInitiated,
           let window
        {
            let isEditing = (window.firstResponder === self)
            let zone = classifyDragZone(atViewPoint: localPoint)
            let allowImmediate = CardDragGesturePolicy.canStartImmediateDrag(zone: zone, isEditing: isEditing)
            let allowHold = CardDragGesturePolicy.canStartHoldDrag(zone: zone, isEditing: isEditing)

            if allowImmediate || allowHold {
                let startWindowPoint = event.locationInWindow
                let deadline = Date().addingTimeInterval(CardDragMetrics.holdToDragDuration)
                var shouldPassThroughToTextSelection = false
                var didReleaseAsClick = false
                var didStartCardDrag = false
                var dragStartSidebarPoint = CGPoint(
                    x: startWindowPoint.x,
                    y: window.frame.height - startWindowPoint.y
                )

                while true {
                    let remaining = deadline.timeIntervalSinceNow
                    if remaining <= 0 {
                        if allowHold {
                            didStartCardDrag = true
                        }
                        break
                    }
                    guard let nextEvent = window.nextEvent(
                        matching: [.leftMouseDragged, .leftMouseUp],
                        until: deadline,
                        inMode: .eventTracking,
                        dequeue: true
                    ) else {
                        if allowHold {
                            didStartCardDrag = true
                        }
                        break
                    }

                    if nextEvent.type == .leftMouseUp {
                        didReleaseAsClick = true
                        break
                    }

                    if nextEvent.type == .leftMouseDragged {
                        let current = nextEvent.locationInWindow
                        let dist = hypot(current.x - startWindowPoint.x, current.y - startWindowPoint.y)
                        if dist >= CardDragMetrics.dragMovementThreshold {
                            if allowImmediate {
                                dragStartSidebarPoint = CGPoint(
                                    x: current.x,
                                    y: window.frame.height - current.y
                                )
                                didStartCardDrag = true
                            } else {
                                shouldPassThroughToTextSelection = true
                            }
                            break
                        }
                    }
                }

                if didStartCardDrag {
                    onCardDragInitiated(dragStartSidebarPoint)
                    return
                }

                if didReleaseAsClick {
                    onFocusAcquired?()
                    window.makeFirstResponder(self)
                    let idx = characterIndexForInsertion(at: localPoint)
                    setSelectedRange(NSRange(location: idx, length: 0))
                    return
                }

                if shouldPassThroughToTextSelection {
                    onFocusAcquired?()
                    super.mouseDown(with: event)
                    return
                }
            }
        }

        onFocusAcquired?()
        super.mouseDown(with: event)
    }

    /// Classifies a view-coordinate pointer location inside the text view into `.titleArea`,
    /// `.emptyPadding`, or `.bodyText` for card drag initiation (`§5.6.1`).
    public func classifyDragZone(atViewPoint viewPoint: NSPoint) -> CardDragStartZone {
        guard let storage = textStorage,
              let layoutManager,
              let textContainer,
              storage.length > 0
        else {
            return .emptyPadding
        }

        layoutManager.ensureLayout(for: textContainer)
        let containerPoint = NSPoint(
            x: viewPoint.x - textContainerOrigin.x,
            y: viewPoint.y - textContainerOrigin.y
        )
        let usedRect = layoutManager.usedRect(for: textContainer)
        if containerPoint.y > usedRect.maxY + 2.0 || containerPoint.y < 0 {
            return .emptyPadding
        }

        // First line fragment (title line) is always draggable.
        let firstLineRect = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        if containerPoint.y <= firstLineRect.maxY + 2.0 {
            return .titleArea
        }

        return .bodyText
    }

    /// Hit-tests a point in view coordinates against rendered `ChecklistCheckboxAttachment` badges.
    public func checklistLineIndex(atViewPoint viewPoint: NSPoint) -> Int? {
        guard editMode == .rendered,
              let storage = textStorage,
              let layoutManager,
              let textContainer,
              storage.length > 0
        else {
            return nil
        }

        let containerPoint = NSPoint(
            x: viewPoint.x - textContainerOrigin.x,
            y: viewPoint.y - textContainerOrigin.y
        )
        let fullRange = NSRange(location: 0, length: storage.length)
        var hitLine: Int?

        storage.enumerateAttribute(.attachment, in: fullRange, options: []) { value, range, stop in
            guard value is ChecklistCheckboxAttachment else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            // Expand hit area slightly around the 14pt badge for comfortable pointer clicking.
            let hitRect = rect.insetBy(dx: -5.0, dy: -4.0)
            if hitRect.contains(containerPoint) {
                hitLine = resolvedLineIndex(forCharacterLocation: range.location)
                stop.pointee = true
            }
        }
        return hitLine
    }

    /// Computes the live 0-based line index of `charLocation` in the current storage so inserting
    /// or deleting lines above a checklist during live `Rendered` editing never toggles a stale line.
    private func resolvedLineIndex(forCharacterLocation charLocation: Int) -> Int {
        guard let storage = textStorage, charLocation > 0 else { return 0 }
        let clamped = min(charLocation, storage.length)
        let prefix = (storage.string as NSString).substring(to: clamped)
        return prefix.utf16.reduce(0) { count, unit in
            count + (unit == 0x0A ? 1 : 0)
        }
    }

    /// Returns the bounding rect in view coordinates for a checkbox attachment at `charIndex`.
    public func checkboxBoundingRect(atCharacterIndex charIndex: Int) -> NSRect? {
        guard let storage = textStorage,
              let layoutManager,
              let textContainer,
              charIndex >= 0,
              charIndex < storage.length
        else {
            return nil
        }
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: charIndex, length: 1),
            actualCharacterRange: nil
        )
        let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// Hit-tests a point in view coordinates against rendered link / bare URL spans.
    public func linkURL(atViewPoint viewPoint: NSPoint) -> URL? {
        guard let storage = textStorage,
              let layoutManager,
              let textContainer,
              storage.length > 0
        else {
            return nil
        }

        let containerPoint = NSPoint(
            x: viewPoint.x - textContainerOrigin.x,
            y: viewPoint.y - textContainerOrigin.y
        )
        var fraction: CGFloat = 0
        let charIdx = layoutManager.characterIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceBetweenInsertionPoints: &fraction
        )
        guard charIdx < storage.length else { return nil }

        let glyphIdx = layoutManager.glyphIndexForCharacter(at: charIdx)
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIdx, length: 1),
            in: textContainer
        )
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else { return nil }

        if let urlStr = storage.attribute(.kenarLinkURL, at: charIdx, effectiveRange: nil) as? String,
           let url = URL(string: urlStr)
        {
            return url
        }
        return nil
    }

    /// Rebuilds the native accessibility toggle children for all rendered checklist items.
    internal func rebuildChecklistAccessibilityElements() {
        guard editMode == .rendered, let storage = textStorage, storage.length > 0 else {
            checklistAccessibilityElements = []
            return
        }

        var elements: [ChecklistAccessibilityElement] = []
        let fullNS = storage.string as NSString
        let fullRange = NSRange(location: 0, length: storage.length)

        storage.enumerateAttribute(.attachment, in: fullRange, options: []) { value, range, _ in
            guard let checkbox = value as? ChecklistCheckboxAttachment else { return }
            let paraRange = fullNS.paragraphRange(for: range)
            let itemSub = storage.attributedSubstring(from: paraRange)
            let label = DualModeMarkdownStyler.plainText(fromRendered: itemSub)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let liveLineIndex = resolvedLineIndex(forCharacterLocation: range.location)
            elements.append(
                ChecklistAccessibilityElement(
                    owner: self,
                    lineIndex: liveLineIndex,
                    isChecked: checkbox.isChecked,
                    itemLabel: label,
                    characterLocation: range.location
                )
            )
        }
        checklistAccessibilityElements = elements
    }
}

// MARK: - NonCapturingScrollView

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

// MARK: - DualModeMarkdownStyler

/// Applies Rust-parsed (`CoreBridge`) Markdown styling onto `DualModeNSTextView`:
/// - `Rendered` mode: replaces raw Markdown syntax with clean rendered typography, `14pt` circular
///   checkboxes, RTL/LTR hanging-indent bullets & Persian/Latin numerals, blockquote bars,
///   yellow-green highlights, `10pt` inline color swatches, accent-blue links, and `LRI`/`PDI`
///   Unicode Bidi Isolates — with zero `0.1pt` hidden-syntax phantom characters.
/// - `MarkdownFormat` mode: displays exact raw Markdown with readable syntax coloring and strict
///   per-line RTL/LTR paragraph direction.
@MainActor
public enum DualModeMarkdownStyler {
    private static let headingScales: [Int: CGFloat] = [
        1: 1.26,
        2: 1.16,
        3: 1.08,
        4: 1.04,
        5: 1.00,
        6: 0.95,
    ]

    public static func applyStyling(
        to textView: DualModeNSTextView,
        markdown: String? = nil,
        mode: BlockEditMode,
        pairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint = .none,
        isDarkMode: Bool = false,
        numeralKind: NumeralKind = .persian,
        searchQuery: String = ""
    ) {
        guard let storage = textView.textStorage else { return }

        let rawMarkdown: String
        if let markdown {
            rawMarkdown = markdown
        } else if storage.string != textView.lastStyledStorageString {
            rawMarkdown = storage.string
        } else {
            rawMarkdown = textView.sourceMarkdown
        }

        textView.editMode = mode
        textView.activeTint = tint
        textView.isDarkMode = isDarkMode
        textView.sourceMarkdown = rawMarkdown

        let doc = parseMarkdownSpans(markdown: rawMarkdown)
        let baseFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride
        )

        if mode == .rendered {
            let rendered = buildRenderedAttributedString(
                rawMarkdown: rawMarkdown,
                doc: doc,
                pairing: pairing,
                blockOverride: blockOverride,
                effectiveDirection: effectiveDirection,
                tint: tint,
                isDarkMode: isDarkMode,
                numeralKind: numeralKind
            )
            storage.beginEditing()
            storage.setAttributedString(rendered)
            applySearchHighlights(to: storage, query: searchQuery, isDarkMode: isDarkMode)
            storage.endEditing()
            textView.lastStyledStorageString = storage.string
            textView.rebuildChecklistAccessibilityElements()
        } else {
            let styled = buildMarkdownFormatAttributedString(
                rawMarkdown: rawMarkdown,
                doc: doc,
                pairing: pairing,
                blockOverride: blockOverride,
                effectiveDirection: effectiveDirection,
                tint: tint,
                isDarkMode: isDarkMode
            )
            storage.beginEditing()
            storage.setAttributedString(styled)
            applySearchHighlights(to: storage, query: searchQuery, isDarkMode: isDarkMode)
            storage.endEditing()
            textView.lastStyledStorageString = storage.string
            textView.checklistAccessibilityElements = []
        }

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
        textView.needsDisplay = true
    }

    private static func applySearchHighlights(
        to attributed: NSMutableAttributedString,
        query: String,
        isDarkMode: Bool
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, attributed.length > 0 else { return }

        let nsString = attributed.string as NSString
        let highlightColor = KenarPalette.searchMatchNSColor(isDarkMode: isDarkMode)
        var searchLocation = 0
        while searchLocation < nsString.length {
            let remaining = NSRange(location: searchLocation, length: nsString.length - searchLocation)
            let found = nsString.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive], range: remaining)
            guard found.location != NSNotFound, found.length > 0 else { break }
            attributed.addAttributes(
                [
                    .backgroundColor: highlightColor,
                    .kenarSearchMatch: true,
                ],
                range: found
            )
            searchLocation = found.location + found.length
        }
    }

    // MARK: - Rendered AttributedString Builder (Zero Hidden-Syntax Hack)

    private static func buildRenderedAttributedString(
        rawMarkdown: String,
        doc: MarkdownDocumentSpans,
        pairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint,
        isDarkMode: Bool,
        numeralKind: NumeralKind
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let rawNS = rawMarkdown as NSString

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
        let boldItalicFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            bold: true,
            italic: true
        )
        let monoFont = FontCascadeManager.shared.cascadedFont(
            pairing: pairing,
            blockOverride: blockOverride,
            sizeScale: 0.93,
            monospaced: true
        )
        let highlightColor = KenarPalette.highlightNSColor(isDarkMode: isDarkMode)
        let explicitDirection = blockOverride?.writingDirection ?? pairing.writingDirection

        var styledFirstLine = false
        var emittedAnyLine = false

        for line in doc.lines {
            // Omit ``` fence delimiters completely in Rendered mode.
            if case .codeFenceDelimiter = line.kind {
                continue
            }

            if emittedAnyLine {
                result.append(NSAttributedString(string: "\n"))
            }
            emittedAnyLine = true

            let lineDir = resolvedLineDirection(
                line: line,
                explicitDirection: explicitDirection,
                effectiveDirection: effectiveDirection
            )
            let isRTL = lineDir == .rightToLeft
            let levelIndent = CGFloat(line.indentSpaces / 2) * 14.0

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = CGFloat(pairing.lineSpacing)
            paragraph.paragraphSpacing = KenarTypographyMetrics.paragraphSpacing
            paragraph.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
            paragraph.alignment = isRTL ? .right : .left

            let lineRendered = NSMutableAttributedString()
            var lineBaseFont = baseFont
            var lineBaseColor = NSColor.labelColor
            var isTitleLine = false
            var blockMeta = RenderedBlockMetaBox(.paragraph)
            var extraLineAttrs: [NSAttributedString.Key: Any] = [:]

            switch line.kind {
            case .blank:
                break

            case .codeFenceDelimiter:
                break

            case .codeFenceBody:
                lineBaseFont = monoFont
                lineBaseColor = NSColor.labelColor.withAlphaComponent(0.92)
                blockMeta = RenderedBlockMetaBox(.codeFenceBody)
                extraLineAttrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(isDarkMode ? 0.09 : 0.05)

            case .heading(let level):
                let lvl = Int(level)
                blockMeta = RenderedBlockMetaBox(.heading(level: lvl))
                if !styledFirstLine {
                    styledFirstLine = true
                    isTitleLine = true
                    lineBaseFont = titleFont
                    lineBaseColor = titleColor
                } else {
                    let scale = headingScales[lvl] ?? 1.0
                    lineBaseFont = FontCascadeManager.shared.cascadedFont(
                        pairing: pairing,
                        blockOverride: blockOverride,
                        sizeScale: scale,
                        bold: true
                    )
                }

            case .checklist(let checked, let bullet):
                let markerGap: CGFloat = 22.0
                paragraph.firstLineHeadIndent = levelIndent
                paragraph.headIndent = levelIndent + markerGap
                paragraph.tabStops = [
                    NSTextTab(textAlignment: isRTL ? .right : .left, location: levelIndent + markerGap),
                ]
                blockMeta = RenderedBlockMetaBox(
                    .checklist(
                        checked: checked,
                        bullet: bullet,
                        indentSpaces: Int(line.indentSpaces),
                        lineIndex: Int(line.lineIndex)
                    )
                )
                let attachment = ChecklistCheckboxAttachment(
                    isChecked: checked,
                    lineIndex: Int(line.lineIndex),
                    bullet: bullet,
                    indentSpaces: Int(line.indentSpaces),
                    tint: tint,
                    isDarkMode: isDarkMode,
                    capHeight: baseFont.capHeight
                )
                let prefix = NSMutableAttributedString(attachment: attachment)
                prefix.append(NSAttributedString(string: "\t"))
                prefix.addAttributes(
                    [
                        .font: baseFont,
                        .paragraphStyle: paragraph,
                        .kenarSynthesizedPrefix: true,
                        .kenarBlockMeta: blockMeta,
                    ],
                    range: NSRange(location: 0, length: prefix.length)
                )
                lineRendered.append(prefix)
                // Checked items keep normal body text with NO strikethrough (spec §5.3).

            case .unorderedList(let bullet):
                let markerGap: CGFloat = 18.0
                paragraph.firstLineHeadIndent = levelIndent
                paragraph.headIndent = levelIndent + markerGap
                paragraph.tabStops = [
                    NSTextTab(textAlignment: isRTL ? .right : .left, location: levelIndent + markerGap),
                ]
                blockMeta = RenderedBlockMetaBox(
                    .unorderedList(bullet: bullet, indentSpaces: Int(line.indentSpaces))
                )
                let bulletStr = NSAttributedString(
                    string: "•\t",
                    attributes: [
                        .font: boldFont,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: paragraph,
                        .kenarSynthesizedPrefix: true,
                        .kenarBlockMeta: blockMeta,
                    ]
                )
                lineRendered.append(bulletStr)

            case .orderedList(let number):
                let markerGap: CGFloat = 24.0
                paragraph.firstLineHeadIndent = levelIndent
                paragraph.headIndent = levelIndent + markerGap
                paragraph.tabStops = [
                    NSTextTab(textAlignment: isRTL ? .right : .left, location: levelIndent + markerGap),
                ]
                blockMeta = RenderedBlockMetaBox(
                    .orderedList(number: Int(number), indentSpaces: Int(line.indentSpaces))
                )
                let formattedNumber = formatNumerals(text: "\(number)", kind: numeralKind)
                let numberStr = NSAttributedString(
                    string: "\(formattedNumber).\t",
                    attributes: [
                        .font: baseFont,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: paragraph,
                        .kenarSynthesizedPrefix: true,
                        .kenarBlockMeta: blockMeta,
                    ]
                )
                lineRendered.append(numberStr)

            case .blockquote(let depth):
                let depthInt = max(1, Int(depth))
                let barInset = 12.0 + levelIndent + CGFloat(depthInt - 1) * 8.0
                paragraph.firstLineHeadIndent = barInset
                paragraph.headIndent = barInset
                lineBaseColor = NSColor.labelColor.withAlphaComponent(0.84)
                blockMeta = RenderedBlockMetaBox(
                    .blockquote(depth: depthInt, indentSpaces: Int(line.indentSpaces))
                )
                extraLineAttrs[.kenarBlockquoteDepth] = depthInt
                extraLineAttrs[.kenarBlockquoteIndent] = levelIndent

            case .paragraph:
                if !styledFirstLine && line.contentLen > 0 {
                    styledFirstLine = true
                    isTitleLine = true
                    lineBaseFont = titleFont
                    lineBaseColor = titleColor
                }
            }

            // Build visible content from `contentStart..<contentEnd` omitting delimiters,
            // replacing `#rrggbb` with 10pt swatch dots, and wrapping code/URLs/swatches in LRI/PDI.
            let contentRendered = renderLineContent(
                rawNS: rawNS,
                line: line,
                baseFont: lineBaseFont,
                baseColor: lineBaseColor,
                boldFont: isTitleLine ? titleFont : boldFont,
                italicFont: italicFont,
                boldItalicFont: isTitleLine ? titleFont : boldItalicFont,
                monoFont: monoFont,
                highlightColor: highlightColor,
                isDarkMode: isDarkMode,
                paragraph: paragraph,
                blockMeta: blockMeta,
                extraLineAttrs: extraLineAttrs
            )
            lineRendered.append(contentRendered)

            // Ensure even empty lines carry paragraph style and block metadata.
            if lineRendered.length > 0 {
                lineRendered.addAttribute(
                    .paragraphStyle,
                    value: paragraph,
                    range: NSRange(location: 0, length: lineRendered.length)
                )
                lineRendered.addAttribute(
                    .kenarBlockMeta,
                    value: blockMeta,
                    range: NSRange(location: 0, length: lineRendered.length)
                )
                for (k, v) in extraLineAttrs {
                    lineRendered.addAttribute(k, value: v, range: NSRange(location: 0, length: lineRendered.length))
                }
            }

            result.append(lineRendered)
        }

        return result
    }

    private static func renderLineContent(
        rawNS: NSString,
        line: MarkdownParsedLine,
        baseFont: NSFont,
        baseColor: NSColor,
        boldFont: NSFont,
        italicFont: NSFont,
        boldItalicFont: NSFont,
        monoFont: NSFont,
        highlightColor: NSColor,
        isDarkMode: Bool,
        paragraph: NSParagraphStyle,
        blockMeta: RenderedBlockMetaBox,
        extraLineAttrs: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let contentStart = Int(line.contentStart)
        let contentLen = Int(line.contentLen)
        guard contentLen > 0, contentStart + contentLen <= rawNS.length else {
            return NSAttributedString()
        }
        let contentEnd = contentStart + contentLen

        // Track omitted delimiter indices and swatch replacements relative to `contentStart`.
        var omitted = [Bool](repeating: false, count: contentLen)
        var swatchAtLocalOffset: [Int: (hex: String, length: Int)] = [:]
        var isolateStarts = Set<Int>()
        var isolateEnds = Set<Int>()

        for span in line.spans {
            let fStart = Int(span.fullStart) - contentStart
            let fEnd = fStart + Int(span.fullLen)
            let cStart = Int(span.contentStart) - contentStart
            let cEnd = cStart + Int(span.contentLen)
            guard fStart >= 0, fEnd <= contentLen, cStart >= fStart, cEnd <= fEnd else { continue }

            switch span.kind {
            case .colorSwatch(let hex):
                swatchAtLocalOffset[fStart] = (hex: hex, length: fEnd - fStart)
                for idx in fStart..<fEnd {
                    omitted[idx] = true
                }
            case .code, .bareUrl:
                for idx in fStart..<cStart { omitted[idx] = true }
                for idx in cEnd..<fEnd { omitted[idx] = true }
                if cEnd > cStart {
                    isolateStarts.insert(cStart)
                    isolateEnds.insert(cEnd)
                }
            case .bold, .italic, .highlight, .strikethrough, .link:
                for idx in fStart..<cStart { omitted[idx] = true }
                for idx in cEnd..<fEnd { omitted[idx] = true }
            }
        }

        // Emit visible UTF-16 characters and record mapping from local content offset -> rendered offset.
        let rendered = NSMutableAttributedString()
        var localToRenderedStart = [Int](repeating: -1, count: contentLen + 1)
        var localToRenderedEnd = [Int](repeating: -1, count: contentLen + 1)

        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraph,
            .kenarBlockMeta: blockMeta,
        ]
        for (k, v) in extraLineAttrs {
            baseAttrs[k] = v
        }

        var localIdx = 0
        while localIdx < contentLen {
            if let swatch = swatchAtLocalOffset[localIdx] {
                localToRenderedStart[localIdx] = rendered.length
                rendered.append(NSAttributedString(string: KenarBidiIsolate.lri, attributes: baseAttrs))
                let attachment = ColorSwatchAttachment(hex: swatch.hex, capHeight: baseFont.capHeight)
                let swatchAttr = NSMutableAttributedString(attachment: attachment)
                swatchAttr.addAttributes(baseAttrs, range: NSRange(location: 0, length: swatchAttr.length))
                rendered.append(swatchAttr)
                rendered.append(NSAttributedString(string: KenarBidiIsolate.pdi, attributes: baseAttrs))
                localToRenderedEnd[localIdx + swatch.length] = rendered.length
                localIdx += swatch.length
                continue
            }

            if omitted[localIdx] {
                localIdx += 1
                continue
            }

            if isolateStarts.contains(localIdx) {
                rendered.append(NSAttributedString(string: KenarBidiIsolate.lri, attributes: baseAttrs))
            }

            let absIdx = contentStart + localIdx
            let charRange = rawNS.rangeOfComposedCharacterSequence(at: absIdx)
            let clampedLen = min(charRange.length, contentEnd - absIdx)
            let piece = rawNS.substring(with: NSRange(location: absIdx, length: clampedLen))

            let startOut = rendered.length
            rendered.append(NSAttributedString(string: piece, attributes: baseAttrs))
            let endOut = rendered.length

            for step in 0..<clampedLen where (localIdx + step) < contentLen {
                if localToRenderedStart[localIdx + step] == -1 {
                    localToRenderedStart[localIdx + step] = startOut
                }
                localToRenderedEnd[localIdx + step + 1] = endOut
            }

            localIdx += clampedLen

            if isolateEnds.contains(localIdx) {
                rendered.append(NSAttributedString(string: KenarBidiIsolate.pdi, attributes: baseAttrs))
            }
        }

        // Apply inline span attributes onto their exact rendered ranges.
        // Track bold/italic flags per rendered UTF-16 unit so nested bold+italic composes cleanly.
        var isBoldAt = [Bool](repeating: false, count: rendered.length)
        var isItalicAt = [Bool](repeating: false, count: rendered.length)

        for span in line.spans {
            if case .colorSwatch = span.kind { continue }
            let cStart = Int(span.contentStart) - contentStart
            let cEnd = cStart + Int(span.contentLen)
            guard cStart >= 0, cEnd <= contentLen, cEnd > cStart else { continue }

            // Find first and last rendered positions inside [cStart, cEnd).
            var rStart: Int?
            var rEnd: Int?
            for idx in cStart..<cEnd {
                let s = localToRenderedStart[idx]
                if s >= 0 {
                    rStart = rStart.map { min($0, s) } ?? s
                }
                let e = localToRenderedEnd[idx + 1]
                if e >= 0 {
                    rEnd = rEnd.map { max($0, e) } ?? e
                }
            }
            guard let start = rStart, let end = rEnd, end > start else { continue }
            let targetRange = NSRange(location: start, length: end - start)

            switch span.kind {
            case .bold:
                for pos in start..<end { isBoldAt[pos] = true }
                rendered.addAttribute(.kenarInlineBold, value: true, range: targetRange)
            case .italic:
                for pos in start..<end { isItalicAt[pos] = true }
                rendered.addAttribute(.kenarInlineItalic, value: true, range: targetRange)
                case .code:
                rendered.addAttributes(
                    [
                        .font: monoFont,
                        .backgroundColor: NSColor.labelColor.withAlphaComponent(isDarkMode ? 0.12 : 0.07),
                        .kenarInlineCode: true,
                    ],
                    range: targetRange
                )
            case .highlight:
                rendered.addAttributes(
                    [
                        .backgroundColor: highlightColor,
                        .kenarInlineHighlight: true,
                    ],
                    range: targetRange
                )
            case .strikethrough:
                rendered.addAttributes(
                    [
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .kenarInlineStrikethrough: true,
                    ],
                    range: targetRange
                )
            case .link(let url):
                rendered.addAttributes(
                    [
                        .foregroundColor: NSColor.controlAccentColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .kenarLinkURL: url,
                        .kenarIsBareURL: false,
                    ],
                    range: targetRange
                )
            case .bareUrl(let url):
                rendered.addAttributes(
                    [
                        .foregroundColor: NSColor.controlAccentColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .kenarLinkURL: url,
                        .kenarIsBareURL: true,
                    ],
                    range: targetRange
                )
            case .colorSwatch:
                break
            }
        }

        // Apply composed bold / italic / bold+italic fonts without overriding inline code monospace.
        // Avoid synthetic slant on Arabic/Persian script runs (rtl.md: Arabic/Persian has no italic).
        let renderedNS = rendered.string as NSString
        var pos = 0
        while pos < rendered.length {
            let b = isBoldAt[pos]
            let it = isItalicAt[pos]
            let isCode = (rendered.attribute(.kenarInlineCode, at: pos, effectiveRange: nil) as? Bool) == true
            if !isCode && (b || it) {
                var runEnd = pos + 1
                while runEnd < rendered.length
                    && isBoldAt[runEnd] == b
                    && isItalicAt[runEnd] == it
                    && ((rendered.attribute(.kenarInlineCode, at: runEnd, effectiveRange: nil) as? Bool) != true)
                {
                    runEnd += 1
                }
                let runRange = NSRange(location: pos, length: runEnd - pos)
                let runText = renderedNS.substring(with: runRange)
                let hasArabicOrPersian = runText.unicodeScalars.contains { scalar in
                    let v = scalar.value
                    return (0x0600...0x06FF).contains(v)
                        || (0x0750...0x077F).contains(v)
                        || (0x08A0...0x08FF).contains(v)
                        || (0xFB50...0xFDFF).contains(v)
                        || (0xFE70...0xFEFF).contains(v)
                }
                let chosenFont: NSFont = switch (b, it, hasArabicOrPersian) {
                case (true, true, false): boldItalicFont
                case (true, true, true): boldFont
                case (true, false, _): boldFont
                case (false, true, false): italicFont
                case (false, true, true): baseFont
                default: baseFont
                }
                rendered.addAttribute(.font, value: chosenFont, range: runRange)
                if !b && it && hasArabicOrPersian {
                    rendered.addAttribute(
                        .foregroundColor,
                        value: baseColor.withAlphaComponent(0.78),
                        range: runRange
                    )
                }
                pos = runEnd
            } else {
                pos += 1
            }
        }

        return rendered
    }

    // MARK: - MarkdownFormat AttributedString Builder (Raw Syntax Visible)

    private static func buildMarkdownFormatAttributedString(
        rawMarkdown: String,
        doc: MarkdownDocumentSpans,
        pairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint,
        isDarkMode: Bool
    ) -> NSAttributedString {
        let styled = NSMutableAttributedString(string: rawMarkdown)
        let fullRange = NSRange(location: 0, length: styled.length)
        guard fullRange.length > 0 else { return styled }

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
        let highlightColor = KenarPalette.highlightNSColor(isDarkMode: isDarkMode)
        let explicitDirection = blockOverride?.writingDirection ?? pairing.writingDirection

        styled.setAttributes(
            [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor,
            ],
            range: fullRange
        )

        var styledFirstLine = false

        for line in doc.lines {
            let lineRange = NSRange(location: Int(line.lineStart), length: Int(line.lineLen))
            guard lineRange.length > 0, lineRange.location + lineRange.length <= styled.length else {
                continue
            }

            let lineDir = resolvedLineDirection(
                line: line,
                explicitDirection: explicitDirection,
                effectiveDirection: effectiveDirection
            )
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = CGFloat(pairing.lineSpacing)
            paragraph.paragraphSpacing = KenarTypographyMetrics.paragraphSpacing
            if lineDir == .rightToLeft {
                paragraph.baseWritingDirection = .rightToLeft
                paragraph.alignment = .right
            } else {
                paragraph.baseWritingDirection = .leftToRight
                paragraph.alignment = .left
            }
            styled.addAttribute(.paragraphStyle, value: paragraph, range: lineRange)

            let prefixRange = NSRange(location: Int(line.prefixStart), length: Int(line.prefixLen))
            var isTitleLine = false

            switch line.kind {
            case .codeFenceDelimiter:
                styled.addAttributes(
                    [.font: monoFont, .foregroundColor: NSColor.tertiaryLabelColor],
                    range: lineRange
                )
                continue
            case .codeFenceBody:
                styled.addAttributes(
                    [
                        .font: monoFont,
                        .foregroundColor: NSColor.labelColor.withAlphaComponent(0.92),
                        .backgroundColor: NSColor.labelColor.withAlphaComponent(isDarkMode ? 0.09 : 0.05),
                    ],
                    range: lineRange
                )
                continue
            case .heading(let level):
                if !styledFirstLine {
                    styledFirstLine = true
                    isTitleLine = true
                    styled.addAttributes([.font: titleFont, .foregroundColor: titleColor], range: lineRange)
                } else {
                    let scale = headingScales[Int(level)] ?? 1.0
                    let headingFont = FontCascadeManager.shared.cascadedFont(
                        pairing: pairing,
                        blockOverride: blockOverride,
                        sizeScale: scale,
                        bold: true
                    )
                    styled.addAttribute(.font, value: headingFont, range: lineRange)
                }
                if prefixRange.length > 0 {
                    styled.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: prefixRange)
                }
            case .checklist, .unorderedList, .orderedList, .blockquote:
                if prefixRange.length > 0 {
                    styled.addAttributes(
                        [.font: monoFont, .foregroundColor: NSColor.tertiaryLabelColor],
                        range: prefixRange
                    )
                }
            case .paragraph:
                if !styledFirstLine && line.contentLen > 0 {
                    styledFirstLine = true
                    isTitleLine = true
                    styled.addAttributes([.font: titleFont, .foregroundColor: titleColor], range: lineRange)
                }
            case .blank:
                break
            }

            for span in line.spans {
                let fStart = Int(span.fullStart)
                let fEnd = fStart + Int(span.fullLen)
                let cStart = Int(span.contentStart)
                let cEnd = cStart + Int(span.contentLen)
                guard fStart >= 0, fEnd <= styled.length else { continue }
                let contentRange = NSRange(location: cStart, length: cEnd - cStart)

                if cStart > fStart {
                    styled.addAttribute(
                        .foregroundColor,
                        value: NSColor.tertiaryLabelColor,
                        range: NSRange(location: fStart, length: cStart - fStart)
                    )
                }
                if fEnd > cEnd {
                    styled.addAttribute(
                        .foregroundColor,
                        value: NSColor.tertiaryLabelColor,
                        range: NSRange(location: cEnd, length: fEnd - cEnd)
                    )
                }

                switch span.kind {
                case .bold:
                    if !isTitleLine {
                        styled.addAttribute(.font, value: boldFont, range: contentRange)
                    }
                case .italic:
                    styled.addAttribute(.font, value: italicFont, range: contentRange)
                case .code:
                    styled.addAttributes(
                        [
                            .font: monoFont,
                            .backgroundColor: NSColor.labelColor.withAlphaComponent(isDarkMode ? 0.12 : 0.07),
                        ],
                        range: contentRange
                    )
                case .highlight:
                    styled.addAttribute(.backgroundColor, value: highlightColor, range: contentRange)
                case .strikethrough:
                    styled.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: contentRange)
                case .link(let url), .bareUrl(let url):
                    styled.addAttributes(
                        [
                            .foregroundColor: NSColor.controlAccentColor,
                            .underlineStyle: NSUnderlineStyle.single.rawValue,
                            .kenarLinkURL: url,
                        ],
                        range: contentRange
                    )
                case .colorSwatch:
                    styled.addAttribute(.font, value: monoFont, range: contentRange)
                }
            }
        }

        return styled
    }

    // MARK: - Plain-Text Extraction & Markdown Round-Trip Serialization

    /// Extracts clean plain text from a `Rendered` `NSAttributedString` selection:
    /// - Omits synthesized list/checklist prefixes (bullets, numerals, checkboxes)
    /// - Emits exact `#rrggbb` hex text for `ColorSwatchAttachment` dots
    /// - Strips `LRI`/`PDI` Unicode Bidi Isolates
    public static func plainText(fromRendered attributed: NSAttributedString) -> String {
        guard attributed.length > 0 else { return "" }
        let fullNS = attributed.string as NSString
        var out = ""
        let fullRange = NSRange(location: 0, length: attributed.length)

        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            if (attrs[.kenarSynthesizedPrefix] as? Bool) == true {
                return
            }
            if let swatch = attrs[.attachment] as? ColorSwatchAttachment {
                out.append(swatch.hex)
                return
            }
            if attrs[.attachment] is ChecklistCheckboxAttachment {
                return
            }
            let chunk = fullNS.substring(with: range)
            out.append(KenarBidiIsolate.strip(from: chunk))
        }
        return out
    }

    /// Serializes a live-edited `Rendered` `NSTextStorage` back into raw Markdown so edits in
    /// `Rendered` mode persist losslessly to the Rust core.
    public static func serializeRenderedToMarkdown(_ attributed: NSAttributedString) -> String {
        guard attributed.length > 0 else { return "" }
        let fullNS = attributed.string as NSString
        var linesOut: [String] = []
        var inCodeFence = false
        var cursor = 0

        while cursor < fullNS.length {
            let lineRange = fullNS.lineRange(for: NSRange(location: cursor, length: 0))
            let hasTrailingNewline = lineRange.length > 0
                && fullNS.character(at: lineRange.location + lineRange.length - 1) == 0x0A
            let contentRange = NSRange(
                location: lineRange.location,
                length: max(0, lineRange.length - (hasTrailingNewline ? 1 : 0))
            )

            let meta = contentRange.length > 0
                ? (attributed.attribute(.kenarBlockMeta, at: contentRange.location, effectiveRange: nil) as? RenderedBlockMetaBox)?.kind
                : nil

            let isCodeLine: Bool
            if case .codeFenceBody = meta {
                isCodeLine = true
            } else {
                isCodeLine = false
            }

            if isCodeLine && !inCodeFence {
                linesOut.append("```")
                inCodeFence = true
            } else if !isCodeLine && inCodeFence {
                linesOut.append("```")
                inCodeFence = false
            }

            let prefix: String
            switch meta {
            case .heading(let level):
                prefix = String(repeating: "#", count: max(1, min(6, level))) + " "
            case .checklist(let checked, let bullet, let indentSpaces, _):
                let indent = String(repeating: " ", count: indentSpaces)
                prefix = "\(indent)\(bullet) [\(checked ? "x" : " ")] "
            case .unorderedList(let bullet, let indentSpaces):
                let indent = String(repeating: " ", count: indentSpaces)
                prefix = "\(indent)\(bullet) "
            case .orderedList(let number, let indentSpaces):
                let indent = String(repeating: " ", count: indentSpaces)
                prefix = "\(indent)\(number). "
            case .blockquote(let depth, let indentSpaces):
                let indent = String(repeating: " ", count: indentSpaces)
                prefix = indent + String(repeating: "> ", count: max(1, depth))
            case .codeFenceBody, .paragraph, .none:
                prefix = ""
            }

            let body = serializeInlineLine(attributed, range: contentRange)
            linesOut.append(prefix + body)

            cursor = lineRange.location + lineRange.length
            if hasTrailingNewline && cursor == fullNS.length {
                linesOut.append("")
            }
        }

        if inCodeFence {
            linesOut.append("```")
        }

        return linesOut.joined(separator: "\n")
    }

    private static func serializeInlineLine(_ attributed: NSAttributedString, range: NSRange) -> String {
        guard range.length > 0 else { return "" }
        let fullNS = attributed.string as NSString
        var out = ""

        attributed.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            if (attrs[.kenarSynthesizedPrefix] as? Bool) == true {
                return
            }
            if let swatch = attrs[.attachment] as? ColorSwatchAttachment {
                out.append(swatch.hex)
                return
            }
            if attrs[.attachment] is ChecklistCheckboxAttachment {
                return
            }

            let text = KenarBidiIsolate.strip(from: fullNS.substring(with: subRange))
            guard !text.isEmpty else { return }

            if (attrs[.kenarInlineCode] as? Bool) == true {
                out.append("`\(text)`")
                return
            }

            var wrapped = text
            if (attrs[.kenarInlineItalic] as? Bool) == true {
                wrapped = "*\(wrapped)*"
            }
            if (attrs[.kenarInlineBold] as? Bool) == true {
                wrapped = "**\(wrapped)**"
            }
            if (attrs[.kenarInlineStrikethrough] as? Bool) == true {
                wrapped = "~~\(wrapped)~~"
            }
            if (attrs[.kenarInlineHighlight] as? Bool) == true {
                wrapped = "==\(wrapped)=="
            }
            if let url = attrs[.kenarLinkURL] as? String {
                let isBare = (attrs[.kenarIsBareURL] as? Bool) == true
                if isBare {
                    wrapped = text
                } else {
                    wrapped = "[\(wrapped)](\(url))"
                }
            }
            out.append(wrapped)
        }
        return out
    }

    private static func resolvedLineDirection(
        line: MarkdownParsedLine,
        explicitDirection: WritingDirection,
        effectiveDirection: WritingDirection
    ) -> WritingDirection {
        switch line.kind {
        case .codeFenceDelimiter, .codeFenceBody:
            return .leftToRight
        default:
            break
        }
        if explicitDirection != .auto {
            return explicitDirection
        }
        if line.detectedDirection != .auto {
            return line.detectedDirection
        }
        return effectiveDirection
    }
}

// MARK: - SwiftUI Wrapper

/// Corner excluded from the top line of `DualModeNSTextView` so the card's pin button
/// never overlaps the note title in LTR, RTL, or mixed-locale notes.
public enum PinExclusionCorner: Equatable, Sendable {
    case none
    case topLeft
    case topRight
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
    public let numeralKind: NumeralKind
    public let searchQuery: String
    public let isBlockFocused: Bool
    public let isOverflowing: Bool
    public let availableWidth: CGFloat
    public let pinExclusionCorner: PinExclusionCorner
    public let shouldAcquireFirstResponder: Bool
    public let onIntrinsicHeightChanged: (CGFloat) -> Void
    public let onFocusAcquired: () -> Void
    public let onFocusEnded: () -> Void
    public let onEditorFocusConsumed: () -> Void
    public let onMarkdownChanged: (String) -> Void
    public let onToggleChecklistLine: (UInt32) -> Void
    public let onCardDragInitiated: ((CGPoint) -> Void)?

    public init(
        markdown: String,
        editMode: BlockEditMode,
        globalPairing: FontPairing,
        blockOverride: BlockFontOverride?,
        effectiveDirection: WritingDirection,
        tint: AccentTint = .none,
        isDarkMode: Bool = false,
        numeralKind: NumeralKind = .persian,
        searchQuery: String = "",
        isBlockFocused: Bool,
        isOverflowing: Bool = false,
        availableWidth: CGFloat = 260,
        pinExclusionCorner: PinExclusionCorner = .none,
        shouldAcquireFirstResponder: Bool = false,
        onIntrinsicHeightChanged: @escaping (CGFloat) -> Void = { _ in },
        onFocusAcquired: @escaping () -> Void,
        onFocusEnded: @escaping () -> Void = {},
        onEditorFocusConsumed: @escaping () -> Void = {},
        onMarkdownChanged: @escaping (String) -> Void,
        onToggleChecklistLine: @escaping (UInt32) -> Void,
        onCardDragInitiated: ((CGPoint) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.editMode = editMode
        self.globalPairing = globalPairing
        self.blockOverride = blockOverride
        self.effectiveDirection = effectiveDirection
        self.tint = tint
        self.isDarkMode = isDarkMode
        self.numeralKind = numeralKind
        self.searchQuery = searchQuery
        self.isBlockFocused = isBlockFocused
        self.isOverflowing = isOverflowing
        self.availableWidth = availableWidth
        self.pinExclusionCorner = pinExclusionCorner
        self.shouldAcquireFirstResponder = shouldAcquireFirstResponder
        self.onIntrinsicHeightChanged = onIntrinsicHeightChanged
        self.onFocusAcquired = onFocusAcquired
        self.onFocusEnded = onFocusEnded
        self.onEditorFocusConsumed = onEditorFocusConsumed
        self.onMarkdownChanged = onMarkdownChanged
        self.onToggleChecklistLine = onToggleChecklistLine
        self.onCardDragInitiated = onCardDragInitiated
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NonCapturingScrollView {
        let initialWidth = max(40, availableWidth)
        let scrollView = NonCapturingScrollView(
            frame: NSRect(x: 0, y: 0, width: initialWidth, height: NoteCardLayoutMetrics.minContentHeight)
        )
        scrollView.drawsBackground = false
        scrollView.isInternalScrollEnabled = isBlockFocused && isOverflowing
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = DualModeNSTextView(
            frame: NSRect(x: 0, y: 0, width: initialWidth, height: NoteCardLayoutMetrics.minContentHeight)
        )
        // Lock in TextKit 1 layoutManager upfront before styling and geometry measurement.
        _ = textView.layoutManager
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        // Manage container width explicitly so zero-frame initial layout never collapses usedRect to 0.
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        context.coordinator.syncTextContainerGeometry(
            for: textView,
            width: initialWidth,
            pinCorner: pinExclusionCorner
        )

        textView.editMode = editMode
        textView.onFocusAcquired = onFocusAcquired
        textView.onToggleChecklistLine = onToggleChecklistLine
        textView.onCardDragInitiated = onCardDragInitiated

        DualModeMarkdownStyler.applyStyling(
            to: textView,
            markdown: markdown,
            mode: editMode,
            pairing: globalPairing,
            blockOverride: blockOverride,
            effectiveDirection: effectiveDirection,
            tint: tint,
            isDarkMode: isDarkMode,
            numeralKind: numeralKind,
            searchQuery: searchQuery
        )

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastAppliedSignature = styleSignature
        context.coordinator.lastSerializedMarkdown = markdown
        context.coordinator.lastMeasuredWidth = initialWidth
        context.coordinator.lastPinCorner = pinExclusionCorner
        context.coordinator.reportIntrinsicHeight(for: textView, width: initialWidth, async: true)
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
        textView.onCardDragInitiated = onCardDragInitiated

        let targetWidth = max(40, availableWidth)
        let signatureChanged = context.coordinator.lastAppliedSignature != styleSignature
        let externalMarkdownChanged = markdown != context.coordinator.lastSerializedMarkdown
        let widthChanged = abs(context.coordinator.lastMeasuredWidth - targetWidth) > 0.5
        let pinCornerChanged = context.coordinator.lastPinCorner != pinExclusionCorner
        let needsRestyle = signatureChanged || externalMarkdownChanged

        if widthChanged || pinCornerChanged {
            context.coordinator.syncTextContainerGeometry(
                for: textView,
                width: targetWidth,
                pinCorner: pinExclusionCorner
            )
            context.coordinator.lastPinCorner = pinExclusionCorner
        }

        // Avoid clobbering active IME/marked-text composition during Persian/CJK typing.
        if needsRestyle && !textView.hasMarkedText() {
            let selected = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            DualModeMarkdownStyler.applyStyling(
                to: textView,
                markdown: markdown,
                mode: editMode,
                pairing: globalPairing,
                blockOverride: blockOverride,
                effectiveDirection: effectiveDirection,
                tint: tint,
                isDarkMode: isDarkMode,
                numeralKind: numeralKind,
                searchQuery: searchQuery
            )
            let maxLen = textView.textStorage?.length ?? 0
            let clampedLoc = min(selected.location, maxLen)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.lastAppliedSignature = styleSignature
            context.coordinator.lastSerializedMarkdown = markdown
        }

        if needsRestyle || widthChanged || pinCornerChanged || context.coordinator.lastReportedHeight <= 0 {
            context.coordinator.lastMeasuredWidth = targetWidth
            context.coordinator.reportIntrinsicHeight(for: textView, width: targetWidth, async: true)
        }

        if shouldAcquireFirstResponder, let window = textView.window {
            let consume = onEditorFocusConsumed
            DispatchQueue.main.async {
                if window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
                consume()
            }
        }
    }

    private var styleSignature: String {
        "\(editMode)|\(globalPairing.persianFamily)|\(globalPairing.latinFamily)|\(globalPairing.fontSize)|\(globalPairing.lineSpacing)|\(globalPairing.writingDirection)|\(String(describing: blockOverride))|\(effectiveDirection)|\(tint)|\(isDarkMode)|\(numeralKind)|\(searchQuery)"
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DualModeTextView
        weak var textView: DualModeNSTextView?
        var isProgrammaticUpdate = false
        var lastAppliedSignature = ""
        var lastSerializedMarkdown = ""
        var lastMeasuredWidth: CGFloat = 0
        var lastReportedHeight: CGFloat = -1
        var lastPinCorner: PinExclusionCorner = .none

        init(parent: DualModeTextView) {
            self.parent = parent
        }

        func syncTextContainerGeometry(
            for textView: DualModeNSTextView,
            width: CGFloat,
            pinCorner: PinExclusionCorner
        ) {
            let targetWidth = max(40, width)
            if abs(textView.frame.size.width - targetWidth) > 0.5 {
                textView.frame.size.width = targetWidth
            }
            guard let textContainer = textView.textContainer else { return }
            if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
                textContainer.containerSize = NSSize(
                    width: targetWidth,
                    height: .greatestFiniteMagnitude
                )
            }

            let exW = min(NoteCardLayoutMetrics.pinExclusionWidth, targetWidth * 0.35)
            let exH = NoteCardLayoutMetrics.pinExclusionHeight
            let exclusionPaths: [NSBezierPath] = switch pinCorner {
            case .none:
                []
            case .topRight:
                [NSBezierPath(rect: NSRect(x: max(0, targetWidth - exW), y: 0, width: exW, height: exH))]
            case .topLeft:
                [NSBezierPath(rect: NSRect(x: 0, y: 0, width: exW, height: exH))]
            }
            textContainer.exclusionPaths = exclusionPaths
        }

        func reportIntrinsicHeight(for textView: DualModeNSTextView, width: CGFloat, async: Bool) {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else {
                return
            }
            let targetWidth = max(40, width)
            syncTextContainerGeometry(
                for: textView,
                width: targetWidth,
                pinCorner: parent.pinExclusionCorner
            )
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let baseFont = FontCascadeManager.shared.cascadedFont(
                pairing: parent.globalPairing,
                blockOverride: parent.blockOverride
            )
            let minSingleLine = ceil(baseFont.ascender - baseFont.descender + baseFont.leading)
            let rawMeasured = max(minSingleLine, usedRect.height)
            let measured = ceil(rawMeasured + textView.textContainerInset.height * 2 + 2)
            if abs(textView.frame.size.height - measured) > 0.5 && !parent.isOverflowing {
                textView.frame.size.height = measured
            }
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
            if let textView, parent.editMode == .rendered, !textView.hasMarkedText() {
                let updated = textView.currentMarkdown()
                isProgrammaticUpdate = true
                DualModeMarkdownStyler.applyStyling(
                    to: textView,
                    markdown: updated,
                    mode: .rendered,
                    pairing: parent.globalPairing,
                    blockOverride: parent.blockOverride,
                    effectiveDirection: parent.effectiveDirection,
                    tint: parent.tint,
                    isDarkMode: parent.isDarkMode,
                    numeralKind: parent.numeralKind,
                    searchQuery: parent.searchQuery
                )
                isProgrammaticUpdate = false
                lastSerializedMarkdown = updated
                reportIntrinsicHeight(for: textView, width: parent.availableWidth, async: false)
            }
            parent.onFocusEnded()
        }

        public func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            let updated = textView.currentMarkdown()
            textView.sourceMarkdown = updated
            lastSerializedMarkdown = updated
            parent.onMarkdownChanged(updated)

            if !textView.hasMarkedText() {
                if parent.editMode == .markdownFormat {
                    let savedSelection = textView.selectedRange()
                    isProgrammaticUpdate = true
                    DualModeMarkdownStyler.applyStyling(
                        to: textView,
                        markdown: updated,
                        mode: .markdownFormat,
                        pairing: parent.globalPairing,
                        blockOverride: parent.blockOverride,
                        effectiveDirection: parent.effectiveDirection,
                        tint: parent.tint,
                        isDarkMode: parent.isDarkMode,
                        numeralKind: parent.numeralKind,
                        searchQuery: parent.searchQuery
                    )
                    let maxLen = textView.textStorage?.length ?? 0
                    if savedSelection.location + savedSelection.length <= maxLen {
                        textView.setSelectedRange(savedSelection)
                    }
                    isProgrammaticUpdate = false
                } else {
                    textView.rebuildChecklistAccessibilityElements()
                }
                reportIntrinsicHeight(for: textView, width: parent.availableWidth, async: false)
            }
        }
    }
}
