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

    func testWorkspaceStoreBentoPackingAndVaultPersistenceAcrossRestart() throws {
        let dirs = try makeIsolatedDirs()
        defer { try? FileManager.default.removeItem(at: dirs.root) }

        let store = try WorkspaceStore(
            configDir: dirs.config,
            vaultOverride: dirs.vault,
            seedIfEmpty: false
        )
        XCTAssertEqual(store.snapshot.blocks.count, 0)

        let idA = try XCTUnwrap(
            store.createBlock(initialMarkdown: "# یادداشت الف\n- [ ] وظیفه اول", size: .compactSquare)
        )
        let idB = try XCTUnwrap(
            store.createBlock(initialMarkdown: "**Note B**", size: .compactSquare)
        )

        XCTAssertEqual(store.snapshot.blocks.count, 2)
        XCTAssertEqual(store.snapshot.gridRowCount, 1, "two 1x1 blocks share row 0")
        XCTAssertEqual(store.snapshot.blocks[0].slot, GridSlot(row: 0, col: 0, rowSpan: 1, colSpan: 1))
        XCTAssertEqual(store.snapshot.blocks[1].slot, GridSlot(row: 0, col: 1, rowSpan: 1, colSpan: 1))

        // Toggle checklist & pin idA so it floats ahead of idB, then cycle idA to 2x1.
        store.toggleChecklistLine(idA, lineIndex: 1)
        store.toggleBlockPin(idA)
        store.cycleBlockSize(idA)

        XCTAssertEqual(store.snapshot.blocks[0].id, idA)
        XCTAssertEqual(store.snapshot.blocks[0].size, .wideCompact)
        XCTAssertTrue(store.snapshot.blocks[0].markdown.contains("- [x] وظیفه اول"))
        XCTAssertEqual(store.snapshot.blocks[1].id, idB)

        // Reopen WorkspaceStore from same config/vault directories.
        let reopened = try WorkspaceStore(
            configDir: dirs.config,
            vaultOverride: nil,
            seedIfEmpty: false
        )
        XCTAssertEqual(reopened.snapshot.blocks.count, 2)
        XCTAssertEqual(reopened.snapshot.blocks[0].id, idA)
        XCTAssertTrue(reopened.snapshot.blocks[0].pinned)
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

        // 1. Rendered mode hides `# ` syntax and assigns RTL to line 1, LTR to line 2.
        textView.editMode = .rendered
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .rendered,
            pairing: pairing,
            blockOverride: nil,
            effectiveDirection: .rightToLeft
        )

        let storage = try XCTUnwrap(textView.textStorage)
        let hashFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertLessThan(hashFont?.pointSize ?? 99, 1.0, "Heading `# ` hidden in Rendered mode")

        let para0 = storage.attribute(.paragraphStyle, at: 2, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(para0?.baseWritingDirection, .rightToLeft, "Persian heading aligns RTL")

        let secondLineLoc = ("# سلام دنیا\n" as NSString).length + 1
        let para1 = storage.attribute(
            .paragraphStyle,
            at: secondLineLoc,
            effectiveRange: nil
        ) as? NSParagraphStyle
        XCTAssertEqual(para1?.baseWritingDirection, .leftToRight, "English paragraph aligns LTR")

        let pboard = NSPasteboard.withUniqueName()
        defer { pboard.releaseGlobally() }

        textView.setSelectedRange(NSRange(location: 0, length: (markdown as NSString).length))
        XCTAssertTrue(textView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(pboard.string(forType: .string), "سلام دنیا\n\nEnglish bold line")

        // 2. Switching to MarkdownFormat reveals `# ` at readable point size and copies raw Markdown.
        textView.editMode = .markdownFormat
        DualModeMarkdownStyler.applyStyling(
            to: textView,
            mode: .markdownFormat,
            pairing: pairing,
            blockOverride: nil,
            effectiveDirection: .rightToLeft
        )
        let visibleHashFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertGreaterThan(visibleHashFont?.pointSize ?? 0, 12.0, "`# ` visible in MarkdownFormat")

        XCTAssertTrue(textView.writeSelection(to: pboard, types: [.string]))
        XCTAssertEqual(pboard.string(forType: .string), markdown)
    }

    func testFontCascadeManagerAndHotkeyParser() {
        let families = FontCascadeManager.shared.availableFontFamilies()
        XCTAssertTrue(families.contains("Vazirmatn"), "Bundled Vazirmatn must be registered")
        XCTAssertGreaterThan(families.count, 5, "Local macOS fonts must be discovered")

        let font = FontCascadeManager.shared.cascadedFont(
            pairing: FontPairing(
                persianFamily: "Vazirmatn",
                latinFamily: "SF Pro Text",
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
