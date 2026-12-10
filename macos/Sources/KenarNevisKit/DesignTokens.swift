import AppKit
import QuartzCore
import SwiftUI
import KenarNevisCoreBindings

/// Shared layout and hit-target metrics for the floating `EdgeSidebar` chrome (`docs/specs/edge-sidebar-shell.md`).
public enum KenarChromeMetrics {
    public static let outerInset: CGFloat = 8
    public static let cardGap: CGFloat = 8
    public static let headerHeight: CGFloat = 52
    public static let bodyCardCornerRadius: CGFloat = 20
    public static let bodyCardInnerInset: CGFloat = 12
    public static let folderRowHeight: CGFloat = 36
    public static let folderRowCornerRadius: CGFloat = 8
    public static let bottomToolbarHeight: CGFloat = 44
    public static let bottomToolbarInset: CGFloat = 8
    public static let noteCardCornerRadius: CGFloat = 16
    public static let headerButtonDiameter: CGFloat = 32
    public static let toolbarButtonDiameter: CGFloat = 32
    public static let minimumHitTarget: CGFloat = 28
    public static let chromeIconSize: CGFloat = 14
    public static let rowIconSize: CGFloat = 15
    public static let rowIconBoxWidth: CGFloat = 20

    // OpenBar & EdgeSidebar resize metrics (docs/specs/edge-sidebar-shell.md §2, §3.2, D1, D3, D6)
    public static let openBarCapsuleWidth: CGFloat = 6
    public static let openBarCapsuleHeight: CGFloat = 56
    public static let openBarOpenGap: CGFloat = 6
    public static let openBarCollapsedInset: CGFloat = 2
    public static let openBarClickThreshold: CGFloat = 4
    public static let openBarDirectionLockThreshold: CGFloat = 6
    public static let minSidebarWidth: CGFloat = 220
    public static let defaultSidebarWidth: CGFloat = 300
    public static let maxSidebarWidthFraction: CGFloat = 0.5
    public static let innerEdgeResizeHitWidth: CGFloat = 8
    public static let edgeHoverDwellSeconds: TimeInterval = 0.30
    public static let edgeHoverTriggerBand: CGFloat = 2
    public static let fileDragEdgeApproachBand: CGFloat = 16
}

/// Shared readability typography metrics across note cards and Settings.
public enum KenarTypographyMetrics {
    public static let defaultBodyFontSize: CGFloat = 14.5
    public static let cardTitleFontSize: CGFloat = 16.0
    public static let titleSizeDelta: CGFloat = 1.5
    public static let paragraphSpacing: CGFloat = 6.0
    public static let settingsHeadingFontSize: CGFloat = 15.0
    public static let settingsBodyFontSize: CGFloat = 13.0
    public static let settingsCaptionFontSize: CGFloat = 12.0
}

/// Content-driven single-column `NoteBlock` card height and square-cap metrics (spec §5.1, D7).
/// Reserves top padding, content-to-footer breathing room, and the dedicated `32pt` footer band
/// so text never overlaps footer actions or clips single-line descenders.
public enum NoteCardLayoutMetrics {
    public static let horizontalPadding: CGFloat = 16
    public static let topPadding: CGFloat = 12
    public static let bottomContentGap: CGFloat = 4
    public static let innerPadding: CGFloat = horizontalPadding
    public static let minContentHeight: CGFloat = 28
    public static let minHeight: CGFloat = topPadding + minContentHeight + bottomContentGap + NoteCardFooterMetrics.footerHeight
    public static let bottomFadeHeight: CGFloat = 28
    public static let pinExclusionWidth: CGFloat = 36
    public static let pinExclusionHeight: CGFloat = 28

    public static var totalVerticalChrome: CGFloat {
        topPadding + bottomContentGap + NoteCardFooterMetrics.footerHeight
    }

    public struct ResolvedLayout: Equatable, Sendable {
        public let cardHeight: CGFloat
        public let isOverflowing: Bool

        public init(cardHeight: CGFloat, isOverflowing: Bool) {
            self.cardHeight = cardHeight
            self.isOverflowing = isOverflowing
        }
    }

    public static func resolve(
        intrinsicContentHeight: CGFloat,
        cardWidth: CGFloat,
        verticalPadding: CGFloat = totalVerticalChrome,
        minHeight: CGFloat = minHeight
    ) -> ResolvedLayout {
        let safeWidth = max(minHeight, cardWidth)
        let naturalHeight = max(0, intrinsicContentHeight) + verticalPadding
        let isOverflowing = naturalHeight > safeWidth
        let cardHeight = min(max(naturalHeight, minHeight), safeWidth)
        return ResolvedLayout(cardHeight: cardHeight, isOverflowing: isOverflowing)
    }
}

/// Metrics and fade calculations for the dedicated `NoteBlock` Card Footer band (spec §5.4, §6.3, §6.4).
public enum NoteCardFooterMetrics {
    public static let footerHeight: CGFloat = 32
    public static let iconGlyphSize: CGFloat = 14
    public static let buttonHitTarget: CGFloat = KenarChromeMetrics.minimumHitTarget
    public static let timestampFontSize: CGFloat = 11.5
    public static let normalRevealDuration: TimeInterval = 0.14

