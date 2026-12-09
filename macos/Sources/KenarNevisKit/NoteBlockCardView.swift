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

    @State private var isHovering = false
    @State private var isEditorFocused = false
    @State private var isFontPopoverPresented = false
    @State private var isMovePopoverPresented = false
    @State private var shareAnchorView: NSView?
    @State private var intrinsicContentHeight: CGFloat = 0
    @State private var attachmentsHeight: CGFloat = 0
    @State private var cardFrameInSidebar: CGRect = .zero
    @FocusState private var isFooterControlFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        store: WorkspaceStore,
        block: NoteBlock,
        cardWidth: CGFloat,
        isDropTarget: Bool
    ) {
        self.store = store
        self.block = block
        self.cardWidth = cardWidth
        self.isDropTarget = isDropTarget
    }

    public var body: some View {
        let isSelected = store.focusedBlockId == block.id
        let isFocused = isSelected && store.isTextInputActive && isEditorFocused
        let isBeingDraggedInStack = store.activeCardDrag?.draggedBlockId == block.id
            && store.activeCardDrag?.didSpringToFolderList == false
        let isFooterVisible = !isBeingDraggedInStack && (
            isHovering
                || isFocused
                || isFontPopoverPresented
                || isMovePopoverPresented
                || isFooterControlFocused
        )
        let strings = store.snapshot.strings
        let globalFont = store.snapshot.settings.fontPairing
        let hasShortcuts = !block.fileShortcuts.isEmpty
        let effectiveAttachmentsHeight = hasShortcuts ? (attachmentsHeight + 8) : 0
        let combinedIntrinsicHeight = intrinsicContentHeight + effectiveAttachmentsHeight
        let layout = NoteCardLayoutMetrics.resolve(
            intrinsicContentHeight: combinedIntrinsicHeight,
            cardWidth: cardWidth
        )
        let textAvailableWidth = max(40, cardWidth - (NoteCardLayoutMetrics.innerPadding * 2))
        let maxImagePreviewHeight = max(
            80,
            cardWidth - (NoteCardLayoutMetrics.innerPadding * 2) - 42
        )

        ZStack {
            if isBeingDraggedInStack {
                RoundedRectangle(
                    cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
                    style: .continuous
                )
                .fill(Color.accentColor.opacity(0.05))
                .overlay {
                    RoundedRectangle(
                        cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
                        style: .continuous
                    )
                    .strokeBorder(
                        Color.accentColor.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
                }
                .frame(maxWidth: .infinity)
                .frame(height: layout.cardHeight)
            } else {
                cardContent(
                    isSelected: isSelected,
                    isFocused: isFocused,
                    isFooterVisible: isFooterVisible,
                    strings: strings,
                    globalFont: globalFont,
                    hasShortcuts: hasShortcuts,
                    layout: layout,
                    textAvailableWidth: textAvailableWidth,
                    maxImagePreviewHeight: maxImagePreviewHeight
                )
            }
        }
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .named(EdgeSidebarCoordinateSpace.name))
                Color.clear
                    .preference(key: FolderCardFramesPreferenceKey.self, value: [block.id: frame])
                    .onAppear {
                        cardFrameInSidebar = frame
                    }
                    .onChange(of: frame) { _, newFrame in
                        cardFrameInSidebar = newFrame
                    }
            }
        }
    }

    @ViewBuilder
    private func cardContent(
        isSelected: Bool,
        isFocused: Bool,
        isFooterVisible: Bool,
        strings: LocalizedStrings,
        globalFont: FontPairing,
        hasShortcuts: Bool,
        layout: NoteCardLayoutMetrics.ResolvedLayout,
        textAvailableWidth: CGFloat,
        maxImagePreviewHeight: CGFloat
    ) -> some View {
        let startDragFromPoint: (CGPoint) -> Void = { sidebarPoint in
            let grabOffset = CGSize(
                width: sidebarPoint.x - cardFrameInSidebar.minX,
                height: sidebarPoint.y - cardFrameInSidebar.minY
            )
            store.beginCardDrag(
                blockId: block.id,
                cardHeight: layout.cardHeight,
                cardWidth: cardWidth,
                pointerLocation: sidebarPoint,
                grabOffset: grabOffset
            )
        }

        Group {
            if hasShortcuts {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        DualModeTextView(
                            markdown: block.markdown,
                            editMode: block.editMode,
                            globalPairing: globalFont,
                            blockOverride: block.fontOverride,
                            effectiveDirection: block.effectiveDirection,
                            tint: block.tint,
                            isDarkMode: colorScheme == .dark,
                            numeralKind: store.snapshot.settings.numeralKind,
                            searchQuery: store.snapshot.searchQuery,
                            isBlockFocused: isFocused,
                            isOverflowing: false,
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
                            },
                            onCardDragInitiated: startDragFromPoint
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: max(22, intrinsicContentHeight), alignment: .top)

                        FileShortcutStripView(
                            store: store,
                            blockId: block.id,
                            shortcuts: block.fileShortcuts,
                            availableWidth: textAvailableWidth,
                            maxImagePreviewHeight: maxImagePreviewHeight
                        )
                        .background {
                            GeometryReader { geo in
                                Color.clear
                                    .preference(key: ShortcutStripHeightKey.self, value: geo.size.height)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollDisabled(!isFocused || !layout.isOverflowing)
            } else {
                DualModeTextView(
                    markdown: block.markdown,
                    editMode: block.editMode,
                    globalPairing: globalFont,
                    blockOverride: block.fontOverride,
                    effectiveDirection: block.effectiveDirection,
                    tint: block.tint,
                    isDarkMode: colorScheme == .dark,
                    numeralKind: store.snapshot.settings.numeralKind,
                    searchQuery: store.snapshot.searchQuery,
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
                    },
                    onCardDragInitiated: startDragFromPoint
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onPreferenceChange(ShortcutStripHeightKey.self) { measuredHeight in
            if abs(attachmentsHeight - measuredHeight) > 0.5 {
                attachmentsHeight = measuredHeight
            }
        }
        .onChange(of: block.fileShortcuts.count) { _, newCount in
            if newCount == 0 {
                attachmentsHeight = 0
            }
        }
        .mask {
            bottomFadeMask(isOverflowing: layout.isOverflowing, isFooterVisible: isFooterVisible)
        }
        .padding(NoteCardLayoutMetrics.innerPadding)
        .frame(maxWidth: .infinity)
        .frame(height: layout.cardHeight)
        .overlay(alignment: .topTrailing) {
            pinButton(strings: strings)
                .padding(.top, 6)
                .padding(.trailing, 6)
        }
        .overlay(alignment: .bottom) {
            cardFooter(strings: strings, isVisible: isFooterVisible)
        }
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isFocused: isFocused || isSelected,
            isDropTarget: isDropTarget
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .gesture(
            DragGesture(
                minimumDistance: CardDragMetrics.dragMovementThreshold,
                coordinateSpace: .named(EdgeSidebarCoordinateSpace.name)
            )
            .onChanged { value in
                guard CardDragGesturePolicy.canStartImmediateDrag(
                    zone: .emptyPadding,
                    isEditing: isFocused
                ) else {
                    return
                }
                if store.activeCardDrag == nil {
                    startDragFromPoint(value.startLocation)
                }
                store.updateCardDrag(pointerLocation: value.location)
            }
            .onEnded { value in
                guard store.activeCardDrag?.draggedBlockId == block.id else { return }
                store.finishCardDrag(insidePanel: store.isPointInsideSidebar(value.location))
            }
        )
        .contextMenu {
            cardContextMenu(strings: strings)
        }
        .popover(isPresented: $isFontPopoverPresented, arrowEdge: .bottom) {
            BlockTypographyPopoverView(store: store, block: block)
        }
        .popover(isPresented: $isMovePopoverPresented, arrowEdge: .bottom) {
            MoveToFolderPopoverView(
                store: store,
                block: block,
                isPresented: $isMovePopoverPresented
            )
        }
        .onChange(of: store.movePopoverBlockId) { _, targetId in
            if targetId == block.id {
                isMovePopoverPresented = true
                store.movePopoverBlockId = nil
            }
        }
    }

    private struct ShortcutStripHeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }

    @ViewBuilder
    private func bottomFadeMask(isOverflowing: Bool, isFooterVisible: Bool) -> some View {
        if isOverflowing {
            GeometryReader { geo in
                let stops = NoteCardFooterMetrics.bottomFadeLocations(
                    contentHeight: geo.size.height,
                    isFooterVisible: isFooterVisible
                )
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: stops.opaqueEnd),
                        .init(color: .clear, location: stops.clearStart),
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
    private func cardFooter(strings: LocalizedStrings, isVisible: Bool) -> some View {
        let hitTarget = NoteCardFooterMetrics.buttonHitTarget
        let glyphSize = NoteCardFooterMetrics.iconGlyphSize

        HStack(spacing: 2) {
            // Leading group: Aa (FontPairing), Share (D4), More (ellipsis.circle)
            HStack(spacing: 0) {
                Button {
                    isFontPopoverPresented.toggle()
                } label: {
                    Text("Aa")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focused($isFooterControlFocused)
                .accessibilityLabel(strings.fontOverrideLabel)
                .help(strings.fontOverrideLabel)

                Button {
                    presentSharePicker()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: glyphSize, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focused($isFooterControlFocused)
                .background(
                    SharePickerAnchorView { view in
                        shareAnchorView = view
                    }
                )
                .accessibilityLabel(strings.shareLabel)
                .help(strings.shareLabel)

                Menu {
                    moreFooterMenu(strings: strings)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: glyphSize, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(.rect)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .focused($isFooterControlFocused)
                .accessibilityLabel(strings.moreActionsLabel)
                .help(strings.moreActionsLabel)
            }

            Spacer(minLength: 4)

            // Center: calendar icon + Rust-formatted last-modified date & time
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(.system(size: 11.5, weight: .regular))
                Text(block.formattedDate)
                    .font(.system(size: NoteCardFooterMetrics.timestampFontSize))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.tertiary)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 4)

            // Trailing group: Move to Folder (D9), Trash delete
            HStack(spacing: 0) {
                Button {
                    isMovePopoverPresented.toggle()
                } label: {
                    Image(systemName: "tray.and.arrow.up")
                        .font(.system(size: glyphSize, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focused($isFooterControlFocused)
                .accessibilityLabel(strings.moveToFolderLabel)
                .help("\(strings.moveToFolderLabel) (⌘⇧M)")

                Button {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.deleteBlock(block.id)
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: glyphSize, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focused($isFooterControlFocused)
                .accessibilityLabel(strings.deleteLabel)
                .help(strings.deleteLabel)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: NoteCardFooterMetrics.footerHeight)
        .frame(maxWidth: .infinity)
        .opacity(isVisible ? 1.0 : 0.0)
        .allowsHitTesting(isVisible)
        .animation(
            .easeInOut(duration: NoteCardFooterMetrics.revealDuration(reduceMotion: reduceMotion)),
            value: isVisible
        )
    }

    private func presentSharePicker() {
        let payload = NoteBlockSharePayload.text(for: block.markdown, editMode: block.editMode)
        let picker = NSSharingServicePicker(items: [payload])
        if let anchor = shareAnchorView {
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
    }

    @ViewBuilder
    private func moreFooterMenu(strings: LocalizedStrings) -> some View {
        Menu(strings.tintLabel) {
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
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                store.toggleBlockPin(block.id)
            }
        } label: {
            Label(
                block.pinned ? strings.unpinLabel : strings.pinLabel,
                systemImage: block.pinned ? "pin.slash" : "pin"
            )
        }

        Button {
            store.focusedBlockId = block.id
            withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                store.toggleBlockEditMode(block.id)
            }
        } label: {
            Label(
                "\(block.editMode == .rendered ? strings.markdownModeLabel : strings.renderedModeLabel) (⌘E)",
                systemImage: block.editMode == .rendered
                    ? "chevron.left.forwardslash.chevron.right"
                    : "doc.richtext"
            )
        }

        Button {
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                _ = store.duplicateBlock(block.id)
            }
        } label: {
            Label(strings.duplicateLabel, systemImage: "plus.square.on.square")
        }

        Divider()

        Button {
            let url = URL(fileURLWithPath: block.filePath)
            store.revealInFinderHandler(url)
        } label: {
            Label(strings.revealInFinderLabel, systemImage: "folder")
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
            withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                _ = store.duplicateBlock(block.id)
            }
        } label: {
            Label(strings.duplicateLabel, systemImage: "plus.square.on.square")
        }

        Button {
            let url = URL(fileURLWithPath: block.filePath)
            store.revealInFinderHandler(url)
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

struct BlockTypographyPopoverView: View {
    static let globalDefaultTag = ""

    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock

    static func globalDefaultOptionLabel(family: String) -> String {
        "Global (\(family))"
    }

    private var liveBlock: NoteBlock {
        store.snapshot.blocks.first(where: { $0.id == block.id }) ?? block
    }

    private var currentOverride: BlockFontOverride {
        liveBlock.fontOverride ?? BlockFontOverride(
            persianFamily: nil,
            latinFamily: nil,
            fontSize: nil,
            writingDirection: nil
        )
    }

    var persianFontSelection: String {
        currentOverride.persianFamily ?? Self.globalDefaultTag
    }

    var latinFontSelection: String {
        currentOverride.latinFamily ?? Self.globalDefaultTag
    }

    func selectPersianFont(_ tag: String) {
        updateFontFamily(tag, at: \.persianFamily)
    }

    func selectLatinFont(_ tag: String) {
        updateFontFamily(tag, at: \.latinFamily)
    }

    private func updateFontFamily(
        _ tag: String,
        at keyPath: WritableKeyPath<BlockFontOverride, String?>
    ) {
        var next = currentOverride
        next[keyPath: keyPath] = tag == Self.globalDefaultTag ? nil : tag
        store.setBlockFontOverride(block.id, overrideValue: next)
    }

    @ViewBuilder
    private func fontFamilyPicker(
        label: String,
        globalFamily: String,
        families: [String],
        selection: @escaping () -> String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        Picker(
            label,
            selection: Binding(get: selection, set: onSelect)
        ) {
            Text(Self.globalDefaultOptionLabel(family: globalFamily))
                .tag(Self.globalDefaultTag)
            ForEach(families, id: \.self) { fam in
                Text(fam).tag(fam)
            }
        }
    }

    var body: some View {
        let strings = store.snapshot.strings
        let families = FontCascadeManager.shared.availableFontFamilies()

        VStack(alignment: .leading, spacing: 10) {
            fontFamilyPicker(
                label: strings.settingsPersianFontLabel,
                globalFamily: store.snapshot.settings.fontPairing.persianFamily,
                families: families,
                selection: { persianFontSelection },
                onSelect: { selectPersianFont($0) }
            )

            fontFamilyPicker(
                label: strings.settingsLatinFontLabel,
                globalFamily: store.snapshot.settings.fontPairing.latinFamily,
                families: families,
                selection: { latinFontSelection },
                onSelect: { selectLatinFont($0) }
            )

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

/// Captures the backing `NSView` so `NSSharingServicePicker` anchors cleanly to the Share footer button.
private struct SharePickerAnchorView: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            onResolve(view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolve(nsView)
        }
    }
}

/// Popover listing all other Folders (blue folder icon, name, note count) plus a `"New Folder…"`
/// row at the bottom (`docs/specs/edge-sidebar-shell.md` §5.6.2, D9).
private struct MoveToFolderPopoverView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock
    @Binding var isPresented: Bool

    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @FocusState private var isNewFolderFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let strings = store.snapshot.strings
        let destinations = store.snapshot.folders.filter { $0.id != block.folderId }
        let numeralKind = store.snapshot.settings.numeralKind

        VStack(alignment: .leading, spacing: 4) {
            if !destinations.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(destinations, id: \.id) { folder in
                            Button {
                                isPresented = false
                                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                                    store.moveBlock(block.id, toFolderId: folder.id)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 14, weight: .regular))
                                        .foregroundStyle(Color.accentColor)

                                    Text(folder.name)
                                        .font(.system(size: 13))
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    Spacer(minLength: 8)

                                    Text(formatNumerals(text: "\(folder.blockCount)", kind: numeralKind))
                                        .font(.system(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .frame(minHeight: KenarChromeMetrics.minimumHitTarget)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)

                Divider()
                    .padding(.vertical, 2)
            }

            if isCreatingFolder {
                HStack(spacing: 6) {
                    TextField(strings.newFolderLabel, text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .focused($isNewFolderFieldFocused)
                        .onSubmit {
                            commitCreateAndMove()
                        }

                    Button {
                        commitCreateAndMove()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accentColor)
                            .frame(
                                width: KenarChromeMetrics.minimumHitTarget,
                                height: KenarChromeMetrics.minimumHitTarget
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(strings.newFolderLabel)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .onAppear {
                    store.setTextInputFocus(true)
                    isNewFolderFieldFocused = true
                }
                .onDisappear {
                    store.setTextInputFocus(false)
                }
            } else {
                Button {
                    isCreatingFolder = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Color.accentColor)
                        Text(strings.newFolderEllipsisLabel)
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: KenarChromeMetrics.minimumHitTarget)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.newFolderEllipsisLabel)
            }
        }
        .padding(8)
        .frame(width: 228)
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }

    private func commitCreateAndMove() {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isPresented = false
        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
            _ = store.createFolderAndMoveBlock(block.id, newFolderName: trimmed)
        }
    }
}

/// Floating lifted preview of a dragged `NoteBlock` card (`1.03` scale + deepened shadow
/// `y: 8, blur: 20, black @ 18%`, spec §5.6.1). Rendered at the root of `EdgeSidebarRootView`
/// so it stays smoothly attached to the pointer even across Folder View -> Folder List transitions.
public struct LiftedNoteCardOverlayView: View {
    let block: NoteBlock
    let width: CGFloat
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(block: NoteBlock, width: CGFloat, height: CGFloat) {
        self.block = block
        self.width = width
        self.height = height
    }

    public var body: some View {
        let plainBody = markdownToPlainText(markdown: block.markdown)
        let lines = plainBody.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let titleLine = lines.first.map(String.init) ?? block.title
        let bodyRemainder = lines.count > 1 ? String(lines[1]) : ""
        let naturalDirection: LayoutDirection = block.effectiveDirection == .rightToLeft
            ? .rightToLeft
            : .leftToRight

        VStack(alignment: .leading, spacing: 6) {
            Text(titleLine.isEmpty ? block.title : titleLine)
                .font(.system(size: KenarTypographyMetrics.cardTitleFontSize, weight: .semibold))
                .foregroundStyle(KenarPalette.titleColor(for: block.tint, colorScheme: colorScheme))
                .lineLimit(2)

            if !bodyRemainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(bodyRemainder)
                    .font(.system(size: KenarTypographyMetrics.defaultBodyFontSize))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(6)
            }
            Spacer(minLength: 0)
        }
        .environment(\.layoutDirection, naturalDirection)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(NoteCardLayoutMetrics.innerPadding)
        .frame(width: width, height: height)
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isFocused: true,
            isDropTarget: false
        )
        .scaleEffect(CardDragMetrics.liftScale)
        .shadow(
            color: Color.black.opacity(CardDragMetrics.liftedShadowOpacity),
            radius: CardDragMetrics.liftedShadowRadius,
            x: 0,
            y: CardDragMetrics.liftedShadowY
        )
        .allowsHitTesting(false)
    }
}
