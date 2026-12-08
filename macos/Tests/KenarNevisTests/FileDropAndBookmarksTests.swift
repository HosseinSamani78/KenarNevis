import AppKit
import XCTest
@testable import KenarNevisKit
import KenarNevisCoreBindings

final class FileDropAndBookmarksTests: XCTestCase {
    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeTinyPNG(to url: URL) throws {
        // Valid 1x1 blue PNG image.
        let image = NSImage(size: NSSize(width: 40, height: 30))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 40, height: 30)).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            XCTFail("Failed to encode test PNG")
            return
        }
        try png.write(to: url)
    }

    @MainActor
    func testDroppingFinderFileOnStackAndCardCreatesAndAppendsWorkingBookmarksAcrossMoveAndRelaunch() throws {
        let root = try makeTempDirectory(prefix: "kn-file-drop")
        defer { try? FileManager.default.removeItem(at: root) }

        let configDir = root.appendingPathComponent("cfg", isDirectory: true)
        let vaultDir = root.appendingPathComponent("vault", isDirectory: true)
        let finderDir = root.appendingPathComponent("FinderSource", isDirectory: true)
        let movedDir = root.appendingPathComponent("MovedLocation", isDirectory: true)
        try FileManager.default.createDirectory(at: finderDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let invoiceURL = finderDir.appendingPathComponent("invoice.txt")
        try "Invoice #42".write(to: invoiceURL, atomically: true, encoding: .utf8)

        let imageURL = finderDir.appendingPathComponent("mountains.png")
        try writeTinyPNG(to: imageURL)

        let store = try WorkspaceStore(
            configDir: configDir.path,
            vaultOverride: vaultDir.path,
            seedIfEmpty: false
        )

        // 1. Drop Finder file onto Folder View stack -> new NoteBlock titled with filename.
        let createdIds = store.handleDroppedFilesOnStack([invoiceURL])
        XCTAssertEqual(createdIds.count, 1, "Dropping one Finder file must create one NoteBlock")
        let blockId = try XCTUnwrap(createdIds.first)

        let block = try XCTUnwrap(store.snapshot.blocks.first(where: { $0.id == blockId }))
        XCTAssertEqual(block.title, "invoice.txt", "NoteBlock must be titled with the dropped file name")
        XCTAssertEqual(block.fileShortcuts.count, 1, "New NoteBlock must contain one linked file shortcut")
        XCTAssertFalse(block.fileShortcuts[0].isImage, "Text file shortcut must not be flagged as an image")
        XCTAssertFalse(block.fileShortcuts[0].bookmarkData.isEmpty, "Bookmark data must be persisted")

        // 2. Drop an image file onto the existing NoteBlock card -> appends linked image shortcut.
        store.handleDroppedFilesOnBlock([imageURL], blockId: blockId)
        let updatedBlock = try XCTUnwrap(store.snapshot.blocks.first(where: { $0.id == blockId }))
        XCTAssertEqual(updatedBlock.fileShortcuts.count, 2, "Dropping onto an existing card must append a shortcut")
        XCTAssertTrue(updatedBlock.fileShortcuts[1].isImage, "PNG drop must be flagged as an image shortcut")

        // 3. Vault must remain text-only (no binary image or dropped file copied inside Vault).
        let folderPath = try XCTUnwrap(store.snapshot.folders.first?.folderPath)
        let vaultContents = try FileManager.default.contentsOfDirectory(atPath: folderPath)
        XCTAssertTrue(
            vaultContents.allSatisfy { $0.hasSuffix(".md") },
            "Vault must stay text-only; unexpected files in folder: \(vaultContents)"
        )

        // 4. Move both target files on disk, then relaunch WorkspaceStore.
        let movedInvoiceURL = movedDir.appendingPathComponent("invoice-renamed.txt")
        let movedImageURL = movedDir.appendingPathComponent("mountains-moved.png")
        try FileManager.default.moveItem(at: invoiceURL, to: movedInvoiceURL)
        try FileManager.default.moveItem(at: imageURL, to: movedImageURL)

        let relaunched = try WorkspaceStore(
            configDir: configDir.path,
            vaultOverride: vaultDir.path,
            seedIfEmpty: false
        )
        var openedURLs: [URL] = []
        relaunched.openFileHandler = { url in
            openedURLs.append(url)
            return true
        }

        let persistedBlock = try XCTUnwrap(relaunched.snapshot.blocks.first(where: { $0.id == blockId }))
        XCTAssertEqual(persistedBlock.fileShortcuts.count, 2, "Both shortcuts must persist across relaunch")

        // Opening the moved file shortcut must resolve to the moved path!
        let openResult = relaunched.openFileShortcut(persistedBlock.fileShortcuts[0], inBlock: blockId)
        guard case let .resolved(resolvedInvoiceURL, _, _) = openResult else {
            return XCTFail("Expected moved invoice bookmark to resolve, got \(openResult)")
        }
        XCTAssertEqual(
            resolvedInvoiceURL.resolvingSymlinksInPath().path,
            movedInvoiceURL.resolvingSymlinksInPath().path,
            "Security-scoped bookmark must follow moved file on disk across relaunch"
        )
        XCTAssertEqual(openedURLs.count, 1, "Opening a resolved shortcut must invoke openFileHandler once")

        // Loading the moved image thumbnail must produce a valid NSImage.
        let (thumbnail, imgResolution) = FileBookmarkManager.loadThumbnail(
            from: persistedBlock.fileShortcuts[1].bookmarkData,
            maxPixelSize: 280
        )
        guard case let .resolved(resolvedImgURL, _, _) = imgResolution else {
            return XCTFail("Expected moved image bookmark to resolve, got \(imgResolution)")
        }
        XCTAssertEqual(
            resolvedImgURL.resolvingSymlinksInPath().path,
            movedImageURL.resolvingSymlinksInPath().path,
            "Image bookmark must resolve to the moved image path across relaunch"
        )
        XCTAssertNotNil(thumbnail, "Resolved image bookmark must produce an inline thumbnail")

        // 5. Delete the target image file -> bookmark must resolve to .missing (triggers missing file chip).
        try FileManager.default.removeItem(at: movedImageURL)
        let (deletedThumb, deletedResolution) = FileBookmarkManager.loadThumbnail(
            from: persistedBlock.fileShortcuts[1].bookmarkData,
            maxPixelSize: 280
        )
        XCTAssertNil(deletedThumb, "Deleted image must not return a thumbnail")
        XCTAssertEqual(deletedResolution, .missing, "Deleted file bookmark must report .missing")
    }

    @MainActor
    func testDroppingExternalTextAndURLCreatesNewNoteBlocks() throws {
        let root = try makeTempDirectory(prefix: "kn-text-drop")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try WorkspaceStore(
            configDir: root.appendingPathComponent("cfg").path,
            vaultOverride: root.appendingPathComponent("vault").path,
            seedIfEmpty: false
        )

        let urlId = store.handleDroppedTextOrURL("https://developer.apple.com/macos")
        let textId = store.handleDroppedTextOrURL("Quick snippet from another app", atVisualIndex: 1)

        XCTAssertNotNil(urlId, "Dropping an external URL must create a NoteBlock")
        XCTAssertNotNil(textId, "Dropping external plain text must create a NoteBlock")
        XCTAssertEqual(store.snapshot.blocks.count, 2, "Two external drops must create two NoteBlocks")
        XCTAssertEqual(
            store.snapshot.blocks[0].markdown,
            "https://developer.apple.com/macos",
            "Dropped URL NoteBlock must contain the dropped URL"
        )
        XCTAssertEqual(
            store.snapshot.blocks[1].markdown,
            "Quick snippet from another app",
            "Dropped plain text NoteBlock must land at the requested visual index"
        )
    }

    func testDropGapMotionMatchesSpecSpringAndReduceMotionCrossfade() {
        XCTAssertEqual(
            KenarMotion.dropGapTransitionStyle(reduceMotion: false),
            .spring(response: 0.3, damping: 0.85),
            "Drop gap animation must use spring(response: 0.3, damping: 0.85)"
        )
        XCTAssertEqual(
            KenarMotion.dropGapTransitionStyle(reduceMotion: true),
            .crossfade(duration: 0.15),
            "Drop gap animation under Reduce Motion must be a 150ms crossfade"
        )
    }
}
