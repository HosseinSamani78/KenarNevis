import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Single-column full-width floating `NoteBlock` card (`docs/specs/edge-sidebar-shell.md` §5.1, §5.2).
/// Shrinks tightly to fit short notes, caps at an exact square (`height == width`) with a 32pt
/// bottom-edge alpha fade mask for long notes, scrolls internally only while focused, and shows
/// only a top-trailing pin glyph on hover or when pinned.
public struct NoteBlockCardView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock
    let cardWidth: CGFloat
    let isDropTarget: Bool
    let onBeginDrag: () -> NSItemProvider

    @State private var isHovering = false
    @State private var isEditorFocused = false
    @State private var isFontPopoverPresented = false
    @State private var intrinsicContentHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        store: WorkspaceStore,
        block: NoteBlock,
        cardWidth: CGFloat,
        isDropTarget: Bool,
        onBeginDrag: @escaping () -> NSItemProvider
    ) {
        self.store = store
        self.block = block
        self.cardWidth = cardWidth
        self.isDropTarget = isDropTarget
        self.onBeginDrag = onBeginDrag
    }

    public var body: some View {
        let isFocused = store.focusedBlockId == block.id && store.isTextInputActive && isEditorFocused
        let strings = store.snapshot.strings
        let globalFont = store.snapshot.settings.fontPairing
        let layout = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: intrinsicContentHeight,
            cardWidth: cardWidth
        )
        let textAvailableWidth = max(40, cardWidth - (NoteCardLayoutMetrics.innerPadding * 2))

        DualModeTextView(
            markdown: block.markdown,
            editMode: block.editMode,
            globalPairing: globalFont,
            blockOverride: block.fontOverride,
            effectiveDirection: block.effectiveDirection,
            tint: block.tint,
            isDarkMode: colorScheme == .dark,
            isBlockFocused: isFocused,
            isOverflowing: layout.isOverflowing,
            availableWidth: textAvailableWidth,
            shouldAcquireFirstResponder: store.editorFocusRequestBlockId == block.id,
            onIntrinsicHeightChanged: { measured in
                intrinsicContentHeight = measured
            },
            onFocusAcquired: {
                isEditorFocused = true
                if store.focusedBlockId != block.id {
                    store.focusedBlockId = block.id
                }
                store.setTextInputFocus(true)
            },
            onFocusEnded: {
                isEditorFocused = false
                if store.focusedBlockId == block.id {
                    store.setTextInputFocus(false)
                }
            },
            onEditorFocusConsumed: {
                store.consumeEditorFocusRequest(for: block.id)
            },
            onMarkdownChanged: { updated in
                if updated != block.markdown {
                    store.updateBlockMarkdown(block.id, markdown: updated)
                }
            },
            onToggleChecklistLine: { lineIndex in
                store.toggleChecklistLine(block.id, lineIndex: lineIndex)
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask {
            bottomFadeMask(isOverflowing: layout.isOverflowing)
        }
        .padding(NoteCardLayoutMetrics.innerPadding)
        .frame(maxWidth: .infinity)
        .frame(height: layout.cardHeight)
        .overlay(alignment: .topTrailing) {
            pinButton(strings: strings)
                .padding(.top, 6)
                .padding(.trailing, 6)
        }
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isFocused: isFocused,
            isDropTarget: isDropTarget
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .onDrag(onBeginDrag)
        .contextMenu {
            cardContextMenu(strings: strings)
        }
        .popover(isPresented: $isFontPopoverPresented, arrowEdge: .bottom) {
            BlockTypographyPopoverView(store: store, block: block)
        }
    }

    @ViewBuilder
    private func bottomFadeMask(isOverflowing: Bool) -> some View {
        if isOverflowing {
            GeometryReader { geo in
                let fadeFraction = min(
                    1.0,
                    NoteCardLayoutMetrics.bottomFadeHeight / max(1.0, geo.size.height)
                )
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: max(0.0, 1.0 - fadeFraction)),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            Color.black
        }
    }

    @ViewBuilder
    private func pinButton(strings: LocalizedStrings) -> some View {
        let showPin = block.pinned || isHovering
        let label = block.pinned ? strings.unpinLabel : strings.pinLabel

        Button {
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                store.toggleBlockPin(block.id)
            }
        } label: {
            Image(systemName: block.pinned ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(
                    block.pinned
                        ? KenarPalette.titleColor(for: block.tint, colorScheme: colorScheme)
                        : Color.secondary
                )
                .frame(
                    width: KenarChromeMetrics.minimumHitTarget,
                    height: KenarChromeMetrics.minimumHitTarget
                )
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(showPin ? 1.0 : 0.0)
        .allowsHitTesting(showPin)
        .accessibilityLabel(label)
        .help(label)
        .animation(.easeInOut(duration: 0.12), value: showPin)
    }

    @ViewBuilder
    private func cardContextMenu(strings: LocalizedStrings) -> some View {
        Button {
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                store.toggleBlockPin(block.id)
            }
        } label: {
            Label(
                block.pinned ? strings.unpinLabel : strings.pinLabel,
                systemImage: block.pinned ? "pin.slash" : "pin"
            )
        }

        Menu("Tint") {
            ForEach(KenarPalette.allTints, id: \.tint) { item in
                Button {
                    store.setBlockTint(block.id, tint: item.tint)
                } label: {
                    if block.tint == item.tint {
                        Label(item.label, systemImage: "checkmark")
                    } else {
                        Text(item.label)
                    }
                }
            }
        }

        Button {
            store.focusedBlockId = block.id
            withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                store.toggleBlockEditMode(block.id)
            }
        } label: {
            Label(
                block.editMode == .rendered ? strings.markdownModeLabel : strings.renderedModeLabel,
                systemImage: block.editMode == .rendered
                    ? "chevron.left.forwardslash.chevron.right"
                    : "doc.richtext"
            )
        }

        Button {
            isFontPopoverPresented = true
        } label: {
            Label(strings.settingsPersianFontLabel, systemImage: "textformat")
        }

        Divider()

        Button {
            DualModePasteboard.copyFullBlock(markdown: block.markdown, mode: .rendered)
        } label: {
            Label(strings.copyPlainLabel, systemImage: "doc.on.doc")
        }

        Button {
            DualModePasteboard.copyFullBlock(markdown: block.markdown, mode: .markdownFormat)
        } label: {
            Label(strings.copyMarkdownLabel, systemImage: "number")
        }

        if store.snapshot.folders.count > 1 {
            Menu("Folder") {
                ForEach(store.snapshot.folders, id: \.id) { folder in
                    if folder.id != block.folderId {
                        Button(folder.name) {
                            store.moveBlock(block.id, toFolderId: folder.id)
                        }
                    }
                }
            }
        }

        Button {
            let url = URL(fileURLWithPath: block.filePath)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
            Label(strings.revealInFinderLabel, systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                store.deleteBlock(block.id)
            }
        } label: {
            Label(strings.deleteLabel, systemImage: "trash")
        }
    }
}

