import AppKit
import SwiftUI
import KenarNevisCoreBindings

/// Renders linked Finder file shortcut chips, inline linked image thumbnails, and `"missing file"`
/// fallback chips inside a `NoteBlock` card (`docs/specs/edge-sidebar-shell.md` §5.5, D5).
struct FileShortcutStripView: View {
    @ObservedObject var store: WorkspaceStore
    let blockId: String
    let shortcuts: [FileShortcut]
    let availableWidth: CGFloat
    let maxImagePreviewHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(shortcuts, id: \.id) { shortcut in
                FileShortcutItemView(
                    store: store,
                    blockId: blockId,
                    shortcut: shortcut,
                    availableWidth: availableWidth,
                    maxImagePreviewHeight: maxImagePreviewHeight
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FileShortcutItemView: View {
    @ObservedObject var store: WorkspaceStore
    let blockId: String
    let shortcut: FileShortcut
    let availableWidth: CGFloat
    let maxImagePreviewHeight: CGFloat

    @State private var resolution: FileBookmarkManager.Resolution?
    @State private var thumbnail: NSImage?
    @State private var fileIcon: NSImage?
    @State private var isChipHovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strings = store.snapshot.strings

        Group {
            switch resolution {
            case .missing:
                missingFileChip(strings: strings)
            case let .resolved(url, _, _):
                if shortcut.isImage, let thumbnail {
                    imagePreviewView(image: thumbnail, resolvedURL: url, strings: strings)
                } else {
                    fileShortcutChip(resolvedURL: url, strings: strings)
                }
            case .none:
                // Initial lightweight placeholder before async bookmark resolution completes.
                fileShortcutChip(resolvedURL: nil, strings: strings)
            }
        }
        .contextMenu {
            if case .resolved = resolution {
                Button {
                    openShortcut()
                } label: {
                    Label(strings.openFileLabel, systemImage: "arrow.up.forward.square")
                }
            }
            Button(role: .destructive) {
                store.removeFileShortcut(shortcut.id, fromBlock: blockId)
            } label: {
                Label(strings.deleteLabel, systemImage: "trash")
            }
        }
        .task(id: "\(shortcut.id):\(shortcut.bookmarkData.hashValue):\(Int(availableWidth))") {
            resolveAndLoadPreview()
        }
    }

    @ViewBuilder
    private func imagePreviewView(
        image: NSImage,
        resolvedURL: URL,
        strings: LocalizedStrings
    ) -> some View {
        let aspectRatio = image.size.height > 0 ? (image.size.width / image.size.height) : 1.5
        let fittedHeight = min(maxImagePreviewHeight, max(48, availableWidth / max(0.35, aspectRatio)))
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        Button {
            openShortcut()
        } label: {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: availableWidth, height: fittedHeight)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        Color.primary.opacity(contrast == .increased ? 0.38 : 0.10),
                        lineWidth: contrast == .increased ? 1.25 : 0.75
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(resolvedURL.lastPathComponent), \(strings.openFileLabel)")
        .help(resolvedURL.lastPathComponent)
    }

    @ViewBuilder
    private func fileShortcutChip(
        resolvedURL: URL?,
        strings: LocalizedStrings
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let title = resolvedURL?.lastPathComponent ?? shortcut.displayName

        Button {
            openShortcut()
        } label: {
            HStack(spacing: 8) {
                if let fileIcon {
                    Image(nsImage: fileIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: shortcut.isImage ? "photo" : "doc")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18, height: 18)
                }

                Text(title)
                    .font(.kenar(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(isChipHovering ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(
                    Color.primary.opacity(
                        contrast == .increased
                            ? 0.10
                            : (isChipHovering ? 0.085 : 0.05)
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.35 : (isChipHovering ? 0.16 : 0.09)),
                    lineWidth: contrast == .increased ? 1.25 : 0.75
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isChipHovering = hovering
        }
        .accessibilityLabel("\(title), \(strings.openFileLabel)")
        .help(title)
    }

    @ViewBuilder
    private func missingFileChip(strings: LocalizedStrings) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.orange)

            Text(shortcut.displayName)
                .font(.kenar(size: 13, weight: .regular))
                .foregroundStyle(.secondary)
                .strikethrough()
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            Text(strings.missingFileLabel)
                .font(.kenar(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(Color.secondary.opacity(contrast == .increased ? 0.14 : 0.07))
        }
        .overlay {
            shape.strokeBorder(
                Color.secondary.opacity(contrast == .increased ? 0.55 : 0.28),
                style: StrokeStyle(lineWidth: contrast == .increased ? 1.25 : 0.75, dash: [4, 3])
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(shortcut.displayName), \(strings.missingFileLabel)")
    }

    private func openShortcut() {
        let result = store.openFileShortcut(shortcut, inBlock: blockId)
        resolution = result
        if case .missing = result {
            thumbnail = nil
            fileIcon = nil
        }
    }

    private func resolveAndLoadPreview() {
        let res: FileBookmarkManager.Resolution
        if shortcut.isImage {
            let (loadedImage, imgRes) = FileBookmarkManager.loadThumbnail(
                from: shortcut.bookmarkData,
                maxPixelSize: max(120, availableWidth)
            )
            thumbnail = loadedImage
            res = imgRes
        } else {
            thumbnail = nil
            res = FileBookmarkManager.resolveBookmark(from: shortcut.bookmarkData)
        }

        resolution = res
        if case let .resolved(url, _, _) = res {
            fileIcon = FileBookmarkManager.fileIcon(for: url)
            store.refreshFileShortcutIfStale(shortcut, inBlock: blockId, resolution: res)
        } else {
            fileIcon = nil
        }
    }
}
