import Darwin
import Foundation

struct HistoryRanking {
    private static let ignored: Set<String> = [
        "a", "an", "and", "command", "did", "do", "for", "from", "how", "i", "in", "my", "of", "on", "the",
        "to", "with",
    ]
    private static let topics: [String: Set<String>] = [
        "ffmpeg": [
            "audio", "compress", "convert", "encode", "extract", "movie", "resize", "transcode", "video",
        ],
        "ffprobe": ["audio", "duration", "format", "inspect", "metadata", "video"],
        "sips": ["convert", "image", "photo", "resize"],
        "magick": ["compress", "convert", "image", "photo", "resize"],
        "tar": ["archive", "compress", "extract", "unpack"],
        "zip": ["archive", "compress"],
        "unzip": ["archive", "extract", "unpack"],
        "rg": ["find", "match", "search", "text"],
        "grep": ["find", "match", "search", "text"],
        "find": ["directory", "file", "locate", "search"],
        "curl": ["download", "fetch", "http", "request", "url"],
        "lsof": ["connection", "file", "network", "open", "port", "process"],
        "du": ["disk", "size", "usage"],
        "df": ["disk", "free", "space", "usage"],
    ]

    private let query: String
    private let terms: Set<String>
    private var ranked: [(score: Int, command: String)] = []

    init(query: String) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        terms = Set(Self.words(self.query)).subtracting(Self.ignored)
    }

    var results: [String] { ranked.map(\.command) }

    mutating func consider(_ command: String) {
        guard !query.isEmpty else { return }
        let lowered = command.lowercased()
        let whole = lowered.contains(query)
        let exact = Set(Self.words(lowered)).intersection(terms)
        let program = lowered.split(whereSeparator: \.isWhitespace)
            .first { !["sudo", "env", "command", "time", "noglob"].contains($0) && !$0.contains("=") }
        let executable = program?.split(separator: "/").last.map(String.init) ?? ""
        let semantic = (Self.topics[executable] ?? []).intersection(terms).subtracting(exact)
        let covered = exact.count + semantic.count
        guard whole || covered >= max(1, min(terms.count, 2)) else { return }
        let score = (whole ? 40 : 0) + covered * 5 + exact.count * 3 + (covered == terms.count ? 8 : 0)
        guard ranked.count < 30 || score > ranked[ranked.count - 1].score,
            !ranked.contains(where: { $0.command == command })
        else { return }
        let position = ranked.firstIndex { $0.score < score } ?? ranked.endIndex
        ranked.insert((score, command), at: position)
        if ranked.count > 30 { ranked.removeLast() }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map { word in
            if word == "compression" || word == "compressing" { return "compress" }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
            return String(word)
        }
    }
}

/// The shell writes only to this request's private FIFO. Its contents are
/// consumed incrementally, and only matching commands are kept in memory.
final class HistoryRequest: @unchecked Sendable {
    let id = UUID()
    private let url: URL
    private let fd: Int32
    private let lock = NSLock()
    private var cancelled = false

    init?(folder: URL) {
        url = folder.appendingPathComponent("history-\(id.uuidString)")
        guard mkfifo(url.path, 0o600) == 0 else { return nil }
        fd = open(url.path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0 {
            unlink(url.path)
            return nil
        }
    }

    deinit {
        close(fd)
        unlink(url.path)
    }

    func matches(_ query: String) async -> [String] {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: self.readMatches(query))
                }
            }
        } onCancel: {
            self.lock.withLock { self.cancelled = true }
        }
    }

    private func readMatches(_ query: String) -> [String] {
        var ranking = HistoryRanking(query: query)
        var entry = Data()
        var bytes = [UInt8](repeating: 0, count: 16384)
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        var lastData = ProcessInfo.processInfo.systemUptime
        while !lock.withLock({ cancelled }) && ProcessInfo.processInfo.systemUptime - lastData < 4 {
            let available = poll(&descriptor, 1, 100)
            if available < 0 && errno != EINTR { break }
            guard available > 0 else { continue }
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && errno != EAGAIN && errno != EINTR { break }
            guard count > 0 else { continue }
            lastData = ProcessInfo.processInfo.systemUptime
            var start = 0
            for end in 0..<count where bytes[end] == 0 {
                entry.append(contentsOf: bytes[start..<end])
                if entry.isEmpty { return ranking.results }
                ranking.consider(String(decoding: entry, as: UTF8.self))
                entry.removeAll(keepingCapacity: true)
                start = end + 1
            }
            entry.append(contentsOf: bytes[start..<count])
        }
        return lock.withLock { cancelled } ? [] : ranking.results
    }
}