    public struct FadeStopLocations: Equatable, Sendable {
        public let opaqueEnd: CGFloat
        public let clearStart: CGFloat
    }

    public static func revealDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? KenarMotion.reduceMotionCrossfadeDuration : normalRevealDuration
    }

    /// Computes normalized gradient stop locations (`0.0...1.0`) for the bottom-edge alpha mask
    /// on square-capped overflowing cards. Because the footer occupies its own dedicated strip
    /// below the text area, the fade always terminates cleanly at the bottom edge of the content area.
    public static func bottomFadeLocations(
        contentHeight: CGFloat,
        isFooterVisible _: Bool,
        bottomPadding _: CGFloat = NoteCardLayoutMetrics.bottomContentGap
    ) -> FadeStopLocations {
        let safeHeight = max(1.0, contentHeight)
        let clearStart: CGFloat = 1.0
        let fadeFraction = min(0.45, NoteCardLayoutMetrics.bottomFadeHeight / safeHeight)
        let opaqueEnd = max(0.0, clearStart - fadeFraction)
        return FadeStopLocations(opaqueEnd: opaqueEnd, clearStart: clearStart)
    }
}

/// Mode-aware Share payload builder adhering to ADR-0005 (`Rendered` -> plain text, `MarkdownFormat` -> raw Markdown).
public enum NoteBlockSharePayload {
    public static func text(for markdown: String, editMode: BlockEditMode) -> String {
        switch editMode {
        case .rendered:
            return markdownToPlainText(markdown: markdown)
        case .markdownFormat:
            return markdown
        }
    }
}

/// Named motion primitives adhering to Apple platform spring & accessibility conventions.
public enum KenarMotion {
    public static let panelSpringResponse: Double = 0.35
    public static let panelSpringDamping: Double = 0.88
    public static let dropGapSpringResponse: Double = 0.3
    public static let dropGapSpringDamping: Double = 0.85
    public static let reduceMotionCrossfadeDuration: TimeInterval = 0.15

    public enum PanelTransitionStyle: Equatable, Sendable {
        case spring(response: Double, damping: Double)
        case crossfade(duration: TimeInterval)
    }

    public static var panelSpring: Spring {
        Spring(response: panelSpringResponse, dampingRatio: panelSpringDamping)
    }

    public static func panelTransitionStyle(reduceMotion: Bool) -> PanelTransitionStyle {
        if reduceMotion {
            return .crossfade(duration: reduceMotionCrossfadeDuration)
        }
        return .spring(response: panelSpringResponse, damping: panelSpringDamping)
    }

    public static func dropGapTransitionStyle(reduceMotion: Bool) -> PanelTransitionStyle {
        if reduceMotion {
            return .crossfade(duration: reduceMotionCrossfadeDuration)
        }
        return .spring(response: dropGapSpringResponse, damping: dropGapSpringDamping)
    }

    public static func dropGap(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: reduceMotionCrossfadeDuration)
            : .spring(response: dropGapSpringResponse, dampingFraction: dropGapSpringDamping)
    }

    public static func tapTransition(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: reduceMotionCrossfadeDuration) : .smooth(duration: 0.32)
    }

    public static func briskControl(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: reduceMotionCrossfadeDuration) : .snappy(duration: 0.24)
    }

    public static func dragSettle(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: reduceMotionCrossfadeDuration)
            : .spring(duration: 0.34, bounce: 0.15)
    }
}

/// Interruptible 1D spring integrator driven by `KenarMotion.panelSpring` (`response 0.35, damping 0.88`).
/// Retargeting mid-flight preserves live position and velocity so show/hide reversals never jump.
public struct EdgePanelSpringState: Equatable, Sendable {
    public private(set) var position: Double
    public private(set) var velocity: Double
    public private(set) var target: Double

    private static let positionEpsilon: Double = 0.25
    private static let velocityEpsilon: Double = 1.0

    public init(position: Double, target: Double, velocity: Double = 0) {
        self.position = position
        self.target = target
        self.velocity = velocity
    }

    public var isSettled: Bool {
        abs(target - position) <= Self.positionEpsilon && abs(velocity) <= Self.velocityEpsilon
    }

    public mutating func retarget(to newTarget: Double) {
        target = newTarget
    }

    @discardableResult
    public mutating func step(deltaTime: TimeInterval) -> Double {
        let clampedDelta = max(0.0, min(deltaTime, 1.0 / 20.0))
        if clampedDelta > 0 {
            KenarMotion.panelSpring.update(
                value: &position,
                velocity: &velocity,
                target: target,
                deltaTime: clampedDelta
            )
        }
        if isSettled {
            position = target
            velocity = 0
        }
        return position
    }
}

/// Accessibility-aware surface resolution for macOS 15–25 material fallbacks and non-glass content cards.
public enum KenarSurfaceStyle {
    public enum SurfaceRole: Equatable, Sendable {
        case chromeCard
        case chromeButton
        case contentCard
        case openBar
    }

