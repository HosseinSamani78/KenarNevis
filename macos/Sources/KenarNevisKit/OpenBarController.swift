import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Thin floating trigger strip resting along the active screen edge (`OpenBar` in GLOSSARY.md).
@MainActor
public final class OpenBarController {
    private final class OpenBarPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let panel: OpenBarPanel
    private var edgeSide: EdgeSide
    public var onActivate: (() -> Void)?

    public var frame: NSRect { panel.frame }

    public init(edgeSide: EdgeSide, onActivate: (() -> Void)? = nil) {
        self.edgeSide = edgeSide
        self.onActivate = onActivate

        let initialRect = NSRect(x: 0, y: 0, width: 14, height: 96)
        let p = OpenBarPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.panel = p

        let rootView = OpenBarHandleView { [weak self] in
            self?.onActivate?()
        }
        p.contentView = NSHostingView(rootView: rootView)
        reposition()
    }

    public func update(edgeSide: EdgeSide, visible: Bool) {
        self.edgeSide = edgeSide
        reposition()
        if visible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    public func reposition(on targetScreen: NSScreen? = nil) {
        guard let screen = targetScreen ?? Self.activeScreen() else { return }
        let vis = screen.visibleFrame
        let barWidth: CGFloat = 12
        let barHeight: CGFloat = 92
        let y = vis.midY - (barHeight / 2.0)
        let x: CGFloat = switch edgeSide {
        case .right:
            screen.frame.maxX - barWidth - 2
        case .left:
            screen.frame.minX + 2
        }
        panel.setFrame(NSRect(x: x, y: y, width: barWidth, height: barHeight), display: true)
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

private struct OpenBarHandleView: View {
    let onTap: () -> Void
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Capsule()
                    .fill(Color.primary.opacity(isHovering ? 0.48 : 0.24))
                    .frame(width: 4, height: isHovering ? 46 : 34)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .modifier(OpenBarGlassModifier())
        .scaleEffect(x: isHovering ? 1.08 : 1.0, y: 1.0)
        .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
        .accessibilityLabel("Open KenarNevis Sidebar")
    }
}
