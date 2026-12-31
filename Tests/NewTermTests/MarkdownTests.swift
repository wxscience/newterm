import AppKit
import SwiftTerm
import XCTest

@testable import NewTerm

final class MarkdownTests: XCTestCase {
    private func link(
        _ text: String, at column: Int = 0, row: Int = 0, alt: Bool = false,
        mode: Terminal.MouseMode = .off
    ) -> MarkdownLink? {
        let rows = text.components(separatedBy: "\n").enumerated().map { i, line in
            var cells = [TerminalCellSnapshot]()
            for char in line {
                let wide = char == "猫"
                cells.append(.init(text: String(char), width: wide ? 2 : 1, attribute: .empty))
                if wide { cells.append(.init(text: "", width: 0, attribute: .empty)) }
            }
            return TerminalContentRowSnapshot(absoluteRow: 17 + i, cells: cells, isWrapped: i > 0)
        }
        let state = TerminalInputStateSnapshot(
            dimensions: .init(cols: rows[0].cells.count, rows: rows.count),
            isAlternateBuffer: alt, applicationCursor: false, applicationKeypad: false,
            bracketedPasteMode: false,
            mouseMode: mode, keyboardEnhancementFlags: [], focusReportingEnabled: false)
        let shot = TerminalContentSnapshot(
            inputState: state, capturedRange: 17..<(17 + rows.count),
            liveTopRow: 17, rows: rows)
        return MarkdownLink.find(in: shot, row: row, column: column)
    }

    func testNamesAndCellRanges() {
        XCTAssertEqual(link("README.md  src/  2.md", at: 8)?.paths, ["README.md"])
        XCTAssertNil(link("README.md  src/  2.md", at: 11))
        XCTAssertEqual(link("README.md  src/  2.md", at: 18)?.paths, ["2.md"])
        XCTAssertEqual(link("cat docs/setup.MD:18", at: 9)?.paths.first, "docs/setup.MD")
        XCTAssertEqual(link("open 'my notes.md'", at: 7)?.paths, ["my notes.md"])
        XCTAssertEqual(link(#"ls my\ notes.md"#, at: 5)?.paths.first, "my notes.md")
        XCTAssertEqual(link("猫.md  猫.md", at: 8)?.columns, 7..<12)
        XCTAssertEqual(link("docs/inst\nall.md", at: 2, row: 1)?.paths.first, "docs/install.md")
        XCTAssertEqual(link("docs/inst\nall.md", at: 2, row: 1)?.columns, 0..<6)
        XCTAssertEqual(link("docs/inst\nall.md", at: 2)?.columns, 0..<9)
        XCTAssertEqual(link("docs/inst\nall.md", at: 2, row: 1)?.row, 17)
    }

    func testIgnoreNonlocalTokensAndProgramMouseInput() {
        for text in ["README.md.bak", "https://host/test.md", "file:///foo.md", "example.md/", "a.md?x=1"] {
            for index in text.indices {
                XCTAssertNil(link(text, at: text.distance(from: text.startIndex, to: index)))
            }
        }
        XCTAssertNil(link("README.md", alt: true))
        XCTAssertNil(link("README.md", mode: .anyEvent))
        XCTAssertNil(link("README.md")?.resolved())
        XCTAssertEqual(link("/tmp/a.md")?.resolved()?.path, "/tmp/a.md")
    }

    func testNamesContainingSpacesAndAmbiguity() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let first = folder.appendingPathComponent("my notes.md")
        try Data().write(to: first)
        var target = try XCTUnwrap(link("my notes.md", at: 5))
        target.folder = folder
        XCTAssertEqual(target.resolved(), first)
        try Data().write(to: folder.appendingPathComponent("notes.md"))
        XCTAssertNil(target.resolved())
    }

    func testPromptDirectoryHistoryAndUnknownRows() {
        let a = URL(fileURLWithPath: "/tmp/a", isDirectory: true)
        let b = URL(fileURLWithPath: "/tmp/b", isDirectory: true)
        var history = PromptFolders()
        history.note(a, row: 2, columns: 80)
        history.note(a, row: 6, columns: 80)
        history.note(b, row: 10, columns: 80)
        XCTAssertNil(history.folder(at: 0, columns: 80))
        XCTAssertEqual(history.folder(at: 4, columns: 80), a)
        XCTAssertNil(history.folder(at: 8, columns: 80))
        XCTAssertEqual(history.folder(at: 10, columns: 80), b)
        history.resize(row: 12, columns: 65)
        XCTAssertNil(history.folder(at: 4, columns: 65))
        XCTAssertEqual(history.folder(at: 13, columns: 65), b)
    }

    func testNearestPassageAfterDeletion() {
        let old = ["Title", "A", "B", "C"].map { Passage(start: 0, text: $0) }
        let new = ["Intro", "Title", "A", "C"].map { Passage(start: 0, text: $0) }
        XCTAssertEqual(Passage.restore(1, from: old, in: new), 2)
        XCTAssertEqual(Passage.restore(2, from: old, in: new), 3)
        XCTAssertNil(Passage.restore(0, from: old, in: []))
    }

    @MainActor
    func testRenderingAndLinkPolicy() throws {
        let source = """
            # Heading
            **Bold** and *emphasis* with \u{60}code\u{60}.
            [Normal](https://example.com) [Unsafe](javascript:alert) ![alt](https://example.com/image)
            """
        let renderer = MarkdownRenderer(p: .all[0], family: "Menlo", size: 15)
        let (result, _) = renderer.render(try AttributedString(markdown: source))
        XCTAssertTrue(result.string.contains("Heading\nBold and emphasis with code."))
        let text = result.string as NSString
        let normal = text.range(of: "Normal").location
        let unsafe = text.range(of: "Unsafe").location
        XCTAssertNotNil(result.attribute(.link, at: normal, effectiveRange: nil))
        XCTAssertNil(result.attribute(.link, at: unsafe, effectiveRange: nil))
        XCTAssertNil(result.attribute(.attachment, at: text.range(of: "alt").location, effectiveRange: nil))
    }
}