    public enum SurfaceBacking: Equatable, Sendable {
        case regularMaterial
        case thinMaterial
        case opaqueWindowBackground
        case opaqueControlBackground
    }

    public struct ResolvedFallback: Equatable, Sendable {
        public let backing: SurfaceBacking
        public let borderLineWidth: CGFloat
        public let borderOpacity: Double
        public let usesSemanticBorderEmphasis: Bool
        public let shadowOpacity: Double
    }

    public static func resolveFallback(
        role: SurfaceRole,
        reduceTransparency: Bool,
        increasedContrast: Bool
    ) -> ResolvedFallback {
        let backing: SurfaceBacking = switch (role, reduceTransparency) {
        case (.chromeCard, true):
            .opaqueWindowBackground
        case (.chromeButton, true), (.contentCard, true), (.openBar, true):
            .opaqueControlBackground
        case (.chromeButton, false):
            .thinMaterial
        case (.chromeCard, false), (.contentCard, false), (.openBar, false):
            .regularMaterial
        }

        let baseBorderWidth: CGFloat = role == .chromeCard ? 0.75 : 1.0
        let borderLineWidth: CGFloat = increasedContrast ? max(1.5, baseBorderWidth * 1.75) : baseBorderWidth
        let borderOpacity: Double = increasedContrast ? 0.65 : 0.35
        let shadowOpacity: Double = switch role {
        case .chromeCard: 0.22
        case .contentCard: 0.08
        case .chromeButton, .openBar: 0.14
        }

        return ResolvedFallback(
            backing: backing,
            borderLineWidth: borderLineWidth,
            borderOpacity: borderOpacity,
            usesSemanticBorderEmphasis: increasedContrast,
            shadowOpacity: shadowOpacity
        )
    }

    public static func borderColor(for resolved: ResolvedFallback) -> Color {
        if resolved.usesSemanticBorderEmphasis {
            return Color.primary.opacity(resolved.borderOpacity)
        }
        return Color(nsColor: .separatorColor).opacity(resolved.borderOpacity)
    }
}

/// Named 8-variant tint palette for `NoteBlock` cards with warm-paper light and graphite dark adaptations.
public enum KenarPalette {
    public static let allTints: [(tint: AccentTint, label: String)] = [
        (.none, "None"),
        (.blue, "Blue"),
        (.pink, "Pink"),
        (.green, "Green"),
        (.yellow, "Yellow"),
        (.purple, "Purple"),
        (.orange, "Orange"),
        (.gray, "Gray"),
    ]

    public static func localizedLabel(for tint: AccentTint, locale: UiLocale) -> String {
        switch locale {
        case .en:
            switch tint {
            case .none: return "None"
            case .blue: return "Blue"
            case .pink: return "Pink"
            case .green: return "Green"
            case .yellow: return "Yellow"
            case .purple: return "Purple"
            case .orange: return "Orange"
            case .gray: return "Gray"
            }
        case .fa:
            switch tint {
            case .none: return "بدون رنگ"
            case .blue: return "آبی"
            case .pink: return "صورتی"
            case .green: return "سبز"
            case .yellow: return "زرد"
            case .purple: return "بنفش"
            case .orange: return "نارنجی"
            case .gray: return "خاکستری"
            }
        }
    }

    public static func surfaceTintOpacity(
        for tint: AccentTint,
        isFocused: Bool,
        isDarkMode: Bool
    ) -> Double {
        if tint == .none {
            return isDarkMode ? (isFocused ? 0.88 : 0.78) : (isFocused ? 0.94 : 0.86)
        }
        return isDarkMode ? (isFocused ? 0.18 : 0.14) : (isFocused ? 0.16 : 0.12)
    }

    public static func cardFill(
        for tint: AccentTint,
        isFocused: Bool,
        colorScheme: ColorScheme = .light
    ) -> Color {
        let isDark = colorScheme == .dark
        let opacity = surfaceTintOpacity(for: tint, isFocused: isFocused, isDarkMode: isDark)
        if tint == .none {
            // Warm ivory paper on light mode; quiet graphite step on dark mode.
            return isDark
                ? Color(red: 0.118, green: 0.118, blue: 0.126).opacity(opacity)
                : Color(red: 0.992, green: 0.986, blue: 0.973).opacity(opacity)
        }
        return accentDot(for: tint).opacity(opacity)
    }

