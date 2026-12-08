import AppKit
import SwiftUI
import KenarNevisCoreBindings

public struct EdgeSidebarRootView: View {
    @ObservedObject var store: WorkspaceStore
    @FocusState private var isSearchFieldFocused: Bool
    @State private var isNewFolderPromptVisible = false
    @State private var folderDraftName = ""
    @State private var renamingFolder: FolderSummary?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let snapshot = store.snapshot
        let strings = snapshot.strings

        VStack(spacing: 8) {
            topHeaderBar(snapshot: snapshot, strings: strings)
            folderStripBar(snapshot: snapshot, strings: strings)
            searchBar(snapshot: snapshot, strings: strings)

            if isNewFolderPromptVisible || renamingFolder != nil {
                folderInlineEditor(strings: strings)
            }

            BentoGridView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .environment(\.layoutDirection, store.uiLayoutDirection)
        .onChange(of: store.isSearchFocusedRequested) { _, requested in
            if requested {
                isSearchFieldFocused = true
                store.isSearchFocusedRequested = false
            }
        }
        .popover(isPresented: $store.isSettingsPresented, arrowEdge: .bottom) {
            SettingsPopoverView(store: store)
        }
    }

    @ViewBuilder
    private func topHeaderBar(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        HStack(spacing: 8) {
            Text(strings.appName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            // Quick Bilingual Chrome Toggle (`FA` <-> `EN`)
            Button {
                store.updateSettings { settings in
                    if settings.uiLocale == .fa {
                        settings.uiLocale = .en
                        settings.calendarKind = .gregorian
                        settings.numeralKind = .latin
                    } else {
                        settings.uiLocale = .fa
                        settings.calendarKind = .jalali
                        settings.numeralKind = .persian
                    }
                }
            } label: {
                Text(snapshot.settings.uiLocale == .fa ? "FA" : "EN")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background {
                        Capsule().fill(Color.primary.opacity(0.08))
                    }
            }
            .buttonStyle(.plain)
            .help(strings.settingsLanguageLabel)

            // New NoteBlock (`⌘N`)
            Button {
                withAnimation(KenarMotion.tapTransition(reduceMotion: reduceMotion)) {
                    _ = store.createBlock()
                }
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("\(strings.newBlockLabel) (⌘N)")

            // Keep Sidebar Open Pin
            Button {
                store.toggleKeepSidebarOpen()
            } label: {
                Image(
                    systemName: snapshot.settings.keepSidebarOpen ? "pin.fill" : "pin"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    snapshot.settings.keepSidebarOpen ? Color.accentColor : Color.secondary
                )
                .frame(width: 26, height: 26)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(
                snapshot.settings.keepSidebarOpen
                    ? strings.keepOpenLabel
                    : strings.autoHideLabel
            )

            // Settings (`⌘,`)
            Button {
                store.isSettingsPresented.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("\(strings.settingsLabel) (⌘,)")
        }
        .padding(.horizontal, 14)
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
                        .padding(.vertical, 4)
                        .background {
                            Capsule()
                                .fill(
                                    isSelected
                                        ? Color.primary.opacity(0.14)
                                        : Color.primary.opacity(0.05)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(strings.renameFolderLabel) {
                            folderDraftName = folder.name
                            renamingFolder = folder
                            isNewFolderPromptVisible = false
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
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background {
                            Circle().fill(Color.primary.opacity(0.06))
                        }
                }
                .buttonStyle(.plain)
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
            .onSubmit {
                commitFolderDraft()
            }

            Button("OK") {
                commitFolderDraft()
            }
            .controlSize(.mini)
            .buttonStyle(.borderedProminent)

            Button {
                isNewFolderPromptVisible = false
                renamingFolder = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        }
        .padding(.horizontal, 12)
    }

    private func commitFolderDraft() {
        let trimmed = folderDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isNewFolderPromptVisible = false
            renamingFolder = nil
            return
        }
        if let target = renamingFolder {
            store.renameFolder(target.id, to: trimmed)
        } else {
            store.createFolder(named: trimmed)
        }
        folderDraftName = ""
        isNewFolderPromptVisible = false
        renamingFolder = nil
    }

    @ViewBuilder
    private func searchBar(snapshot: WorkspaceSnapshot, strings: LocalizedStrings) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            TextField(
                strings.searchPlaceholder,
                text: Binding(
                    get: { snapshot.searchQuery },
                    set: { store.setSearchQuery($0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .focused($isSearchFieldFocused)

            if !snapshot.searchQuery.isEmpty {
                Button {
                    store.setSearchQuery("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            Capsule()
                .fill(Color.primary.opacity(0.06))
        }
        .padding(.horizontal, 12)
    }
}
