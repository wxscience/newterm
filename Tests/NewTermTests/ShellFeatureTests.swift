import Foundation
import SwiftTerm
import XCTest

@testable import NewTerm

final class ShellFeatureTests: XCTestCase {
    func testLinksForPreviewFormats() {
        for (text, path) in [
            ("Sources/App.swift:42", "Sources/App.swift"), ("example.JSON", "example.JSON"),
            ("tables/data.csv", "tables/data.csv"), (#"'images/two words.webp'"#, "images/two words.webp"),
            (#"reports/first\ draft.pdf"#, "reports/first draft.pdf"),
        ] {
            XCTAssertEqual(link(text)?.paths.first, path)
        }
        for text in ["https://example.com/file.json", "'file:///tmp/doc.pdf'", "data.csv.bak", "script.swift/"]
        {
            XCTAssertNil(link(text), text)
        }
    }

    @MainActor
    func testPromptPathPreservesRawFileName() {
        let path = "/tmp/quotes:'猫\n\u{1b}"
        let hex = path.utf8.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(Shell.promptPath(hex[...]), path)
        XCTAssertNil(Shell.promptPath("2f00"))
        XCTAssertNil(Shell.promptPath("2fgg"))
        XCTAssertNil(Shell.promptPath("2f5"))
        XCTAssertNil(Shell.promptPath("666f6f"))
    }

    func testDirectoryCommandQuotesShellSyntax() {
        let url = URL(fileURLWithPath: "/tmp/quo'te $() \\\n", isDirectory: true)
        let command = ShellBridge.directoryCommand(for: url)
        XCTAssertEqual(command, #"builtin cd -- $'/tmp/quo\'te $() \\\012'"#)
        XCTAssertEqual(command.map(Suggestion.valid), true)
        XCTAssertNil(ShellBridge.directoryCommand(for: URL(string: "https://example.com")!))
        XCTAssertNil(ShellBridge.directoryCommand(for: URL(string: "file://example.com/folder")!))
    }

    func testCommandEventsRequirePairedIdentifiersAndValidMetadata() {
        XCTAssertEqual(CommandEvent("token:7:start", token: "token"), .start(sequence: 7))
        XCTAssertEqual(
            CommandEvent("token:7:finish:0.2:130:1", token: "token"),
            .finish(sequence: 7, duration: 0.2, status: 130, interrupted: true))
        for value in [
            "wrong:7:start", "token:0:start", "token:7:start:command text", "token:7:finish:NaN:0:0",
            "token:7:finish:-1:0:0", "token:7:finish:0.2:256:0", "token:7:finish:0.2:130:yes",
        ] {
            XCTAssertNil(CommandEvent(value, token: "token"), value)
        }
    }

    func testHistoryRankingMatchesIntentAndDeduplicates() {
        var ranking = HistoryRanking(query: "How did I compress a video?")
        ranking.consider("tar -czf archive.tar.gz clips")
        ranking.consider("ffprobe -i clip.mp4")
        ranking.consider("ffmpeg -i clip.mov -crf 23 clip.mp4")
        ranking.consider("ffmpeg -i clip.mov -crf 23 clip.mp4")
        ranking.consider("ffmpeg -i video.mov -crf 20 video.mp4")
        XCTAssertEqual(
            ranking.results,
            [
                "ffmpeg -i video.mov -crf 20 video.mp4", "ffmpeg -i clip.mov -crf 23 clip.mp4",
            ])
    }

    private func link(_ text: String) -> MarkdownLink? {
        let cells = text.map { TerminalCellSnapshot(text: String($0), width: 1, attribute: .empty) }
        let state = TerminalInputStateSnapshot(
            dimensions: .init(cols: cells.count, rows: 1), isAlternateBuffer: false,
            applicationCursor: false, applicationKeypad: false, bracketedPasteMode: false,
            mouseMode: .off, keyboardEnhancementFlags: [], focusReportingEnabled: false)
        let shot = TerminalContentSnapshot(
            inputState: state, capturedRange: 0..<1, liveTopRow: 0,
            rows: [.init(absoluteRow: 0, cells: cells, isWrapped: false)])
        return MarkdownLink.find(in: shot, row: 0, column: cells.count / 2)
    }
}
