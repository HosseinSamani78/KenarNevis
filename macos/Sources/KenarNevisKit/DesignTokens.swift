import AppKit
import QuartzCore
import SwiftUI
import KenarNevisCoreBindings

/// Shared layout and hit-target metrics for the floating `EdgeSidebar` chrome (`docs/specs/edge-sidebar-shell.md`).
public enum KenarChromeMetrics {
    public static let outerInset: CGFloat = 8
    public static let cardGap: CGFloat = 10
    public static let headerHeight: CGFloat = 52
    public static let bodyCardCornerRadius: CGFloat = 20
    public static let bodyCardInnerInset: CGFloat = 12
    public static let folderRowHeight: CGFloat = 32
    public static let folderRowCornerRadius: CGFloat = 8
    public static let bottomToolbarHeight: CGFloat = 44
    public static let bottomToolbarInset: CGFloat = 8
    public static let noteCardCornerRadius: CGFloat = 16
    public static let headerButtonDiameter: CGFloat = 32
    public static let toolbarButtonDiameter: CGFloat = 30
    public static let minimumHitTarget: CGFloat = 28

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
    public static let settingsCaptionFontSize: CGFloat = 11.5
}

/// Content-driven single-column `NoteBlock` card height and square-cap metrics (spec §5.1, D7).
public enum NoteCardLayoutMetrics {
    public static let minHeight: CGFloat = 44
    public static let innerPadding: CGFloat = 14
    public static let bottomFadeHeight: CGFloat = 32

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
        verticalPadding: CGFloat = innerPadding * 2,
        minHeight: CGFloat = minHeight
    ) -> ResolvedLayout {
        let safeWidth = max(minHeight, cardWidth)
        let naturalHeight = max(0, intrinsicContentHeight) + verticalPadding
        let isOverflowing = naturalHeight > safeWidth
        let cardHeight = min(max(naturalHeight, minHeight), safeWidth)
        return ResolvedLayout(cardHeight: cardHeight, isOverflowing: isOverflowing)
    }
}

/// Metrics and fade calculations for the hover/focus `NoteBlock` Card Footer (spec §5.4, §6.3, §6.4).
public enum NoteCardFooterMetrics {
    public static let footerHeight: CGFloat = 32
    public static let iconGlyphSize: CGFloat = 16
    public static let buttonHitTarget: CGFloat = KenarChromeMetrics.minimumHitTarget
    public static let timestampFontSize: CGFloat = 11.5
    public static let normalRevealDuration: TimeInterval = 0.12

    public struct FadeStopLocations: Equatable, Sendable {
        public let opaqueEnd: CGFloat
        public let clearStart: CGFloat
    }