private struct BlockTypographyPopoverView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock

    var body: some View {
        let strings = store.snapshot.strings
        let families = FontCascadeManager.shared.availableFontFamilies()
        let currentOverride = block.fontOverride ?? BlockFontOverride(
            persianFamily: nil,
            latinFamily: nil,
            fontSize: nil,
            writingDirection: nil
        )

        VStack(alignment: .leading, spacing: 10) {
            Picker(
                strings.settingsPersianFontLabel,
                selection: Binding(
                    get: { currentOverride.persianFamily ?? "" },
                    set: { newVal in
                        var next = currentOverride
                        next.persianFamily = newVal.isEmpty ? nil : newVal
                        store.setBlockFontOverride(block.id, overrideValue: next)
                    }
                )
            ) {
                Text("Global (\(store.snapshot.settings.fontPairing.persianFamily))").tag("")
                ForEach(families, id: \.self) { fam in
                    Text(fam).tag(fam)
                }
            }

            Picker(
                strings.settingsDirectionLabel,
                selection: Binding(
                    get: { currentOverride.writingDirection ?? .auto },
                    set: { newDir in
                        var next = currentOverride
                        next.writingDirection = newDir
                        store.setBlockFontOverride(block.id, overrideValue: next)
                    }
                )
            ) {
                Text("Auto").tag(WritingDirection.auto)
                Text("RTL (راست‌به‌چپ)").tag(WritingDirection.rightToLeft)
                Text("LTR (Left-to-Right)").tag(WritingDirection.leftToRight)
            }
            .pickerStyle(.segmented)

            HStack {
                Text(strings.settingsFontSizeLabel)
                    .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize))
                Slider(
                    value: Binding(
                        get: {
                            Double(
                                currentOverride.fontSize
                                    ?? store.snapshot.settings.fontPairing.fontSize
                            )
                        },
                        set: { val in
                            var next = currentOverride
                            next.fontSize = Float(val)
                            store.setBlockFontOverride(block.id, overrideValue: next)
                        }
                    ),
                    in: 11...22,
                    step: 0.5
                )
                Button("Reset") {
                    store.setBlockFontOverride(block.id, overrideValue: nil)
                }
                .controlSize(.small)
            }
        }
        .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize))
        .padding(12)
        .frame(width: 296)
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }
}
