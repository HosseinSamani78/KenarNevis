import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Shared `≈52pt` standalone capsule Header Card for `EdgeSidebar` (`docs/specs/edge-sidebar-shell.md` §3.1).
/// Renders a `17pt` Bold leading title (plus optional back chevron for Folder View) and strictly two
/// `32pt` circular glass buttons (`magnifyingglass` and `plus`) grouped inside a `GlassEffectContainer`.
public struct EdgeSidebarHeaderCard: View {
    public static let capsuleHeight: CGFloat = KenarChromeMetrics.headerHeight
    public static let buttonDiameter: CGFloat = KenarChromeMetrics.headerButtonDiameter
    public static let trailingButtonSymbols: [String] = ["magnifyingglass", "plus"]

    public let title: String
    public let isSearchVisible: Bool
    public let searchAccessibilityLabel: String
    public let createAccessibilityLabel: String
    public let onBack: (() -> Void)?
    public let backAccessibilityLabel: String?
    public let onToggleSearch: () -> Void
    public let onCreate: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(
        title: String,
        isSearchVisible: Bool,
        searchAccessibilityLabel: String,
        createAccessibilityLabel: String,
        onBack: (() -> Void)? = nil,
        backAccessibilityLabel: String? = nil,
        onToggleSearch: @escaping () -> Void,
        onCreate: @escaping () -> Void
    ) {
        self.title = title
        self.isSearchVisible = isSearchVisible
        self.searchAccessibilityLabel = searchAccessibilityLabel
        self.createAccessibilityLabel = createAccessibilityLabel
        self.onBack = onBack
        self.backAccessibilityLabel = backAccessibilityLabel
        self.onToggleSearch = onToggleSearch
        self.onCreate = onCreate
    }

    public var body: some View {
        let titleColor: Color = (onBack != nil && colorScheme == .light)
            ? Color.accentColor
            : Color.primary

        HStack(spacing: 8) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(titleColor)
                        .frame(
                            width: KenarChromeMetrics.minimumHitTarget,
                            height: KenarChromeMetrics.minimumHitTarget
                        )
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(backAccessibilityLabel ?? title)
            }

            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            // Spec §3.1 & §6.1: two 32pt circular glass controls grouped in a GlassEffectContainer.
            KenarGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    KenarCircularGlassButton(
                        systemImage: Self.trailingButtonSymbols[0],
                        accessibilityLabel: searchAccessibilityLabel,
                        helpText: "\(searchAccessibilityLabel) (⌘F)",
                        diameter: Self.buttonDiameter,
                        isActive: isSearchVisible,
                        action: onToggleSearch
                    )

                    KenarCircularGlassButton(
                        systemImage: Self.trailingButtonSymbols[1],
                        accessibilityLabel: createAccessibilityLabel,
                        helpText: "\(createAccessibilityLabel) (⌘N)",
                        diameter: Self.buttonDiameter,
                        action: onCreate
                    )
                }
            }
        }
        .padding(.leading, onBack == nil ? 16 : 8)
        .padding(.trailing, 10)
        .frame(height: Self.capsuleHeight)
        .frame(maxWidth: .infinity)
        .kenarChromeSurface(in: Capsule())
    }
}

public struct EdgeSidebarRootView: View {
    @ObservedObject var store: WorkspaceStore
    @FocusState private var isSearchFieldFocused: Bool
    @FocusState private var isFolderDraftFocused: Bool
    @State private var isNewFolderPromptVisible = false
    @State private var folderDraftName = ""
    @State private var renamingFolder: FolderSummary?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot
        let strings = snapshot.strings

