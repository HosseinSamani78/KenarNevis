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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .help("\(backAccessibilityLabel ?? title) (⌘[)")
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .leading).combined(with: .opacity)
                )
            }

            Text(title)
                .id(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .transition(.opacity)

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
        .animation(KenarMotion.tapTransition(reduceMotion: reduceMotion), value: onBack != nil)
        .animation(KenarMotion.tapTransition(reduceMotion: reduceMotion), value: title)
    }
}

public struct EdgeSidebarRootView: View {
    @ObservedObject var store: WorkspaceStore
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot
        let strings = snapshot.strings
        let isFolderList = store.isOnFolderList
        let headerTitle = isFolderList
            ? strings.appName
            : (store.currentFolder?.name ?? strings.appName)

        VStack(spacing: KenarChromeMetrics.cardGap) {
            EdgeSidebarHeaderCard(
                title: headerTitle,
                isSearchVisible: store.isSearchVisible,
                searchAccessibilityLabel: strings.searchButtonLabel,
                createAccessibilityLabel: isFolderList ? strings.newFolderLabel : strings.newBlockLabel,
                onBack: isFolderList ? nil : {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.navigateBackToFolderList()
                    }
                },
                backAccessibilityLabel: strings.backLabel,
                onToggleSearch: {
                    withAnimation(KenarMotion.briskControl(reduceMotion: reduceMotion)) {
                        store.toggleSearch()
                    }
                },
                onCreate: {
                    if isFolderList {
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            _ = store.createFolderInInlineRenameMode()
                        }
                    } else {
                        var createdId: String?
                        withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                            createdId = store.createBlock()
                        }
                        if let createdId {
                            store.requestEditorFocus(for: createdId)
                        }
                    }
                }
            )

            ZStack {
                switch store.activeScreen {
                case .folderList:
                    FolderListBodyCardView(
                        store: store,
                        searchBarView: store.isSearchVisible
                            ? AnyView(searchBar(snapshot: snapshot, strings: strings))
                            : nil
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .leading),
                                removal: .move(edge: .leading)
                            )
                    )

                case .folderView:
                    folderViewBody(snapshot: snapshot, strings: strings)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .move(edge: .trailing),
                                    removal: .move(edge: .trailing)
                                )
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(KenarMotion.tapTransition(reduceMotion: reduceMotion), value: store.activeScreen)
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
            } else if store.editingFolderId == nil && store.editorFocusRequestBlockId == nil {
                store.setTextInputFocus(false)
            }
        }
    }

    @ViewBuilder
    private func folderViewBody(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 8) {
                if store.isSearchVisible {
                    searchBar(snapshot: snapshot, strings: strings)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .move(edge: .top))
                        )
                }

                FolderView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: store.isSearchVisible)

            if let toast = store.activeToast {
                workspaceToastBanner(toast: toast, strings: strings)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .bottom))
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(KenarMotion.briskControl(reduceMotion: reduceMotion), value: store.activeToast?.id)
    }

    @ViewBuilder
    private func workspaceToastBanner(
        toast: WorkspaceToast,
        strings: LocalizedStrings
    ) -> some View {
        HStack(spacing: 10) {
            Text(toast.message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if toast.canUndo {
                Button {
                    withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                        store.undoLastWorkspaceAction()
                    }
                } label: {
                    Text(strings.undoLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .frame(minHeight: KenarChromeMetrics.minimumHitTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.undoLabel)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, toast.canUndo ? 8 : 14)
        .frame(minHeight: 36)
        .kenarChromeSurface(in: Capsule())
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
        .padding(.horizontal, KenarChromeMetrics.bodyCardInnerInset)
    }
}
