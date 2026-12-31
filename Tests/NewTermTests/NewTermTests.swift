import XCTest

@testable import NewTerm

final class NewTermTests: XCTestCase {
    func testCommandLimits() {
        XCTAssertTrue(Suggestion.valid("ls -l './build.sh'"))
        XCTAssertTrue(Suggestion.valid("printf 'Hello, 世界'"))
        for text in [
            "", "  ", "a\nb", "a\rb", "a\u{1b}[H", "a\u{202e}b", "a\u{200B}b",
            "a\u{0000}b", "a\tb", String(repeating: "x", count: 461),
        ] {
            XCTAssertFalse(Suggestion.valid(text))
        }
    }
    func testUnstructuredAndMultilineRepliesAreNeverActions() throws {
        for raw in ["run: echo hello", "$ ls", "A suggestion\n~~~\nls\n~~~", "{}"] {
            XCTAssertEqual(Suggestion.parse(raw).command, "")
        }
        let raw = try JSONEncoder().encode(Suggestion(answer: "Help", command: "echo 1\necho 2"))
        XCTAssertEqual(Suggestion.parse(String(decoding: raw, as: UTF8.self)).command, "")
    }
    func testValidActionPreserved() throws {
        let proposal = Suggestion(answer: "Inspect permissions.", command: "ls -l ./build.sh")
        let data = try JSONEncoder().encode(proposal)
        XCTAssertEqual(Suggestion.parse(String(decoding: data, as: UTF8.self)), proposal)
    }
    func testSixPresets() {
        XCTAssertEqual(Set(Palette.all.map(\.id)).count, 6)
        XCTAssertEqual(Palette.named("unknown").id, "Overdrive")
        XCTAssertEqual(Palette.named("Blackout").base, 0)
        XCTAssertTrue(Palette.all.allSatisfy { Fonts.families.contains($0.family) })
    }
    func testBridgeIsPrivateAndFailsClosed() throws {
        var bridge: ShellBridge? = try ShellBridge()
        let dir = try XCTUnwrap(bridge?.folder)
        let perms = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o700)
        XCTAssertFalse(bridge!.queue("echo hello", epoch: 1, run: true))
        bridge = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}