    public static func titleNSColor(for tint: AccentTint, isDarkMode: Bool) -> NSColor {
        if isDarkMode {
            switch tint {
            case .none:
                return NSColor(srgbRed: 0.94, green: 0.93, blue: 0.91, alpha: 1.0)
            case .blue:
                return NSColor(srgbRed: 0.52, green: 0.76, blue: 0.98, alpha: 1.0)
            case .pink:
                return NSColor(srgbRed: 0.96, green: 0.56, blue: 0.68, alpha: 1.0)
            case .green:
                return NSColor(srgbRed: 0.48, green: 0.84, blue: 0.58, alpha: 1.0)
            case .yellow:
                return NSColor(srgbRed: 0.95, green: 0.80, blue: 0.38, alpha: 1.0)
            case .purple:
                return NSColor(srgbRed: 0.78, green: 0.64, blue: 0.96, alpha: 1.0)
            case .orange:
                return NSColor(srgbRed: 0.96, green: 0.68, blue: 0.40, alpha: 1.0)
            case .gray:
                return NSColor(srgbRed: 0.78, green: 0.80, blue: 0.83, alpha: 1.0)
            }
        } else {
            switch tint {
            case .none:
                // Deep ink navy for untinted light-mode cards.
                return NSColor(srgbRed: 0.12, green: 0.21, blue: 0.38, alpha: 1.0)
            case .blue:
                return NSColor(srgbRed: 0.10, green: 0.34, blue: 0.66, alpha: 1.0)
            case .pink:
                return NSColor(srgbRed: 0.68, green: 0.18, blue: 0.36, alpha: 1.0)
            case .green:
                return NSColor(srgbRed: 0.13, green: 0.44, blue: 0.24, alpha: 1.0)
            case .yellow:
                return NSColor(srgbRed: 0.54, green: 0.38, blue: 0.06, alpha: 1.0)
            case .purple:
                return NSColor(srgbRed: 0.40, green: 0.22, blue: 0.62, alpha: 1.0)
            case .orange:
                return NSColor(srgbRed: 0.68, green: 0.32, blue: 0.08, alpha: 1.0)
            case .gray:
                return NSColor(srgbRed: 0.28, green: 0.30, blue: 0.34, alpha: 1.0)
            }
        }
    }

    public static func titleColor(for tint: AccentTint, colorScheme: ColorScheme) -> Color {
        Color(nsColor: titleNSColor(for: tint, isDarkMode: colorScheme == .dark))
    }

    public static func cardStroke(
        for tint: AccentTint,
        isFocused: Bool,
        increasedContrast: Bool = false
    ) -> Color {
        cardStroke(
            for: tint,
            isSelected: isFocused,
            isEditing: isFocused,
            increasedContrast: increasedContrast
        )
    }

    public static func cardStroke(
        for tint: AccentTint,
        isSelected: Bool,
        isEditing: Bool,
        increasedContrast: Bool = false
    ) -> Color {
        if isEditing {
            let strokeBase = tint == .none ? Color.accentColor : accentDot(for: tint)
            return strokeBase.opacity(increasedContrast ? 0.85 : 0.55)
        }
        if isSelected {
            let strokeBase = tint == .none ? Color.accentColor : accentDot(for: tint)
            return strokeBase.opacity(increasedContrast ? 0.70 : 0.36)
        }
        if increasedContrast {
            return Color.primary.opacity(0.38)
        }
        switch tint {
        case .none:
            return Color.primary.opacity(0.09)
        default:
            return accentDot(for: tint).opacity(0.22)
        }
    }

    public static func accentDot(for tint: AccentTint) -> Color {
        switch tint {
        case .none: return Color.secondary
        case .blue: return Color(red: 0.24, green: 0.52, blue: 0.88)
        case .pink: return Color(red: 0.84, green: 0.34, blue: 0.50)
        case .green: return Color(red: 0.24, green: 0.64, blue: 0.38)
        case .yellow: return Color(red: 0.84, green: 0.66, blue: 0.16)
        case .purple: return Color(red: 0.56, green: 0.38, blue: 0.82)
        case .orange: return Color(red: 0.86, green: 0.48, blue: 0.18)
        case .gray: return Color(red: 0.50, green: 0.52, blue: 0.56)
        }
    }

    /// Yellow-green highlighter fill for `==highlight==` spans with light and dark adaptations (spec §5.3, §6.2).
    public static func highlightNSColor(isDarkMode: Bool) -> NSColor {
        if isDarkMode {
            return NSColor(srgbRed: 0.62, green: 0.82, blue: 0.24, alpha: 0.36)
        } else {
            return NSColor(srgbRed: 0.78, green: 0.94, blue: 0.36, alpha: 0.52)
        }
    }

    /// Warm amber search-match highlight background for `⌘F` Folder View search results (spec §5.6, §8).
    public static func searchMatchNSColor(isDarkMode: Bool) -> NSColor {
        if isDarkMode {
            return NSColor.systemYellow.withAlphaComponent(0.38)
        } else {
            return NSColor.systemYellow.withAlphaComponent(0.55)
        }
    }

