import AppKit
import SwiftUI
import KenarNevisCoreBindings

public struct NoteBlockCardView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock
    let visualIndex: Int
    let isDropTarget: Bool
    let onBeginDrag: () -> NSItemProvider

    @State private var isHovering = false
    @State private var isFontPopoverPresented = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var body: some View {
        let isFocused = store.focusedBlockId == block.id
        let strings = store.snapshot.strings
        let globalFont = store.snapshot.settings.fontPairing

        VStack(spacing: 4) {
            headerBar(isFocused: isFocused, strings: strings)

            DualModeTextView(
                markdown: block.markdown,
                editMode: block.editMode,
                globalPairing: globalFont,
                blockOverride: block.fontOverride,
                effectiveDirection: block.effectiveDirection,
                isBlockFocused: isFocused,
                shouldAcquireFirstResponder: store.editorFocusRequestBlockId == block.id,
                onFocusAcquired: {
                    if store.focusedBlockId != block.id {
                        store.focusedBlockId = block.id
                    }
                    store.setTextInputFocus(true)
                },
                onFocusEnded: {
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
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 8)
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isFocused: isFocused,
            isDropTarget: isDropTarget
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .popover(isPresented: $isFontPopoverPresented, arrowEdge: .bottom) {
            BlockTypographyPopoverView(store: store, block: block)
        }
    }

    @ViewBuilder
    private func headerBar(isFocused: Bool, strings: LocalizedStrings) -> some View {
        let showControls = isHovering || isFocused || block.pinned

        HStack(spacing: 6) {
            // Drag grip + pin badge
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(
                    minWidth: KenarChromeMetrics.minimumHitTarget,
                    minHeight: KenarChromeMetrics.minimumHitTarget
                )
                .contentShape(.rect)
                .onDrag(onBeginDrag)
                .accessibilityLabel(strings.reorderLabel)
                .opacity(showControls ? 0.9 : 0.0)

            if block.pinned {
                Button {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.toggleBlockPin(block.id)
                    }
                } label: {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(KenarPalette.accentDot(for: block.tint))
                        .frame(
                            minWidth: KenarChromeMetrics.minimumHitTarget,
                            minHeight: KenarChromeMetrics.minimumHitTarget
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.unpinLabel)
                .help(strings.unpinLabel)
            }

            Text(block.formattedDate)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(.secondary.opacity(0.75))
                .lineLimit(1)

            Spacer(minLength: 2)

            // Dual-Editable Mode Toggle Button (`Rendered` <-> `MarkdownFormat`, shortcut `⌘E`)
            Button {
                store.focusedBlockId = block.id
                withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                    store.toggleBlockEditMode(block.id)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(
                        systemName: block.editMode == .rendered
                            ? "doc.richtext"
                            : "chevron.left.forwardslash.chevron.right"
                    )
                    .font(.system(size: 9, weight: .semibold))
                    if block.size != .compactSquare || block.editMode == .markdownFormat {
                        Text(block.editMode == .rendered ? "TXT" : "MD")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .frame(minWidth: KenarChromeMetrics.minimumHitTarget, minHeight: KenarChromeMetrics.minimumHitTarget)
                .contentShape(.capsule)
                .background {
                    Capsule()
                        .fill(
                            block.editMode == .markdownFormat
                                ? Color.accentColor.opacity(0.20)
                                : Color.primary.opacity(0.06)
                        )
                }
            }
            .buttonStyle(.plain)
            .opacity(showControls || block.editMode == .markdownFormat ? 1.0 : 0.45)
            .accessibilityLabel(
                block.editMode == .rendered ? strings.markdownModeLabel : strings.renderedModeLabel
            )
            .help(
                "\(block.editMode == .rendered ? strings.markdownModeLabel : strings.renderedModeLabel) (⌘E)"
            )

            // Cycle 2-column BlockSize (`1x1` -> `2x1` -> `2x2`)
            Button {
                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                    store.cycleBlockSize(block.id)
                }
            } label: {
                Text(sizeBadge(for: block.size))
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .frame(minWidth: KenarChromeMetrics.minimumHitTarget, minHeight: KenarChromeMetrics.minimumHitTarget)
                    .contentShape(.capsule)
                    .background {
                        Capsule().fill(Color.primary.opacity(0.06))
                    }
            }
            .buttonStyle(.plain)
            .opacity(showControls ? 1.0 : 0.0)
            .accessibilityLabel(strings.resizeLabel)
            .help(strings.resizeLabel)

            // Block actions menu
            Menu {
                Button {
                    DualModePasteboard.copyFullBlock(
                        markdown: block.markdown,
                        mode: .rendered
                    )
                } label: {
                    Label(strings.copyPlainLabel, systemImage: "doc.on.doc")
                }

                Button {
                    DualModePasteboard.copyFullBlock(
                        markdown: block.markdown,
                        mode: .markdownFormat
                    )
                } label: {
                    Label(strings.copyMarkdownLabel, systemImage: "number")
                }

                Divider()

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
                    ForEach(allTints, id: \.tint) { item in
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
                    isFontPopoverPresented = true
                } label: {
                    Label(strings.settingsPersianFontLabel, systemImage: "textformat")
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
                    Label("Finder", systemImage: "folder")
                }

                Divider()

                Button(role: .destructive) {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.deleteBlock(block.id)
                    }
                } label: {
                    Label(strings.deleteLabel, systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(
                        width: KenarChromeMetrics.minimumHitTarget,
                        height: KenarChromeMetrics.minimumHitTarget
                    )
                    .contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(strings.moreActionsLabel)
            .opacity(showControls ? 1.0 : 0.0)
        }
        .frame(minHeight: KenarChromeMetrics.minimumHitTarget)
    }

    private func sizeBadge(for size: BlockSize) -> String {
        switch size {
        case .compactSquare: return "1×1"
        case .wideCompact: return "2×1"
        case .wideTall: return "2×2"
        }
    }

    private var allTints: [(tint: AccentTint, label: String)] {
        [
            (.neutral, "Neutral"),
            (.amber, "Amber"),
            (.sage, "Sage"),
            (.sky, "Sky"),
            (.rose, "Rose"),
            (.violet, "Violet"),
        ]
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
                    .font(.system(size: 11.5))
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
                .controlSize(.mini)
            }
        }
        .padding(12)
        .frame(width: 280)
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }
}
