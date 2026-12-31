import AppKit
import XCTest

@testable import NewTerm

final class WorkspaceFeatureTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    func testSkylinePausesWhenIdleOrMotionIsReduced() {
        XCTAssertTrue(Skyline.animates(running: true, reduceMotion: false))
        XCTAssertFalse(Skyline.animates(running: true, reduceMotion: true))
        XCTAssertFalse(Skyline.animates(running: false, reduceMotion: false))
    }

    func testPaletteFindsLocalPreviewsAndSkipsPrivateFilesAndSymlinks() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let visible = folder.appendingPathComponent("Example project.swift")
        try Data().write(to: visible)
        try Data().write(to: folder.appendingPathComponent(".Example.md"))
        try Data().write(to: folder.appendingPathComponent("Example.key"))
        try fm.createSymbolicLink(
            at: folder.appendingPathComponent("Example link.swift"), withDestinationURL: visible)
        let files = PaletteFiles.search("example", in: folder)
        XCTAssertEqual(files.map { PaletteFiles.relativePath($0, in: folder) }, ["Example project.swift"])
        XCTAssertTrue(PaletteFiles.search("", in: folder).isEmpty)
    }

    func testPreviewKindsUseLocalCaseInsensitiveExtensions() {
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/README.MARKDOWN")), .markdown)
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/code.TSX")), .source)
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/data.json")), .json)
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/format.csv")), .csv)
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/graphic.webp")), .image)
        XCTAssertEqual(PreviewKind(url: URL(fileURLWithPath: "/tmp/pages.pdf")), .pdf)
        XCTAssertNil(PreviewKind(url: URL(fileURLWithPath: "/tmp/code.swift.bak")))
        XCTAssertNil(URL(string: "https://example.invalid/a.md").flatMap(PreviewKind.init(url:)))
    }

    func testCSVQuotedFieldsMultilineRecordsAndTrailingEmptyCells() throws {
        let fixture = "name,note,empty\r\n\"Miles, Jr.\",\"line 1\nline \"\"2\"\"\",\r\nother,value,\r\n"
        let sheet = try CSVSheet.parse(fixture)
        XCTAssertEqual(
            sheet.rows,
            [["name", "note", "empty"], ["Miles, Jr.", "line 1\nline \"2\"", ""], ["other", "value", ""]])
        XCTAssertEqual(sheet.columns, 3)
        XCTAssertFalse(sheet.truncated)
        XCTAssertThrowsError(try CSVSheet.parse("\"unclosed"))
    }

    func testJSONPreservesTypesAndNestedValues() throws {
        let root = try JSONValue.parse(Data(#"{"z":null,"a":[1,true,"2"]}"#.utf8))
        XCTAssertEqual(root.children.map(\.key), ["a", "z"])
        let array = try XCTUnwrap(root.children.first?.value)
        XCTAssertEqual(array.children.map(\.value.display), ["1", "true", "\"2\""])
        XCTAssertEqual(root.children.last?.value.display, "null")
    }

    @MainActor
    func testFilesFollowChangesAndExposeExplicitBrowsing() async throws {
        let fm = FileManager.default
        let folder = try temporaryFolder()
        defer { try? fm.removeItem(at: folder) }
        let scratch = folder.appendingPathComponent("examples", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent("file2.swift"))
        try Data().write(to: folder.appendingPathComponent("file10.swift"))
        try Data().write(to: folder.appendingPathComponent(".hidden"))

        let browser = FileBrowser()
        browser.follow(folder)
        try await wait { !browser.loading }
        XCTAssertEqual(browser.entries.map(\.name), ["examples", "file2.swift", "file10.swift"])
        browser.toggleHidden()
        try await wait { !browser.loading }
        XCTAssertTrue(browser.entries.contains { $0.name == ".hidden" })

        browser.browse(scratch)
        browser.follow(folder)
        XCTAssertEqual(browser.folder, scratch.standardizedFileURL)
        XCTAssertFalse(browser.followsTerminal)
        browser.follow(scratch)
        XCTAssertTrue(browser.followsTerminal)
        browser.follow(folder)
        try await wait { !browser.loading }
        XCTAssertEqual(browser.folder, folder.standardizedFileURL)
    }

    @MainActor
    func testLocalPreviewUpdatesAfterAtomicSave() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("example.json")
        try Data("[1]".utf8).write(to: target)
        let preview = MarkdownPreview()
        defer { preview.stop() }
        preview.show(target)
        try await wait { preview.asset != nil }
        let before = try XCTUnwrap(preview.asset)
        try Data("[1,2]".utf8).write(to: target, options: .atomic)
        try await wait { preview.asset?.id != before.id }
        guard case .json(let root) = preview.asset?.contents else {
            return XCTFail("Expected an updated JSON preview")
        }
        XCTAssertEqual(root.children.map(\.value.display), ["1", "2"])
        XCTAssertNil(preview.problem)
    }

    @MainActor
    func testPDFReaderLoadsAndScalesLocalDocument() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        pdf.fill(CGRect(x: 20, y: 20, width: 30, height: 30))
        pdf.endPDFPage()
        pdf.closePDF()

        let reader = PreviewPDFReader()
        reader.frame = NSRect(x: 0, y: 0, width: 280, height: 420)
        reader.show(try Data(contentsOf: url), id: UUID(), p: .all[0])
        XCTAssertEqual(reader.document?.pageCount, 1)
        reader.autoScales = false
        reader.scaleFactor = 1.25
        XCTAssertEqual(reader.scaleFactor, 1.25, accuracy: 0.001)
    }

    @MainActor
    func testAppearancePersistsPerPresetAndResets() throws {
        let suite = "NewTerm.workspace-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)
        let original = Palette.named("Overdrive")
        settings.update(\.base, to: 0x101212, for: original.id)
        settings.update(\.accent, to: 0x4fe6ad, for: original.id)
        settings.update(\.glow, to: 0.45, for: original.id)
        settings.update(\.opacity, to: 0.8, for: original.id)

        let restored = AppearanceSettings(defaults: defaults)
        let custom = Palette.named(original.id, appearance: restored)
        XCTAssertEqual(custom.base, 0x101212)
        XCTAssertEqual(custom.accent, 0x4fe6ad)
        XCTAssertEqual(custom.glow, 0.45)
        XCTAssertEqual(custom.opacity, 0.8)
        XCTAssertEqual(custom.skyline, original.skyline)
        XCTAssertNotEqual(custom.visualID, original.visualID)
        XCTAssertEqual(
            Palette.named("Blackout", appearance: restored).visualID, Palette.named("Blackout").visualID)
        restored.reset(original.id)
        XCTAssertEqual(Palette.named(original.id, appearance: restored).visualID, original.visualID)
    }

    @MainActor
    func testCustomForegroundsContrastAgainstLightAndDarkSurfaces() throws {
        let suite = "NewTerm.workspace-contrast-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)
        settings.update(\.base, to: 0xeaf2ff, for: "Overdrive")
        settings.update(\.panel, to: 0x080607, for: "Overdrive")
        let custom = Palette.named("Overdrive", appearance: settings)
        for background in [custom.base, custom.panel] {
            let display = custom.foregrounds(on: background)
            for text in [display.ink, display.muted, display.key, display.accent] {
                XCTAssertGreaterThanOrEqual(text.contrast(with: background), 4.5)
            }
        }
    }

    @MainActor
    private func wait(for condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while !condition(), clock.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), "Timed out waiting for the workspace to update")
    }
}
