import Foundation

struct GitChange: Identifiable, Equatable {
    let path: String
    let previous: String?
    let code: String
    let staged: Bool
    var id: String { (staged ? "+" : "-") + path }
    var label: String {
        switch code {
        case "?": "Untracked"
        case "M": "Modified"
        case "A": "Added"
        case "D": "Deleted"
        case "R": "Renamed"
        case "T": "Type changed"
        case "C": "Copied"
        case "U": "Conflict"
        default: code
        }
    }
}

struct Repository {
    let root: URL
    let branch: String
    let changes: [GitChange]

    enum Issue: LocalizedError {
        case noRepository, tooLarge
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .noRepository:
                "This terminal is outside a Git repository. Change to a project folder to inspect its changes."
            case .tooLarge: "Too much Git output to display. Try narrowing the changes in your working tree."
            case .failed(let message): message
            }
        }
    }

    /// Use literal path arguments and keep output out of both shell history and
    /// the transcript. Never invoke a pager, a text converter or an external diff.
    private static func git(in folder: URL, _ args: [String], allowDifferences: Bool = false) throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments =
            [
                "--no-pager", "--no-optional-locks", "--literal-pathspecs",
                "-c", "core.fsmonitor=false", "-c", "color.ui=false",
            ] + args
        process.currentDirectoryURL = folder
        process.environment = [
            "PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0",
            "GIT_ALLOW_PROTOCOL": "", "GIT_NO_LAZY_FETCH": "1",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
        ]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: timeout)
        defer {
            timeout.cancel()
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        var output = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            try Task.checkCancellation()
            guard output.count + chunk.count <= 2_097_152 else { throw Issue.tooLarge }
            output.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 || (allowDifferences && process.terminationStatus == 1) else {
            if args.first == "rev-parse" { throw Issue.noRepository }
            throw Issue.failed("Git couldn’t read the current changes. Refresh to try again.")
        }
        return output
    }

    static func load(_ folder: URL) async throws -> Self {
        let raw = try git(in: folder, ["rev-parse", "--show-toplevel"])
        var path = String(decoding: raw, as: UTF8.self)
        if path.last == "\n" { path.removeLast() }
        guard path.hasPrefix("/") else { throw Issue.noRepository }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let data = try git(in: root, ["status", "--porcelain=v1", "-z", "--branch", "--untracked-files=all"])
        return try parse(data, root: root)
    }

    static func parse(_ data: Data, root: URL) throws -> Self {
        // -z preserves spaces, leading dashes and newlines in filenames. Rename
        // records give the destination first, followed by the old name.
        var records = data.split(separator: 0).makeIterator()
        guard let header = records.next(), header.starts(with: [35, 35, 32]) else { throw Issue.noRepository }
        let branch = String(decoding: header.dropFirst(3), as: UTF8.self)
            .replacingOccurrences(of: "No commits yet on ", with: "")
        var changes = [GitChange]()
        while let record = records.next() {
            guard record.count > 3 else { continue }
            let code = Array(record.prefix(2))
            let renamed = code.contains(82) || code.contains(67)
            let previous = renamed ? records.next().flatMap { String(data: $0, encoding: .utf8) } : nil
            guard let path = String(data: record.dropFirst(3), encoding: .utf8) else {
                throw Issue.failed("A changed filename isn’t valid UTF-8.")
            }
            for i in 0...1 where code[i] != 32 && !(i == 0 && code[0] == 63) {
                changes.append(
                    GitChange(
                        path: path, previous: previous,
                        code: String(UnicodeScalar(code[i])), staged: i == 0))
            }
        }
        return Self(root: root, branch: branch, changes: changes)
    }

    func diff(for change: GitChange) async throws -> String {
        var args = ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-relative"]
        if change.staged { args.append("--cached") }
        if change.code == "?" {
            let url = root.appendingPathComponent(change.path)
            let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else {
                return "This entry is not a regular file."
            }
            args += ["--no-index", "--", "/dev/null", change.path]
        } else {
            args += ["--", change.path]
            if let old = change.previous { args.append(old) }
        }
        let bytes = try Self.git(in: root, args, allowDifferences: change.code == "?")
        return bytes.isEmpty ? "No text changes to show." : String(decoding: bytes, as: UTF8.self)
    }
}