    /// Tint-colored fill for checked `14pt` circular checklist badges (spec §5.3).
    public static func checkboxFillNSColor(for tint: AccentTint, isDarkMode: Bool) -> NSColor {
        switch tint {
        case .none:
            return .controlAccentColor
        case .blue:
            return isDarkMode
                ? NSColor(srgbRed: 0.35, green: 0.64, blue: 1.00, alpha: 1.0)
                : NSColor(srgbRed: 0.14, green: 0.48, blue: 0.92, alpha: 1.0)
        case .pink:
            return isDarkMode
                ? NSColor(srgbRed: 0.96, green: 0.42, blue: 0.60, alpha: 1.0)
                : NSColor(srgbRed: 0.88, green: 0.24, blue: 0.46, alpha: 1.0)
        case .green:
            return isDarkMode
                ? NSColor(srgbRed: 0.32, green: 0.78, blue: 0.46, alpha: 1.0)
                : NSColor(srgbRed: 0.18, green: 0.64, blue: 0.34, alpha: 1.0)
        case .yellow:
            return isDarkMode
                ? NSColor(srgbRed: 0.94, green: 0.76, blue: 0.24, alpha: 1.0)
                : NSColor(srgbRed: 0.80, green: 0.58, blue: 0.08, alpha: 1.0)
        case .purple:
            return isDarkMode
                ? NSColor(srgbRed: 0.70, green: 0.52, blue: 0.98, alpha: 1.0)
                : NSColor(srgbRed: 0.54, green: 0.30, blue: 0.84, alpha: 1.0)
        case .orange:
            return isDarkMode
                ? NSColor(srgbRed: 0.98, green: 0.60, blue: 0.26, alpha: 1.0)
                : NSColor(srgbRed: 0.88, green: 0.44, blue: 0.12, alpha: 1.0)
        case .gray:
            return isDarkMode
                ? NSColor(srgbRed: 0.62, green: 0.65, blue: 0.70, alpha: 1.0)
                : NSColor(srgbRed: 0.44, green: 0.47, blue: 0.52, alpha: 1.0)
        }
    }

    /// Vertical accent quote bar color for rendered blockquotes.
    public static func blockquoteBarNSColor(for tint: AccentTint, isDarkMode: Bool) -> NSColor {
        checkboxFillNSColor(for: tint, isDarkMode: isDarkMode).withAlphaComponent(isDarkMode ? 0.78 : 0.68)
    }

    /// Parses a `#rrggbb` hex string into an `NSColor` for inline color swatch dots.
    public static func swatchNSColor(fromHex hex: String) -> NSColor? {
        guard hex.count == 7, hex.hasPrefix("#") else { return nil }
        guard let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

/// Single shared shape fill switching between system Material and Reduce-Transparency opaque backings.
private struct SemanticBackingFill<S: Shape>: View {
    let shape: S
    let backing: KenarSurfaceStyle.SurfaceBacking

    var body: some View {
        switch backing {
        case .regularMaterial:
            shape.fill(.regularMaterial)
        case .thinMaterial:
            shape.fill(.thinMaterial)
        case .opaqueWindowBackground:
            shape.fill(Color(nsColor: .windowBackgroundColor))
        case .opaqueControlBackground:
            shape.fill(Color(nsColor: .controlBackgroundColor))
        }
    }
}

/// Renders a semantic Material or Reduce-Transparency opaque backing inside an `InsettableShape`.
private struct SemanticFallbackSurface<S: InsettableShape>: View {
    let shape: S
    let role: KenarSurfaceStyle.SurfaceRole
    let shadowRadius: CGFloat
    let shadowY: CGFloat
    var shadowOpacityOverride: Double? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let resolved = KenarSurfaceStyle.resolveFallback(
            role: role,
            reduceTransparency: reduceTransparency,
            increasedContrast: contrast == .increased
        )

        SemanticBackingFill(shape: shape, backing: resolved.backing)
            .overlay {
                shape.strokeBorder(
                    KenarSurfaceStyle.borderColor(for: resolved),
                    lineWidth: resolved.borderLineWidth
                )
            }
            .shadow(
                color: Color(nsColor: .shadowColor).opacity(shadowOpacityOverride ?? resolved.shadowOpacity),
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }
}

/// Shared floating chrome surface primitive: Liquid Glass on macOS 26+ (letting the system adapt
/// Reduce Transparency and Increase Contrast natively) and semantic Material fallback on macOS 15–25.
public struct KenarChromeSurfaceModifier<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let shadowRadius: CGFloat
    public let shadowY: CGFloat
    public let shadowOpacity: Double?

    public init(
        shape: S,
        shadowRadius: CGFloat = 8,
        shadowY: CGFloat = 3,
        shadowOpacity: Double? = nil
    ) {
        self.shape = shape
        self.shadowRadius = shadowRadius
        self.shadowY = shadowY
        self.shadowOpacity = shadowOpacity
    }

    public func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background {
                    SemanticFallbackSurface(
                        shape: shape,
                        role: .chromeCard,
                        shadowRadius: shadowRadius,
                        shadowY: shadowY,
                        shadowOpacityOverride: shadowOpacity
                    )
                }
        }
    }
}

