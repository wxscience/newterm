import Foundation
import XCTest

@testable import NewTerm

final class RepositoryTests: XCTestCase {
    func testStagedUnstagedAndUntrackedDiffs() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sub = folder.appendingPathComponent("Sub", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        func git(_ arguments: String...) throws {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            task.currentDirectoryURL = folder
            task.arguments = Array(arguments)
            task.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin", "LC_ALL": "C"]
            try task.run()
            task.waitUntilExit()
            XCTAssertEqual(task.terminationStatus, 0)
        }

        do {
            _ = try await Repository.load(sub)
            XCTFail("Expected a non-repository")
        } catch Repository.Issue.noRepository {}

        try git("init", "-q", "-b", "main")
        let file = folder.appendingPathComponent("Doc ' A.md")
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        try git("add", "--", file.lastPathComponent)
        try "two\n".write(to: file, atomically: true, encoding: .utf8)
        try "new\n".write(to: sub.appendingPathComponent("-other [1].md"), atomically: true, encoding: .utf8)

        let repo = try await Repository.load(sub)
        XCTAssertEqual(repo.branch, "main")
        XCTAssertEqual(repo.changes.count, 3)
        let staged = try await repo.diff(for: XCTUnwrap(repo.changes.first { $0.staged }))
        let modified = try await repo.diff(for: XCTUnwrap(repo.changes.first { $0.code == "M" }))
        let new = try await repo.diff(for: XCTUnwrap(repo.changes.first { $0.code == "?" }))
        XCTAssertTrue(staged.contains("+one"))
        XCTAssertFalse(staged.contains("+two"))
        XCTAssertTrue(modified.contains("-one\n+two"))
        XCTAssertTrue(new.contains("+new"))
        let after = try await Repository.load(folder)
        XCTAssertEqual(repo.changes, after.changes)
    }

    func testPorcelainRenamesAreNulDelimited() throws {
        let data = Data("## main\0R  beta\nfile.md\0old name.md\0 M -leading.md\0".utf8)
        let repo = try Repository.parse(data, root: URL(fileURLWithPath: "/"))
        XCTAssertEqual(repo.changes.map(\.path), ["beta\nfile.md", "-leading.md"])
        XCTAssertEqual(repo.changes.first?.previous, "old name.md")
    }
}