    public static func revealDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? KenarMotion.reduceMotionCrossfadeDuration : normalRevealDuration
    }

    /// Computes normalized gradient stop locations (`0.0...1.0`) for the bottom-edge alpha mask
    /// on square-capped overflowing cards. Because the text view is inset by `bottomPadding`
    /// (`innerPadding = 14pt`) while the footer (`32pt`) overlays the outer card bottom, only
    /// `footerHeight - bottomPadding` (`18pt`) intrudes into the masked text area, positioning
    /// the alpha fade immediately above the footer's top edge.
    public static func bottomFadeLocations(
        contentHeight: CGFloat,
        isFooterVisible: Bool,
        bottomPadding: CGFloat = NoteCardLayoutMetrics.innerPadding
    ) -> FadeStopLocations {
        let safeHeight = max(1.0, contentHeight)
        let footerOverlap = isFooterVisible ? max(0.0, footerHeight - bottomPadding) : 0.0
        let footerFraction = min(0.5, footerOverlap / safeHeight)
        let clearStart = max(0.0, 1.0 - footerFraction)
        let fadeFraction = min(clearStart, NoteCardLayoutMetrics.bottomFadeHeight / safeHeight)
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

/// Named 8-variant tint palette for `NoteBlock` cards with light and dark adaptations (spec §5.2, §6.2).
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

    public static func surfaceTintOpacity(
        for tint: AccentTint,
        isFocused: Bool,
        isDarkMode: Bool
    ) -> Double {
        if tint == .none {
            return isDarkMode ? (isFocused ? 0.06 : 0.02) : (isFocused ? 0.72 : 0.62)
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
            return (isDark ? Color.primary : Color.white).opacity(opacity)
        }
        return accentDot(for: tint).opacity(opacity)
    }

    public static func titleNSColor(for tint: AccentTint, isDarkMode: Bool) -> NSColor {
        if isDarkMode {
            switch tint {
            case .none:
                return .labelColor
            case .blue:
                return NSColor(srgbRed: 0.45, green: 0.72, blue: 1.00, alpha: 1.0)
            case .pink:
                return NSColor(srgbRed: 1.00, green: 0.52, blue: 0.68, alpha: 1.0)
            case .green:
                return NSColor(srgbRed: 0.42, green: 0.86, blue: 0.55, alpha: 1.0)
            case .yellow:
                return NSColor(srgbRed: 0.98, green: 0.82, blue: 0.34, alpha: 1.0)
            case .purple:
                return NSColor(srgbRed: 0.78, green: 0.60, blue: 1.00, alpha: 1.0)
            case .orange:
                return NSColor(srgbRed: 1.00, green: 0.68, blue: 0.36, alpha: 1.0)
            case .gray:
                return NSColor(srgbRed: 0.78, green: 0.80, blue: 0.84, alpha: 1.0)
            }
        } else {
            switch tint {
            case .none:
                // Navy title for untinted light-mode cards (spec §5.2).
                return NSColor(srgbRed: 0.11, green: 0.22, blue: 0.44, alpha: 1.0)
            case .blue:
                return NSColor(srgbRed: 0.08, green: 0.36, blue: 0.74, alpha: 1.0)
            case .pink:
                return NSColor(srgbRed: 0.76, green: 0.16, blue: 0.38, alpha: 1.0)
            case .green:
                return NSColor(srgbRed: 0.11, green: 0.48, blue: 0.24, alpha: 1.0)
            case .yellow:
                return NSColor(srgbRed: 0.60, green: 0.42, blue: 0.04, alpha: 1.0)
            case .purple:
                return NSColor(srgbRed: 0.44, green: 0.20, blue: 0.68, alpha: 1.0)
            case .orange:
                return NSColor(srgbRed: 0.76, green: 0.34, blue: 0.06, alpha: 1.0)
            case .gray:
                return NSColor(srgbRed: 0.30, green: 0.33, blue: 0.38, alpha: 1.0)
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
        if isFocused {
            return accentDot(for: tint).opacity(increasedContrast ? 0.90 : 0.60)
        }
        if increasedContrast {
            return Color.primary.opacity(0.45)
        }
        switch tint {
        case .none:
            return Color(nsColor: .separatorColor).opacity(0.40)
        default:
            return accentDot(for: tint).opacity(0.28)
        }
    }

    public static func accentDot(for tint: AccentTint) -> Color {
        switch tint {
        case .none: return Color.secondary
        case .blue: return Color.blue
        case .pink: return Color.pink
        case .green: return Color.green
        case .yellow: return Color.yellow
        case .purple: return Color.purple
        case .orange: return Color.orange
        case .gray: return Color.gray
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

/// Shared content-card surface primitive for `NoteBlock` cards. Never uses Liquid Glass so text
/// stays legible and glass is never stacked on glass.
public struct KenarContentCardSurfaceModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let tint: AccentTint
    public let isFocused: Bool
    public let isDropTarget: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = KenarChromeMetrics.noteCardCornerRadius,
        tint: AccentTint,
        isFocused: Bool,
        isDropTarget: Bool
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.isFocused = isFocused
        self.isDropTarget = isDropTarget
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
                isFocused: isFocused,
                increasedContrast: increasedContrast
            )
        let strokeWidth: CGFloat = isDropTarget ? 2 : (increasedContrast ? 1.5 : 0.75)
        let shadowOpacity = colorScheme == .dark ? 0.18 : resolved.shadowOpacity

        content
            .background {
                ZStack {
                    SemanticBackingFill(shape: shape, backing: resolved.backing)
                    shape.fill(
                        KenarPalette.cardFill(
                            for: tint,
                            isFocused: isFocused,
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
                radius: 5,
                x: 0,
                y: 2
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

private struct CircularGlassButtonSurfaceModifier: ViewModifier {
    let isActive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    (isActive ? Glass.regular.tint(.accentColor) : Glass.regular).interactive(),
                    in: .circle
                )
                .contentShape(.circle)
        } else {
            let resolved = KenarSurfaceStyle.resolveFallback(
                role: .chromeButton,
                reduceTransparency: reduceTransparency,
                increasedContrast: contrast == .increased
            )
            content
                .background {
                    ZStack {
                        SemanticBackingFill(shape: Circle(), backing: resolved.backing)
                        if isActive {
                            Circle().fill(Color.accentColor.opacity(0.16))
                        }
                    }
                }
                .overlay {
                    Circle().strokeBorder(
                        isActive
                            ? Color.accentColor.opacity(0.55)
                            : KenarSurfaceStyle.borderColor(for: resolved),
                        lineWidth: resolved.borderLineWidth
                    )
                }
                .contentShape(.circle)
        }
    }
}

/// Circular glass icon button (`32pt` default, guaranteed `≥28pt` hit target) using Liquid Glass
/// on macOS 26+ and a semantic Material/opaque fallback on macOS 15–25.
public struct KenarCircularGlassButton: View {
    public let systemImage: String
    public let accessibilityLabel: String
    public let helpText: String
    public let diameter: CGFloat
    public let symbolSize: CGFloat
    public let isActive: Bool
    public let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    public init(
        systemImage: String,
        accessibilityLabel: String,
        helpText: String? = nil,
        diameter: CGFloat = KenarChromeMetrics.headerButtonDiameter,
        symbolSize: CGFloat = 13.5,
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
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(isEnabled ? (isActive ? Color.accentColor : Color.primary) : Color.secondary)
                .frame(width: diameter, height: diameter)
                .modifier(CircularGlassButtonSurfaceModifier(isActive: isActive && isEnabled))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

/// Circular glass menu trigger matching `KenarCircularGlassButton` metrics (`≥28pt` hit target).
public struct KenarCircularGlassMenu<MenuContent: View>: View {
    public let systemImage: String
    public let accessibilityLabel: String
    public let helpText: String
    public let diameter: CGFloat
    public let symbolSize: CGFloat
    @ViewBuilder private let menuContent: () -> MenuContent

    public init(
        systemImage: String,
        accessibilityLabel: String,
        helpText: String? = nil,
        diameter: CGFloat = KenarChromeMetrics.toolbarButtonDiameter,
        symbolSize: CGFloat = 13,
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
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: diameter, height: diameter)
                .modifier(CircularGlassButtonSurfaceModifier(isActive: false))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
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
        isDropTarget: Bool
    ) -> some View {
        modifier(
            KenarContentCardSurfaceModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                isFocused: isFocused,
                isDropTarget: isDropTarget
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
