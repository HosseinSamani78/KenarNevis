import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Single-column full-width floating `NoteBlock` card (`docs/specs/edge-sidebar-shell.md` §5.1, §5.2).
/// Shrinks cleanly to fit short notes, caps at an exact square (`height == width`) with a bottom-edge
/// alpha fade mask for long notes, reserves a dedicated `32pt` footer strip so controls never overlap
/// note text, and excludes the pin corner opposite the note's reading start.
public struct NoteBlockCardView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock
    let cardWidth: CGFloat
    let isDropTarget: Bool

    @State private var isHovering = false
    @State private var isPinHovering = false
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
        let textAvailableWidth = max(40, cardWidth - (NoteCardLayoutMetrics.horizontalPadding * 2))
        let maxImagePreviewHeight = max(
            80,
            cardWidth - NoteCardLayoutMetrics.totalVerticalChrome - 48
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

    /// Resolves whether the card's first visible line is RTL so both `pinButton` and
    /// `DualModeTextView`'s `NSTextContainer.exclusionPaths` agree on the exact same corner.
    public static func resolveFirstLineIsRTL(
        markdown: String,
        explicitDirection: WritingDirection,
        fallbackDirection: WritingDirection
    ) -> Bool {
        if explicitDirection != .auto {
            return explicitDirection == .rightToLeft
        }
        let doc = parseMarkdownSpans(markdown: markdown)
        if let firstContentLine = doc.lines.first(where: { $0.kind != .blank }) {
            switch firstContentLine.kind {
            case .codeFenceDelimiter, .codeFenceBody:
                return false
            default:
                if firstContentLine.detectedDirection != .auto {
                    return firstContentLine.detectedDirection == .rightToLeft
                }
            }
        }
        return fallbackDirection == .rightToLeft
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
        let explicitDirection = block.fontOverride?.writingDirection ?? globalFont.writingDirection
        let firstLineIsRTL = Self.resolveFirstLineIsRTL(
            markdown: block.markdown,
            explicitDirection: explicitDirection,
            fallbackDirection: block.effectiveDirection
        )
        let pinCorner: PinExclusionCorner = firstLineIsRTL ? .topLeft : .topRight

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

        VStack(spacing: 0) {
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
                                pinExclusionCorner: pinCorner,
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
                            .frame(height: max(NoteCardLayoutMetrics.minContentHeight, intrinsicContentHeight), alignment: .top)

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
                        pinExclusionCorner: pinCorner,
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
            .padding(.top, NoteCardLayoutMetrics.topPadding)
            .padding(.horizontal, NoteCardLayoutMetrics.horizontalPadding)
            .padding(.bottom, NoteCardLayoutMetrics.bottomContentGap)

            // Dedicated 32pt footer band below content — text never overlaps footer actions.
            cardFooter(strings: strings, isVisible: isFooterVisible)
        }
        .frame(maxWidth: .infinity)
        .frame(height: layout.cardHeight)
        .overlay(alignment: .top) {
            // Explicit physical LTR container so parent RTL chrome never flips the pin
            // onto the start of an English first line (or vice versa).
            HStack(spacing: 0) {
                if firstLineIsRTL {
                    pinButton(strings: strings)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    pinButton(strings: strings)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(.top, 8)
            .padding(.horizontal, 8)
        }
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isSelected: isSelected,
            isEditing: isFocused,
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
        let isCompactWidth = cardWidth < 268

        ZStack {
            // Resting timestamp spans full width so Persian Jalali dates never truncate.
            if !isVisible {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11, weight: .regular))
                    Text(block.formattedDate)
                        .font(.kenar(size: NoteCardFooterMetrics.timestampFontSize, weight: .regular))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(.secondary.opacity(0.48))
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .combine)
            }

            // Active hover/focus controls + centered timestamp with generous breathing room.
            HStack(spacing: 2) {
                // Leading group: Aa (FontPairing), Share (D4), More
                HStack(spacing: 0) {
                    FooterActionButton(
                        accessibilityLabel: strings.fontOverrideLabel,
                        helpText: strings.fontOverrideLabel,
                        hitTarget: hitTarget,
                        focusBinding: $isFooterControlFocused
                    ) {
                        isFontPopoverPresented.toggle()
                    } label: {
                        Text("Aa")
                            .font(.kenar(size: 13, weight: .semibold))
                    }

                    FooterActionButton(
                        accessibilityLabel: strings.shareLabel,
                        helpText: strings.shareLabel,
                        hitTarget: hitTarget,
                        focusBinding: $isFooterControlFocused
                    ) {
                        presentSharePicker()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: glyphSize, weight: .regular))
                    }
                    .background(
                        SharePickerAnchorView { view in
                            shareAnchorView = view
                        }
                    )

                    FooterActionMenu(
                        accessibilityLabel: strings.moreActionsLabel,
                        helpText: strings.moreActionsLabel,
                        hitTarget: hitTarget,
                        glyphSize: glyphSize,
                        layoutDirection: store.uiLayoutDirection,
                        focusBinding: $isFooterControlFocused
                    ) {
                        moreFooterNativeMenuItems(strings: strings)
                    }
                }

                Spacer(minLength: 2)

                if !isCompactWidth {
                    HStack(spacing: 3) {
                        if cardWidth >= 312 {
                            Image(systemName: "calendar")
                                .font(.system(size: 10.5, weight: .regular))
                        }
                        Text(block.formattedDate)
                            .font(.kenar(size: 11, weight: .regular))
                            .monospacedDigit()
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .layoutPriority(1)
                    .foregroundStyle(.secondary.opacity(0.82))
                    .accessibilityElement(children: .combine)
                }

                Spacer(minLength: 2)

                // Trailing group: Move to Folder (D9), Trash delete
                HStack(spacing: 0) {
                    FooterActionButton(
                        accessibilityLabel: strings.moveToFolderLabel,
                        helpText: "\(strings.moveToFolderLabel) (⌘⇧M)",
                        hitTarget: hitTarget,
                        focusBinding: $isFooterControlFocused
                    ) {
                        isMovePopoverPresented.toggle()
                    } label: {
                        Image(systemName: "tray.and.arrow.up")
                            .font(.system(size: glyphSize, weight: .regular))
                    }

                    FooterActionButton(
                        accessibilityLabel: strings.deleteLabel,
                        helpText: strings.deleteLabel,
                        hitTarget: hitTarget,
                        isDestructive: true,
                        focusBinding: $isFooterControlFocused
                    ) {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.deleteBlock(block.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: glyphSize, weight: .regular))
                    }
                }
            }
            .opacity(isVisible ? 1.0 : 0.0)
            .allowsHitTesting(isVisible)
        }
        .padding(.horizontal, 8)
        .frame(height: NoteCardFooterMetrics.footerHeight)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(isVisible ? 0.07 : 0.0))
                .frame(height: 0.5)
                .padding(.horizontal, 12)
        }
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

    private func moreFooterNativeMenuItems(strings: LocalizedStrings) -> [KenarNativeMenuItem] {
        let locale = store.snapshot.settings.uiLocale
        let tintItems: [KenarNativeMenuItem] = KenarPalette.allTints.map { item in
            let label = KenarPalette.localizedLabel(for: item.tint, locale: locale)
            return .action(
                title: label,
                isChecked: block.tint == item.tint
            ) {
                store.setBlockTint(block.id, tint: item.tint)
            }
        }

        return [
            .submenu(title: strings.tintLabel, systemImage: "paintpalette", items: tintItems),
            .action(
                title: block.pinned ? strings.unpinLabel : strings.pinLabel,
                systemImage: block.pinned ? "pin.slash" : "pin"
            ) {
                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                    store.toggleBlockPin(block.id)
                }
            },
            .action(
                title: "\(block.editMode == .rendered ? strings.markdownModeLabel : strings.renderedModeLabel) (⌘E)",
                systemImage: block.editMode == .rendered
                    ? "chevron.left.forwardslash.chevron.right"
                    : "doc.richtext"
            ) {
                store.focusedBlockId = block.id
                withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                    store.toggleBlockEditMode(block.id)
                }
            },
            .action(
                title: strings.duplicateLabel,
                systemImage: "plus.square.on.square"
            ) {
                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                    _ = store.duplicateBlock(block.id)
                }
            },
            .separator,
            .action(
                title: strings.revealInFinderLabel,
                systemImage: "folder"
            ) {
                let url = URL(fileURLWithPath: block.filePath)
                store.revealInFinderHandler(url)
            },
        ]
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
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    block.pinned
                        ? KenarPalette.titleColor(for: block.tint, colorScheme: colorScheme)
                        : (isPinHovering ? Color.primary : Color.secondary)
                )
                .frame(
                    width: KenarChromeMetrics.minimumHitTarget,
                    height: KenarChromeMetrics.minimumHitTarget
                )
                .background {
                    if isPinHovering {
                        Circle().fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isPinHovering = hovering
        }
        .opacity(showPin ? 1.0 : 0.0)
        .allowsHitTesting(showPin)
        .accessibilityLabel(label)
        .help(label)
        .animation(.easeInOut(duration: 0.14), value: showPin)
    }

    @ViewBuilder
    private func cardContextMenu(strings: LocalizedStrings) -> some View {
        let locale = store.snapshot.settings.uiLocale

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

        Menu(strings.tintLabel) {
            ForEach(KenarPalette.allTints, id: \.tint) { item in
                let label = KenarPalette.localizedLabel(for: item.tint, locale: locale)
                Button {
                    store.setBlockTint(block.id, tint: item.tint)
                } label: {
                    if block.tint == item.tint {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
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
            Label(strings.fontOverrideLabel, systemImage: "textformat")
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
            Menu(strings.moveToFolderLabel) {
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

private struct FooterActionButton<LabelContent: View>: View {
    let accessibilityLabel: String
    let helpText: String
    let hitTarget: CGFloat
    var isDestructive: Bool = false
    let focusBinding: FocusState<Bool>.Binding
    let action: () -> Void
    @ViewBuilder let label: () -> LabelContent

    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            label()
                .foregroundStyle(
                    isHovering
                        ? (isDestructive ? Color.red : Color.primary)
                        : Color.secondary
                )
                .frame(width: hitTarget, height: hitTarget)
                .background {
                    if isHovering {
                        shape.fill(
                            isDestructive
                                ? Color.red.opacity(0.12)
                                : Color.primary.opacity(0.08)
                        )
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused(focusBinding)
        .onHover { hovering in
            isHovering = hovering
        }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

private struct FooterActionMenu: View {
    let accessibilityLabel: String
    let helpText: String
    let hitTarget: CGFloat
    let glyphSize: CGFloat
    let layoutDirection: LayoutDirection
    let focusBinding: FocusState<Bool>.Binding
    let buildItems: () -> [KenarNativeMenuItem]

    @State private var isHovering = false
    @State private var anchorView: NSView?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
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
            Image(systemName: "ellipsis")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                .frame(width: hitTarget, height: hitTarget)
                .background {
                    if isHovering {
                        shape.fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background(
            KenarMenuAnchorView(layoutDirection: layoutDirection) { view in
                anchorView = view
            }
        )
        .focused(focusBinding)
        .onHover { hovering in
            isHovering = hovering
        }
        .accessibilityLabel(accessibilityLabel)
        .help(helpText)
    }
}

struct BlockTypographyPopoverView: View {
    static let globalDefaultTag = ""

    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock

    static func globalDefaultOptionLabel(family: String, prefix: String = "Global") -> String {
        "\(prefix) (\(family))"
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
    private func fontFamilyRow(
        label: String,
        globalFamily: String,
        globalPrefix: String,
        families: [String],
        selection: @escaping () -> String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Picker(
                label,
                selection: Binding(get: selection, set: onSelect)
            ) {
                Text(Self.globalDefaultOptionLabel(family: globalFamily, prefix: globalPrefix))
                    .tag(Self.globalDefaultTag)
                ForEach(families, id: \.self) { fam in
                    Text(fam).tag(fam)
                }
            }
            .labelsHidden()
            .frame(width: 172)
        }
    }

    var body: some View {
        let strings = store.snapshot.strings
        let families = FontCascadeManager.shared.availableFontFamilies()
        let activeSize = Double(currentOverride.fontSize ?? store.snapshot.settings.fontPairing.fontSize)
        let formattedSize = formatNumerals(
            text: String(format: "%.1f", activeSize),
            kind: store.snapshot.settings.numeralKind
        )

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(strings.fontOverrideLabel)
                    .font(.kenar(size: 14, weight: .semibold))
                Spacer()
                Button(strings.resetLabel) {
                    store.setBlockFontOverride(block.id, overrideValue: nil)
                }
                .controlSize(.small)
                .disabled(liveBlock.fontOverride == nil)
            }

            VStack(alignment: .leading, spacing: 10) {
                fontFamilyRow(
                    label: strings.settingsPersianFontLabel,
                    globalFamily: store.snapshot.settings.fontPairing.persianFamily,
                    globalPrefix: strings.globalDefaultPrefix,
                    families: families,
                    selection: { persianFontSelection },
                    onSelect: { selectPersianFont($0) }
                )

                fontFamilyRow(
                    label: strings.settingsLatinFontLabel,
                    globalFamily: store.snapshot.settings.fontPairing.latinFamily,
                    globalPrefix: strings.globalDefaultPrefix,
                    families: families,
                    selection: { latinFontSelection },
                    onSelect: { selectLatinFont($0) }
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(strings.settingsDirectionLabel)
                    .font(.kenar(size: KenarTypographyMetrics.settingsCaptionFontSize, weight: .medium))
                    .foregroundStyle(.secondary)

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
                    Text(strings.directionAutoLabel).tag(WritingDirection.auto)
                    Text(strings.directionRtlLabel).tag(WritingDirection.rightToLeft)
                    Text(strings.directionLtrLabel).tag(WritingDirection.leftToRight)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(strings.settingsFontSizeLabel)
                        .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(formattedSize) pt")
                        .font(.kenarMono(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                Slider(
                    value: Binding(
                        get: { activeSize },
                        set: { val in
                            var next = currentOverride
                            next.fontSize = Float(val)
                            store.setBlockFontOverride(block.id, overrideValue: next)
                        }
                    ),
                    in: 11...22,
                    step: 0.5
                )
            }
        }
        .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
        .padding(16)
        .frame(width: 304)
        .background {
            KenarAppKitLayoutDirectionSync(layoutDirection: store.uiLayoutDirection)
        }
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

/// Popover listing all other Folders (folder icon, name, note count) plus a `"New Folder…"`
/// row at the bottom (`docs/specs/edge-sidebar-shell.md` §5.6.2, D9).
private struct MoveToFolderPopoverView: View {
    @ObservedObject var store: WorkspaceStore
    let block: NoteBlock
    @Binding var isPresented: Bool

    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var hoveredRowId: String?
    @FocusState private var isNewFolderFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let strings = store.snapshot.strings
        let destinations = store.snapshot.folders.filter { $0.id != block.folderId }
        let numeralKind = store.snapshot.settings.numeralKind
        let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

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
                                        .font(.system(size: KenarChromeMetrics.rowIconSize, weight: .regular))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: KenarChromeMetrics.rowIconBoxWidth, alignment: .center)

                                    Text(folder.name)
                                        .font(.kenar(size: 13.5, weight: .regular))
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer(minLength: 8)

                                    Text(formatNumerals(text: "\(folder.blockCount)", kind: numeralKind))
                                        .font(.kenarMono(size: 11.5, weight: .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 32)
                                .background {
                                    if hoveredRowId == folder.id {
                                        rowShape.fill(Color.primary.opacity(0.08))
                                    }
                                }
                                .contentShape(rowShape)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering {
                                    hoveredRowId = folder.id
                                } else if hoveredRowId == folder.id {
                                    hoveredRowId = nil
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 224)

                Divider()
                    .padding(.vertical, 4)
            }

            if isCreatingFolder {
                HStack(spacing: 8) {
                    TextField(strings.newFolderLabel, text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .font(.kenar(size: 13, weight: .regular))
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
                .padding(.horizontal, 4)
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
                            .font(.system(size: KenarChromeMetrics.rowIconSize, weight: .regular))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: KenarChromeMetrics.rowIconBoxWidth, alignment: .center)
                        Text(strings.newFolderEllipsisLabel)
                            .font(.kenar(size: 13.5, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background {
                        if hoveredRowId == "__new_folder__" {
                            rowShape.fill(Color.primary.opacity(0.08))
                        }
                    }
                    .contentShape(rowShape)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering {
                        hoveredRowId = "__new_folder__"
                    } else if hoveredRowId == "__new_folder__" {
                        hoveredRowId = nil
                    }
                }
                .accessibilityLabel(strings.newFolderEllipsisLabel)
            }
        }
        .padding(12)
        .frame(width: 240)
        .background {
            KenarAppKitLayoutDirectionSync(layoutDirection: store.uiLayoutDirection)
        }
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
                .font(.kenar(size: KenarTypographyMetrics.cardTitleFontSize, weight: .semibold))
                .foregroundStyle(KenarPalette.titleColor(for: block.tint, colorScheme: colorScheme))
                .lineLimit(2)

            if !bodyRemainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(bodyRemainder)
                    .font(.kenar(size: KenarTypographyMetrics.defaultBodyFontSize, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(6)
            }
            Spacer(minLength: 0)
        }
        .environment(\.layoutDirection, naturalDirection)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, NoteCardLayoutMetrics.topPadding)
        .padding(.horizontal, NoteCardLayoutMetrics.horizontalPadding)
        .padding(.bottom, NoteCardLayoutMetrics.topPadding)
        .frame(width: width, height: height)
        .kenarContentCardSurface(
            cornerRadius: KenarChromeMetrics.noteCardCornerRadius,
            tint: block.tint,
            isSelected: true,
            isEditing: false,
            isDropTarget: false,
            showsShadow: false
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