/// Shared content-card surface primitive for `NoteBlock` cards and empty-state cards.
/// Never uses Liquid Glass so text stays crisp and glass is never stacked on glass.
public struct KenarContentCardSurfaceModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let tint: AccentTint
    public let isSelected: Bool
    public let isEditing: Bool
    public let isDropTarget: Bool
    public let showsShadow: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = KenarChromeMetrics.noteCardCornerRadius,
        tint: AccentTint,
        isFocused: Bool,
        isDropTarget: Bool,
        showsShadow: Bool = true
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.isSelected = isFocused
        self.isEditing = isFocused
        self.isDropTarget = isDropTarget
        self.showsShadow = showsShadow
    }

    public init(
        cornerRadius: CGFloat = KenarChromeMetrics.noteCardCornerRadius,
        tint: AccentTint,
        isSelected: Bool,
        isEditing: Bool,
        isDropTarget: Bool,
        showsShadow: Bool = true
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.isSelected = isSelected
        self.isEditing = isEditing
        self.isDropTarget = isDropTarget
        self.showsShadow = showsShadow
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let increasedContrast = contrast == .increased
        let resolved = KenarSurfaceStyle.resolveFallback(
            role: .contentCard,
            reduceTransparency: reduceTransparency,
            increasedContrast: increasedContrast
        )
        let strokeColor: Color = isDropTarget
            ? Color.accentColor
            : KenarPalette.cardStroke(
                for: tint,
                isSelected: isSelected,
                isEditing: isEditing,
                increasedContrast: increasedContrast
            )
        let strokeWidth: CGFloat = isDropTarget ? 2.0 : (isEditing ? 1.25 : (increasedContrast ? 1.5 : 0.75))
        let shadowOpacity: Double = showsShadow
            ? (colorScheme == .dark ? 0.14 : 0.06)
            : 0.0

        content
            .background {
                ZStack {
                    SemanticBackingFill(shape: shape, backing: resolved.backing)
                    shape.fill(
                        KenarPalette.cardFill(
                            for: tint,
                            isFocused: isEditing || isSelected,
                            colorScheme: colorScheme
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: strokeWidth)
            }
            .clipShape(shape)
            .shadow(
                color: Color(nsColor: .shadowColor).opacity(shadowOpacity),
                radius: showsShadow ? 6 : 0,
                x: 0,
                y: showsShadow ? 2 : 0
            )
    }
}

/// Groups adjacent glass controls inside a shared `GlassEffectContainer` on macOS 26+
/// while preserving standard layout on macOS 15–25.
public struct KenarGlassGroup<Content: View>: View {
    public let spacing: CGFloat?
    @ViewBuilder private let content: () -> Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Tactile circular control surface designed to sit *inside* floating glass chrome cards
/// (Header Card and Folder List Body Card) without stacking a second `.glassEffect` on top of glass.
private struct CircularChromeButtonSurfaceModifier: ViewModifier {
    let isActive: Bool
    let isHovering: Bool
    let isEnabled: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let increasedContrast = contrast == .increased
        let fill: Color = if !isEnabled {
            Color.primary.opacity(0.03)
        } else if isActive {
            Color.accentColor.opacity(isHovering ? 0.24 : 0.18)
        } else if reduceTransparency {
            Color(nsColor: .controlBackgroundColor).opacity(isHovering ? 1.0 : 0.88)
        } else if isHovering {
            Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11)
        } else {
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)
        }

        let border: Color = if !isEnabled {
            Color.primary.opacity(increasedContrast ? 0.20 : 0.05)
        } else if isActive {
            Color.accentColor.opacity(increasedContrast ? 0.72 : 0.42)
        } else {
            Color.primary.opacity(increasedContrast ? 0.40 : (isHovering ? 0.14 : 0.08))
        }

        content
            .background {
                Circle().fill(fill)
            }
            .overlay {
                Circle().strokeBorder(border, lineWidth: increasedContrast ? 1.25 : 0.75)
            }
            .contentShape(.circle)
    }
}

