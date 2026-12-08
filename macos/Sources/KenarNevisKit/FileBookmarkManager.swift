import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Creates, resolves, and loads thumbnails/icons for linked Finder files and images using macOS
/// security-scoped bookmarks so the Vault stays strictly text-only (`docs/specs/edge-sidebar-shell.md` §5.5, D5).
public enum FileBookmarkManager {
    public enum Resolution: Equatable, Sendable {
        case resolved(url: URL, isStale: Bool, refreshedBookmarkData: Data?)
        case missing
    }

    public static func isImageFile(at url: URL) -> Bool {
        if let resourceType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return resourceType.conforms(to: .image)
        }
        if !url.pathExtension.isEmpty,
           let extType = UTType(filenameExtension: url.pathExtension)
        {
            return extType.conforms(to: .image)
        }
        return false
    }

    /// Creates an opaque security-scoped bookmark for a local file URL.
    public static func createBookmarkData(for url: URL) throws -> Data {
        let standardized = url.standardizedFileURL
        do {
            return try standardized.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            return try standardized.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    /// Resolves an opaque bookmark back to its live URL, tracking moves/renames on disk and
    /// reporting `.missing` when the target file has been deleted.
    public static func resolveBookmark(from data: Data) -> Resolution {
        guard !data.isEmpty else { return .missing }

        var isStale = false
        var resolvedURL: URL?
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            resolvedURL = try? URL(
                resolvingBookmarkData: data,
                options: [.withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        }

        guard let url = resolvedURL else {
            return .missing
        }

        let exists = withSecurityScopedAccess(to: url) {
            FileManager.default.fileExists(atPath: url.path) && !isInsideTrash(url)
        }
        guard exists else {
            return .missing
        }

        let refreshedData: Data? = isStale ? (try? createBookmarkData(for: url)) : nil
        return .resolved(url: url, isStale: isStale, refreshedBookmarkData: refreshedData)
    }

    /// Resolves an image bookmark and decodes a memory-friendly thumbnail fitted to `maxPixelSize`.
    public static func loadThumbnail(
        from data: Data,
        maxPixelSize: CGFloat
    ) -> (image: NSImage?, resolution: Resolution) {
        let resolution = resolveBookmark(from: data)
        guard case let .resolved(url, _, _) = resolution else {
            return (nil, .missing)
        }

        let image: NSImage? = withSecurityScopedAccess(to: url) {
            let pixelLimit = max(64, Int(ceil(maxPixelSize * 2.0)))
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    let size = NSSize(width: cgImage.width, height: cgImage.height)
                    return NSImage(cgImage: cgImage, size: size)
                }
            }
            return NSImage(contentsOf: url)
        }
        return (image, resolution)
    }

    /// Resolves a bookmark and opens the linked file via `openHandler` while holding security scope.
    public static func openLinkedFile(
        from data: Data,
        openHandler: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) -> Resolution {
        let resolution = resolveBookmark(from: data)
        guard case let .resolved(url, _, _) = resolution else {
            return .missing
        }

        withSecurityScopedAccess(to: url) {
            _ = openHandler(url)
        }
        return resolution
    }

    private static func withSecurityScopedAccess<T>(to url: URL, _ body: () -> T) -> T {
        let didStartScope = url.startAccessingSecurityScopedResource()
        defer {
            if didStartScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return body()
    }

    /// Returns the macOS Finder file icon for a resolved URL.
    public static func fileIcon(for url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 20, height: 20)
        return icon
    }

    private static func isInsideTrash(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        return components.contains(".Trash")
    }
}

/// Decoded external drag-and-drop payload from Finder or another macOS app.
public enum ExternalDropPayload: Equatable, Sendable {
    case files([URL])
    case textOrURL(String)
}

/// Extracts dropped Finder files, web URLs, or plain text from SwiftUI `DropInfo` item providers.
public enum ExternalDropExtractor {
    public static let acceptedTypes: [UTType] = [
        .fileURL,
        .url,
        .utf8PlainText,
        .plainText,
    ]

    public static func canAccept(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { provider in
            acceptedTypes.contains { type in
                provider.hasItemConformingToTypeIdentifier(type.identifier)
            }
        }
    }

    public static func extract(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor (ExternalDropPayload?) -> Void
    ) {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        if !fileProviders.isEmpty {
            loadFileURLs(from: fileProviders) { urls in
                Task { @MainActor in
                    completion(urls.isEmpty ? nil : .files(urls))
                }
            }
            return
        }

        if let urlProvider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }) {
            loadURL(from: urlProvider) { url in
                Task { @MainActor in
                    guard let url else {
                        completion(nil)
                        return
                    }
                    if url.isFileURL {
                        completion(.files([url]))
                    } else {
                        completion(.textOrURL(url.absoluteString))
                    }
                }
            }
            return
        }

        if let textProvider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) {
            loadText(from: textProvider) { text in
                Task { @MainActor in
                    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    completion(trimmed.isEmpty ? nil : .textOrURL(trimmed))
                }
            }
            return
        }

        Task { @MainActor in
            completion(nil)
        }
    }

    private static func loadFileURLs(
        from providers: [NSItemProvider],
        completion: @escaping @Sendable ([URL]) -> Void
    ) {
        let group = DispatchGroup()
        let lock = NSLock()
        var indexedURLs: [(Int, URL)] = []

        for (index, provider) in providers.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let url = decodeURL(from: item), url.isFileURL {
                    lock.lock()
                    indexedURLs.append((index, url))
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            let ordered = indexedURLs.sorted(by: { $0.0 < $1.0 }).map(\.1)
            completion(ordered)
        }
    }

    private static func loadURL(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (URL?) -> Void
    ) {
        provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
            completion(decodeURL(from: item))
        }
    }

    private static func loadText(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        let typeId = provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
            ? UTType.utf8PlainText.identifier
            : UTType.plainText.identifier
        provider.loadItem(forTypeIdentifier: typeId, options: nil) { item, _ in
            if let str = item as? String {
                completion(str)
            } else if let nsStr = item as? NSString {
                completion(nsStr as String)
            } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                completion(str)
            } else {
                completion(nil)
            }
        }
    }

    private static func decodeURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let nsURL = item as? NSURL {
            return nsURL as URL
        }
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) {
                return url
            }
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: str)
            {
                return url
            }
        }
        if let str = item as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), url.scheme != nil {
                return url
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed)
            }
        }
        return nil
    }
}
