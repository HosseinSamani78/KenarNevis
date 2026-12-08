import AppKit
import QuartzCore
import SwiftUI
import KenarNevisCoreBindings

/// Named motion & material primitives adhering to Apple platform spring & accessibility conventions.
public enum KenarMotion {
    public static func tapTransition(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.12) : .smooth(duration: 0.32)
    }

    public static func briskControl(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.1) : .snappy(duration: 0.24)
    }

    public static func dragSettle(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.12) : .spring(duration: 0.34, bounce: 0.15)
    }

    public static func panelSlideDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.12 : 0.28
    }

    public static var criticallyDampedTiming: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
    }
}

public enum KenarPalette {
    public static func cardFill(for tint: AccentTint, isFocused: Bool) -> Color {
        switch tint {
        case .neutral:
            return Color.primary.opacity(isFocused ? 0.08 : 0.05)
        case .amber:
            return Color.orange.opacity(isFocused ? 0.18 : 0.12)
        case .sage:
            return Color.mint.opacity(isFocused ? 0.18 : 0.12)
        case .sky:
            return Color.cyan.opacity(isFocused ? 0.18 : 0.12)
        case .rose:
            return Color.pink.opacity(isFocused ? 0.18 : 0.12)
        case .violet:
            return Color.indigo.opacity(isFocused ? 0.18 : 0.12)
        }
    }

    public static func cardStroke(for tint: AccentTint, isFocused: Bool) -> Color {
        if isFocused {
            return accentDot(for: tint).opacity(0.65)
        }
        switch tint {
        case .neutral:
            return Color.primary.opacity(0.10)
        default:
            return accentDot(for: tint).opacity(0.28)
        }
    }

    public static func accentDot(for tint: AccentTint) -> Color {
        switch tint {
        case .neutral: return Color.secondary
        case .amber: return Color.orange
        case .sage: return Color.mint
        case .sky: return Color.cyan
        case .rose: return Color.pink
        case .violet: return Color.indigo
        }
    }
}

/// AppKit backing container for EdgeSidebar: adopts `NSGlassEffectView` on macOS 26+ and
/// `NSVisualEffectView` (`.sidebar`) on macOS 15 without stacking glass-on-glass inside content.
@MainActor
public final class SidebarBackdropContainerView: NSView {
    public let contentHostView = NSView()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupBackdrop()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupBackdrop()
    }

    private func setupBackdrop() {
        wantsLayer = true
        layer?.masksToBounds = false

        contentHostView.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: bounds)
            glassView.translatesAutoresizingMaskIntoConstraints = false
            glassView.cornerRadius = 20
            glassView.contentView = contentHostView
            addSubview(glassView)
            NSLayoutConstraint.activate([
                glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
                glassView.topAnchor.constraint(equalTo: topAnchor),
                glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        } else {
            let effectView = NSVisualEffectView(frame: bounds)
            effectView.translatesAutoresizingMaskIntoConstraints = false
            effectView.material = .sidebar
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 20
            effectView.layer?.masksToBounds = true
            effectView.layer?.borderWidth = 1
            effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
            addSubview(effectView)
            effectView.addSubview(contentHostView)
            NSLayoutConstraint.activate([
                effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
                effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
                effectView.topAnchor.constraint(equalTo: topAnchor),
                effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
                contentHostView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
                contentHostView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
                contentHostView.topAnchor.constraint(equalTo: effectView.topAnchor),
                contentHostView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            ])
        }
    }

    public func embedSwiftUIView<V: View>(_ rootView: V) {
        for sub in contentHostView.subviews {
            sub.removeFromSuperview()
        }
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentHostView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: contentHostView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: contentHostView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: contentHostView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentHostView.bottomAnchor),
        ])
    }
}

/// Standalone capsule modifier for the floating OpenBar screen-edge trigger.
public struct OpenBarGlassModifier: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        } else {
            content
                .background {
                    Capsule()
                        .fill(.regularMaterial)
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1)
                        }
                }
                .contentShape(.capsule)
        }
    }
}