/// Circular chrome icon button (`32pt` default, guaranteed `≥28pt` hit target) sitting cleanly
/// inside glass chrome containers without violating Apple's single-glass-layer rule.
public struct KenarCircularGlassButton: View {
    public let systemImage: String
    public let accessibilityLabel: String
    public let helpText: String
    public let diameter: CGFloat
    public let symbolSize: CGFloat
    public let isActive: Bool
    public let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        systemImage: String,
        accessibilityLabel: String,
        helpText: String? = nil,
        diameter: CGFloat = KenarChromeMetrics.headerButtonDiameter,
        symbolSize: CGFloat = KenarChromeMetrics.chromeIconSize,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.helpText = helpText ?? accessibilityLabel
        self.diameter = max(KenarChromeMetrics.minimumHitTarget, diameter)
        self.symbolSize = symbolSize
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(isEnabled ? (isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary)) : AnyShapeStyle(.secondary))
                .frame(width: diameter, height: diameter)
                .modifier(
                    CircularChromeButtonSurfaceModifier(
                        isActive: isActive && isEnabled,
                        isHovering: isHovering,
                        isEnabled: isEnabled
                    )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: reduceMotion ? 0.01 : 0.14)) {
                isHovering = hovering
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

/// Declarative item model for native AppKit `NSMenu` presentation with guaranteed recursive
/// RTL/LTR `userInterfaceLayoutDirection` across both top-level menus and nested submenus.
public enum KenarNativeMenuItem {
    case action(
        title: String,
        systemImage: String? = nil,
        isChecked: Bool = false,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        handler: () -> Void
    )
    case submenu(
        title: String,
        systemImage: String? = nil,
        items: [KenarNativeMenuItem]
    )
    case separator
}

/// Builds an AppKit `NSMenu` from `[KenarNativeMenuItem]` and recursively enforces
/// `userInterfaceLayoutDirection` on the root menu and every nested submenu.
@MainActor
public enum KenarNativeMenuBuilder {
    private final class ClosureMenuActionTarget: NSObject {
        let handler: () -> Void
        init(handler: @escaping () -> Void) {
            self.handler = handler
        }

        @objc func invoke(_ sender: Any?) {
            handler()
        }
    }

    private static var associatedTargetKey: UInt8 = 0

    public static func buildMenu(
        items: [KenarNativeMenuItem],
        layoutDirection: LayoutDirection
    ) -> NSMenu {
        let nsDirection: NSUserInterfaceLayoutDirection =
            layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.userInterfaceLayoutDirection = nsDirection

        for entry in items {
            switch entry {
            case .separator:
                menu.addItem(.separator())

            case let .action(title, systemImage, isChecked, isEnabled, isDestructive, handler):
                let target = ClosureMenuActionTarget(handler: handler)
                let item = NSMenuItem(
                    title: title,
                    action: isEnabled ? #selector(ClosureMenuActionTarget.invoke(_:)) : nil,
                    keyEquivalent: ""
                )
                item.target = isEnabled ? target : nil
                item.isEnabled = isEnabled
                item.state = isChecked ? .on : .off
                if let systemImage,
                   let img = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
                {
                    img.isTemplate = true
                    item.image = img
                }
                if isDestructive {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .foregroundColor: NSColor.systemRed,
                    ]
                    item.attributedTitle = NSAttributedString(string: title, attributes: attrs)
                }
                objc_setAssociatedObject(
                    item,
                    &associatedTargetKey,
                    target,
                    .OBJC_ASSOCIATION_RETAIN_NONATOMIC
                )
                menu.addItem(item)

            case let .submenu(title, systemImage, children):
                let parentItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                if let systemImage,
                   let img = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
                {
                    img.isTemplate = true
                    parentItem.image = img
                }
                let childMenu = buildMenu(items: children, layoutDirection: layoutDirection)
                parentItem.submenu = childMenu
                menu.addItem(parentItem)
            }
        }
        return menu
    }
}

/// Captures an underlying `NSView` so native AppKit `NSMenu`s can anchor directly to a SwiftUI button.
public struct KenarMenuAnchorView: NSViewRepresentable {
    public let layoutDirection: LayoutDirection
    public let onResolve: (NSView) -> Void

    public init(layoutDirection: LayoutDirection, onResolve: @escaping (NSView) -> Void) {
        self.layoutDirection = layoutDirection
        self.onResolve = onResolve
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.userInterfaceLayoutDirection = layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        DispatchQueue.main.async {
            onResolve(view)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        nsView.userInterfaceLayoutDirection = layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        DispatchQueue.main.async {
            onResolve(nsView)
        }
    }
}

/// Synchronizes AppKit `NSView.userInterfaceLayoutDirection` and nested `NSPopUpButton` menus
/// inside SwiftUI popovers and windows so macOS dropdowns and submenus match Persian RTL.
public struct KenarAppKitLayoutDirectionSync: NSViewRepresentable {
    public let layoutDirection: LayoutDirection

    public init(layoutDirection: LayoutDirection) {
        self.layoutDirection = layoutDirection
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        applyDirection(to: view)
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        applyDirection(to: nsView)
    }

    private func applyDirection(to view: NSView) {
        let nsDirection: NSUserInterfaceLayoutDirection =
            layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        view.userInterfaceLayoutDirection = nsDirection
        DispatchQueue.main.async {
            guard let root = view.window?.contentView ?? view.superview else { return }
            Self.applyRecursively(nsDirection, to: root)
        }
    }

    private static func applyRecursively(
        _ direction: NSUserInterfaceLayoutDirection,
        to view: NSView
    ) {
        view.userInterfaceLayoutDirection = direction
        if let popUp = view as? NSPopUpButton, let menu = popUp.menu {
            applyMenuDirection(direction, to: menu)
        }
        for subview in view.subviews {
            applyRecursively(direction, to: subview)
        }
    }

    private static func applyMenuDirection(
        _ direction: NSUserInterfaceLayoutDirection,
        to menu: NSMenu
    ) {
        menu.userInterfaceLayoutDirection = direction
        for item in menu.items {
            if let sub = item.submenu {
                applyMenuDirection(direction, to: sub)
            }
        }
    }
}

/// Circular chrome menu button presenting an RTL-aware native `NSMenu` whose submenus mirror properly.
public struct KenarCircularNativeMenuButton: View {
    public let systemImage: String
    public let accessibilityLabel: String
    public let helpText: String
    public let diameter: CGFloat
    public let symbolSize: CGFloat
    public let layoutDirection: LayoutDirection
    public let buildItems: () -> [KenarNativeMenuItem]

    @State private var isHovering = false
    @State private var anchorView: NSView?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        systemImage: String,
        accessibilityLabel: String,
        helpText: String? = nil,
        diameter: CGFloat = KenarChromeMetrics.toolbarButtonDiameter,
        symbolSize: CGFloat = KenarChromeMetrics.chromeIconSize,
        layoutDirection: LayoutDirection,
        buildItems: @escaping () -> [KenarNativeMenuItem]
    ) {
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.helpText = helpText ?? accessibilityLabel
        self.diameter = max(KenarChromeMetrics.minimumHitTarget, diameter)
        self.symbolSize = symbolSize
        self.layoutDirection = layoutDirection
        self.buildItems = buildItems
    }