        VStack(spacing: KenarChromeMetrics.cardGap) {
            EdgeSidebarHeaderCard(
                title: strings.appName,
                isSearchVisible: store.isSearchVisible,
                searchAccessibilityLabel: strings.searchButtonLabel,
                createAccessibilityLabel: strings.newBlockLabel,
                onToggleSearch: {
                    withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                        store.toggleSearch()
                    }
                },
                onCreate: {
                    var createdId: String?
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        createdId = store.createBlock()
                    }
                    if let createdId {
                        store.requestEditorFocus(for: createdId)
                    }
                }
            )

            bodyCard(snapshot: snapshot, strings: strings)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, store.uiLayoutDirection)
        .onChange(of: store.isSearchFocusedRequested) { _, requested in
            if requested {
                store.setTextInputFocus(true)
                isSearchFieldFocused = true
                store.isSearchFocusedRequested = false
            }
        }
        .onChange(of: store.isSearchVisible) { _, visible in
            if !visible {
                isSearchFieldFocused = false
            }
        }
        .onChange(of: isSearchFieldFocused) { _, focused in
            if focused {
                store.setTextInputFocus(true)
            } else if !isFolderDraftFocused && store.editorFocusRequestBlockId == nil {
                store.setTextInputFocus(false)
            }
        }
        .onChange(of: isFolderDraftFocused) { _, focused in
            if focused {
                store.setTextInputFocus(true)
            } else if !isSearchFieldFocused && store.editorFocusRequestBlockId == nil {
                store.setTextInputFocus(false)
            }
        }
    }

    @ViewBuilder
    private func bodyCard(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        let bodyShape = RoundedRectangle(
            cornerRadius: KenarChromeMetrics.bodyCardCornerRadius,
            style: .continuous
        )

        VStack(spacing: 8) {
            VStack(spacing: 8) {
                if store.isSearchVisible {
                    searchBar(snapshot: snapshot, strings: strings)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .move(edge: .top))
                        )
                }
            }
            .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: store.isSearchVisible)

            folderStripBar(snapshot: snapshot, strings: strings)

            if isNewFolderPromptVisible || renamingFolder != nil {
                folderInlineEditor(strings: strings)
            }

            BentoGridView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomToolbar(strings: strings)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kenarChromeSurface(in: bodyShape)
    }

    @ViewBuilder
    private func bottomToolbar(strings: LocalizedStrings) -> some View {
        HStack {
            Spacer()

            KenarGlassGroup(spacing: 8) {
                KenarCircularGlassButton(
                    systemImage: "gearshape",
                    accessibilityLabel: strings.settingsLabel,
                    helpText: "\(strings.settingsLabel) (⌘,)",
                    diameter: KenarChromeMetrics.toolbarButtonDiameter,
                    symbolSize: 13,
                    isActive: store.isSettingsPresented
                ) {
                    store.isSettingsPresented.toggle()
                }
                .popover(isPresented: $store.isSettingsPresented, arrowEdge: .bottom) {
                    SettingsPopoverView(store: store)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background {
            Capsule()
                .fill(Color.primary.opacity(contrast == .increased ? 0.12 : 0.05))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.65 : 0.25),
                            lineWidth: contrast == .increased ? 1.25 : 0.5
                        )
                }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func folderStripBar(
        snapshot: WorkspaceSnapshot,
        strings: LocalizedStrings
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(snapshot.folders, id: \.id) { folder in
                    let isSelected = folder.id == snapshot.activeFolderId
                    let countStr = formatNumerals(
                        text: "\(folder.blockCount)",
                        kind: snapshot.settings.numeralKind
                    )

                    Button {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            store.selectFolder(folder.id)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(folder.name)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            Text(countStr)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            Capsule()
                                .fill(
                                    isSelected
                                        ? Color.primary.opacity(contrast == .increased ? 0.22 : 0.14)
                                        : Color.primary.opacity(0.05)
                                )
                        }
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(strings.renameFolderLabel) {
                            folderDraftName = folder.name
                            renamingFolder = folder
                            isNewFolderPromptVisible = false
                            store.setTextInputFocus(true)
                            isFolderDraftFocused = true
                        }
                        if snapshot.folders.count > 1 {
                            Button(strings.deleteFolderLabel, role: .destructive) {
                                store.deleteFolder(folder.id)
                            }
                        }
                    }
                }

                Button {
                    folderDraftName = ""
                    renamingFolder = nil
                    isNewFolderPromptVisible.toggle()
                    if isNewFolderPromptVisible {
                        store.setTextInputFocus(true)
                        isFolderDraftFocused = true
                    } else {
                        isFolderDraftFocused = false
                        store.setTextInputFocus(false)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(
                            width: KenarChromeMetrics.minimumHitTarget,
                            height: KenarChromeMetrics.minimumHitTarget
                        )
                        .background {
                            Circle().fill(Color.primary.opacity(0.06))
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.newFolderLabel)
                .help(strings.newFolderLabel)
            }
            .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private func folderInlineEditor(strings: LocalizedStrings) -> some View {
        HStack(spacing: 6) {
            TextField(
                renamingFolder != nil ? strings.renameFolderLabel : strings.newFolderLabel,
                text: $folderDraftName
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .focused($isFolderDraftFocused)
            .onSubmit {
                commitFolderDraft()
            }

            Button("OK") {
                commitFolderDraft()
            }
            .controlSize(.mini)
            .buttonStyle(.borderedProminent)

            Button {
                cancelFolderDraft()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(
                        width: KenarChromeMetrics.minimumHitTarget,
                        height: KenarChromeMetrics.minimumHitTarget
                    )
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.closeLabel)
            .help(strings.closeLabel)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.7 : 0.3),
                            lineWidth: contrast == .increased ? 1.25 : 0.75
                        )
                }
        }
        .padding(.horizontal, 12)
    }

    private func commitFolderDraft() {
        let trimmed = folderDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelFolderDraft()
            return
        }
        if let target = renamingFolder {
            store.renameFolder(target.id, to: trimmed)
        } else {
            store.createFolder(named: trimmed)
        }
        cancelFolderDraft()
    }

    private func cancelFolderDraft() {
        folderDraftName = ""
        isNewFolderPromptVisible = false
        renamingFolder = nil
        isFolderDraftFocused = false
        store.setTextInputFocus(false)
    }

    @ViewBuilder
    private func searchBar(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(
                strings.searchPlaceholder,
                text: Binding(
                    get: { snapshot.searchQuery },
                    set: { store.setSearchQuery($0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .focused($isSearchFieldFocused)

            if !snapshot.searchQuery.isEmpty {
                Button {
                    store.setSearchQuery("")
                    store.setTextInputFocus(true)
                    isSearchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(
                            width: KenarChromeMetrics.minimumHitTarget,
                            height: KenarChromeMetrics.minimumHitTarget
                        )
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.clearSearchLabel)
                .help(strings.clearSearchLabel)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(minHeight: 32)
        .background {
            Capsule()
                .fill(Color.primary.opacity(contrast == .increased ? 0.12 : 0.06))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.7 : 0.35),
                            lineWidth: contrast == .increased ? 1.25 : 0.75
                        )
                }
        }
        .padding(.horizontal, 12)
    }
}
