import AppKit
import XCTest
import KenarNevisCoreBindings
@testable import KenarNevisKit

@MainActor
final class KenarNevisKitTests: XCTestCase {
    private func makeIsolatedDirs() throws -> (root: URL, config: String, vault: String) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KenarNevisTests-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let vault = root.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        return (root, config.path, vault.path)
    }

    func testWorkspaceStoreSingleColumnOrderAndVaultPersistenceAcrossRestart() throws {
        let dirs = try makeIsolatedDirs()
        defer { try? FileManager.default.removeItem(at: dirs.root) }

        let store = try WorkspaceStore(
            configDir: dirs.config,
            vaultOverride: dirs.vault,
            seedIfEmpty: false
        )
        XCTAssertEqual(store.snapshot.blocks.count, 0)

        let idA = try XCTUnwrap(
            store.createBlock(initialMarkdown: "# یادداشت الف\n- [ ] وظیفه اول")
        )
        let idB = try XCTUnwrap(
            store.createBlock(initialMarkdown: "**Note B**")
        )

        XCTAssertEqual(store.snapshot.blocks.count, 2, "two created blocks should be present")
        XCTAssertEqual(store.snapshot.blocks[0].id, idB, "newest unpinned block should appear first")
        XCTAssertEqual(store.snapshot.blocks[0].orderIndex, 0, "first block must have orderIndex 0")
        XCTAssertEqual(store.snapshot.blocks[1].id, idA, "earlier unpinned block should shift to index 1")
        XCTAssertEqual(store.snapshot.blocks[1].orderIndex, 1, "second block must have orderIndex 1")

        // Toggle checklist, pin idA so it floats ahead of idB, and set Pink tint.
        store.toggleChecklistLine(idA, lineIndex: 1)
        store.toggleBlockPin(idA)
        store.setBlockTint(idA, tint: .pink)

        XCTAssertEqual(store.snapshot.blocks[0].id, idA, "pinned block must float to index 0")
        XCTAssertEqual(store.snapshot.blocks[0].orderIndex, 0, "pinned block must have orderIndex 0")
        XCTAssertEqual(store.snapshot.blocks[0].tint, .pink, "pinned block must retain Pink tint")
        XCTAssertTrue(
            store.snapshot.blocks[0].markdown.contains("- [x] وظیفه اول"),
            "toggled checklist item must persist as checked"
        )
        XCTAssertEqual(store.snapshot.blocks[1].id, idB, "unpinned block must follow pinned block")
        XCTAssertEqual(store.snapshot.blocks[1].orderIndex, 1, "unpinned block must have orderIndex 1")

        // Reopen WorkspaceStore from same config/vault directories.
        let reopened = try WorkspaceStore(
            configDir: dirs.config,
            vaultOverride: nil,
            seedIfEmpty: false
        )
        XCTAssertEqual(reopened.snapshot.blocks.count, 2, "reopened vault must restore both blocks")
        XCTAssertEqual(reopened.snapshot.blocks[0].id, idA, "pinned block order must persist across restart")
        XCTAssertEqual(reopened.snapshot.blocks[0].tint, .pink, "Pink tint must persist across restart")
        XCTAssertTrue(reopened.snapshot.blocks[0].pinned, "pinned state must persist across restart")
    }

    func testDualModePasteboardCopiesPlainTextInRenderedAndRawInMarkdownFormat() throws {
        let sample = "# کنارنویس\n\nاین یک **متن مهم** با `کد` و [پیوند](https://apptorium.com) است.\n\n- [ ] خرید نان"
        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }

        let renderedCopied = DualModePasteboard.copyFullBlock(
            markdown: sample,
            mode: .rendered,
            pasteboard: pboard
        )
        XCTAssertEqual(
            renderedCopied,
            "کنارنویس\n\nاین یک متن مهم با کد و پیوند است.\n\nخرید نان",
            "Rendered mode copy must strip Markdown punctuation cleanly"
        )
        XCTAssertEqual(pboard.string(forType: .string), renderedCopied)

        // Partial mid-span selection with dangling leading `**` in Rendered mode:
        let partialRendered = DualModePasteboard.textForCopy(
            selectedRawText: "**متن مهم",
            mode: .rendered
        )
        XCTAssertEqual(partialRendered, "متن مهم")

        let rawCopied = DualModePasteboard.copyFullBlock(
            markdown: sample,
            mode: .markdownFormat,
            pasteboard: pboard
        )
        XCTAssertEqual(
            rawCopied,
            sample,
            "MarkdownFormat mode copy must preserve exact raw Markdown syntax"
        )
        XCTAssertEqual(pboard.string(forType: .string), sample)
    }

    func testDualModeNSTextViewStylingDirectionAndWriteSelection() throws {
        let textView = DualModeNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        let markdown = "# سلام دنیا\nEnglish **bold** line"
        textView.string = markdown

        let pairing = FontPairing(
            persianFamily: "Vazirmatn",
            latinFamily: "SF Pro Text",
            fontSize: 14.0,
            lineSpacing: 5.0,
            writingDirection: .auto
        )

        // 1. Rendered mode removes `# ` and `**` syntax completely (no 0.1pt hack) and assigns RTL to line 1, LTR to line 2.
        textView.editMode = .rendered
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .rendered,
            pairing: pairing,
            blockOverride: nil,
            effectiveDirection: .rightToLeft
        )

        let storage = try XCTUnwrap(textView.textStorage)
        XCTAssertEqual(storage.string, "سلام دنیا\nEnglish bold line", "Rendered mode must strip raw syntax without hidden phantom chars")
        let titleFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertGreaterThan(titleFont?.pointSize ?? 0, 14.0, "Rendered heading text must use readable title font size")

        let para0 = storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(para0?.baseWritingDirection, .rightToLeft, "Persian heading aligns RTL")

        let secondLineLoc = ("سلام دنیا\n" as NSString).length + 1
        let para1 = storage.attribute(
            .paragraphStyle,
            at: secondLineLoc,
            effectiveRange: nil
        ) as? NSParagraphStyle
        XCTAssertEqual(para1?.baseWritingDirection, .leftToRight, "English paragraph aligns LTR")

        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }

        textView.setSelectedRange(NSRange(location: 0, length: storage.length))
        XCTAssertTrue(textView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(pboard.string(forType: .string), "سلام دنیا\nEnglish bold line")

        // 2. Switching to MarkdownFormat restores `# ` and `**` at readable point size and copies raw Markdown.
        textView.editMode = .markdownFormat
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .markdownFormat,
            pairing: pairing,
            blockOverride: nil,
            effectiveDirection: .rightToLeft
        )
        XCTAssertEqual(storage.string, markdown, "MarkdownFormat must display exact raw Markdown")
        let visibleHashFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertGreaterThan(visibleHashFont?.pointSize ?? 0, 12.0, "`# ` visible in MarkdownFormat")

        textView.setSelectedRange(NSRange(location: 0, length: storage.length))
        XCTAssertTrue(textView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(pboard.string(forType: .string), markdown)
    }

    func testFontCascadeManagerAndHotkeyParser() {
        let families = FontCascadeManager.shared.availableFontFamilies()
        XCTAssertTrue(families.contains("Dastkhat"), "Bundled Dastkhat must be registered")
        XCTAssertTrue(families.contains("Dastkhat Mono"), "Bundled Dastkhat Mono must be registered")
        XCTAssertTrue(families.contains("Vazirmatn"), "Bundled Vazirmatn must remain registered")
        XCTAssertEqual(families.first, "Dastkhat", "Dastkhat must appear first in available font families")
        XCTAssertGreaterThan(families.count, 5, "Local macOS fonts must be discovered")

        let uiFont = FontCascadeManager.shared.interfaceNSFont(size: 15.0, weight: .semibold)
        XCTAssertEqual(uiFont.familyName, "Dastkhat", "Interface font must resolve to bundled Dastkhat")

        let font = FontCascadeManager.shared.cascadedFont(
            pairing: FontPairing(
                persianFamily: "Dastkhat",
                latinFamily: "Dastkhat",
                fontSize: 15.0,
                lineSpacing: 4.0,
                writingDirection: .auto
            )
        )
        XCTAssertEqual(font.pointSize, 15.0, accuracy: 0.1)

        let parsed = GlobalHotkeyRegistrar.parse(spec: "ctrl+opt+cmd+space")
        XCTAssertEqual(parsed.displayLabel, "⌃⌥⌘Space")
    }
}