    public var body: some View {
        Button {
            guard let anchor = anchorView else { return }
            let menu = KenarNativeMenuBuilder.buildMenu(
                items: buildItems(),
                layoutDirection: layoutDirection
            )
            let origin = NSPoint(
                x: layoutDirection == .rightToLeft ? anchor.bounds.maxX : anchor.bounds.minX,
                y: anchor.bounds.minY - 4
            )
            menu.popUp(positioning: nil, at: origin, in: anchor)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: diameter, height: diameter)
                .modifier(
                    CircularChromeButtonSurfaceModifier(
                        isActive: false,
                        isHovering: isHovering,
                        isEnabled: true
                    )
                )
        }
        .buttonStyle(.plain)
        .background(
            KenarMenuAnchorView(layoutDirection: layoutDirection) { view in
                anchorView = view
            }
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: reduceMotion ? 0.01 : 0.14)) {
                isHovering = hovering
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

/// Circular chrome menu trigger matching `KenarCircularGlassButton` metrics (`≥28pt` hit target).
public struct KenarCircularGlassMenu<MenuContent: View>: View {
    public let systemImage: String
    public let accessibilityLabel: String
    public let helpText: String
    public let diameter: CGFloat
    public let symbolSize: CGFloat
    @ViewBuilder private let menuContent: () -> MenuContent

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        systemImage: String,
        accessibilityLabel: String,
        helpText: String? = nil,
        diameter: CGFloat = KenarChromeMetrics.toolbarButtonDiameter,
        symbolSize: CGFloat = KenarChromeMetrics.chromeIconSize,
        @ViewBuilder content: @escaping () -> MenuContent
    ) {
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.helpText = helpText ?? accessibilityLabel
        self.diameter = max(KenarChromeMetrics.minimumHitTarget, diameter)
        self.symbolSize = symbolSize
        self.menuContent = content
    }

    public var body: some View {
        Menu {
            menuContent()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(width: diameter, height: diameter)
                .contentShape(.circle)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: diameter, height: diameter)
        .modifier(
            CircularChromeButtonSurfaceModifier(
                isActive: false,
                isHovering: isHovering,
                isEnabled: true
            )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: reduceMotion ? 0.01 : 0.14)) {
                isHovering = hovering
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

/// Quiet monospaced keyboard shortcut keycap (`⌘N`, `⌘F`) rendered in `Dastkhat Mono`.
public struct KenarKeycapView: View {
    public let keys: String

    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ keys: String) {
        self.keys = keys
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Text(keys)
            .font(.kenarMono(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                shape.fill(Color.primary.opacity(contrast == .increased ? 0.12 : 0.06))
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.35 : 0.12),
                    lineWidth: 0.75
                )
            }
            .environment(\.layoutDirection, .leftToRight)
    }
}

public extension View {
    func kenarChromeSurface<S: InsettableShape>(
        in shape: S,
        shadowRadius: CGFloat = 8,
        shadowY: CGFloat = 3,
        shadowOpacity: Double? = nil
    ) -> some View {
        modifier(
            KenarChromeSurfaceModifier(
                shape: shape,
                shadowRadius: shadowRadius,
                shadowY: shadowY,
                shadowOpacity: shadowOpacity
            )
        )
    }

    func kenarContentCardSurface(
        cornerRadius: CGFloat = KenarChromeMetrics.noteCardCornerRadius,
        tint: AccentTint,
        isFocused: Bool,
        isDropTarget: Bool,
        showsShadow: Bool = true
    ) -> some View {
        modifier(
            KenarContentCardSurfaceModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                isFocused: isFocused,
                isDropTarget: isDropTarget,
                showsShadow: showsShadow
            )
        )
    }

    func kenarContentCardSurface(
        cornerRadius: CGFloat = KenarChromeMetrics.noteCardCornerRadius,
        tint: AccentTint,
        isSelected: Bool,
        isEditing: Bool,
        isDropTarget: Bool,
        showsShadow: Bool = true
    ) -> some View {
        modifier(
            KenarContentCardSurfaceModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                isSelected: isSelected,
                isEditing: isEditing,
                isDropTarget: isDropTarget,
                showsShadow: showsShadow
            )
        )
    }
}

/// Standalone capsule modifier for the floating `OpenBar` screen-edge trigger.
public struct OpenBarGlassModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        } else {
            let resolved = KenarSurfaceStyle.resolveFallback(
                role: .openBar,
                reduceTransparency: reduceTransparency,
                increasedContrast: contrast == .increased
            )
            content
                .background {
                    SemanticBackingFill(shape: Capsule(), backing: resolved.backing)
                        .overlay {
                            Capsule().strokeBorder(
                                KenarSurfaceStyle.borderColor(for: resolved),
                                lineWidth: resolved.borderLineWidth
                            )
                        }
                }
                .contentShape(.capsule)
        }
    }
}
