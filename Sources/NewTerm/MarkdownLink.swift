import Foundation
import SwiftTerm

/// A range in the terminal grid, independent of UTF-8 byte or character counts.
struct MarkdownLink: Equatable {
    let paths: [String]
    var folder: URL?
    let row: Int
    let columns: Range<Int>

    // Match the whole token so the tail of a URL isn't treated as a local path.
    private static let names: NSRegularExpression = {
        let suffixes = PreviewKind.acceptedExtensions.sorted()
            .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let suffix = #"\.(?:\#(suffixes))"#
        return try! NSRegularExpression(
            pattern:
                #"(?i)(?:^|[\s(\[<\x60])("[^"\r\n]+\#(suffix)"|'[^'\r\n]+\#(suffix)'|(?:\\ |[^\s\\:"'\x60<>|?*()\[\]])+\#(suffix))(?=$|[\s)\]>,"\x60;:!@*]|\.(?:\s|$))"#
        )
    }()

    static func find(in shot: TerminalContentSnapshot, row: Int, column: Int) -> Self? {
        guard !shot.inputState.isAlternateBuffer, shot.inputState.mouseMode == .off,
            shot.rows.indices.contains(row), shot.rows[row].cells.indices.contains(column)
        else { return nil }
        var first = row
        var last = row
        while first > 0 && shot.rows[first].isWrapped { first -= 1 }
        guard !shot.rows[first].isWrapped else { return nil }
        while last + 1 < shot.rows.count && shot.rows[last + 1].isWrapped { last += 1 }

        var line = ""
        var offsets: [Int] = []
        var clicked: Int?
        for index in first...last {
            let cells = shot.rows[index].cells
            var col = 0
            while col < cells.count {
                let cell = cells[col]
                let width = max(1, cell.width)
                let text = cell.isBlank ? " " : cell.text
                if index == row && (col..<(col + width)).contains(column) { clicked = offsets.count }
                line += text
                offsets.append(
                    contentsOf: repeatElement(
                        (index - row) * shot.dimensions.cols + col,
                        count: text.utf16.count))
                col += width
            }
        }
        guard let clicked, line.contains(".") else { return nil }
        let source = line as NSString
        for match in names.matches(in: line, range: NSRange(location: 0, length: source.length)) {
            let range = match.range(at: 1)
            guard NSLocationInRange(clicked, range) else { continue }
            let raw = source.substring(with: range)
            let quoted = raw.first == "'" || raw.first == "\""
            let path =
                quoted ? String(raw.dropFirst().dropLast()) : raw.replacingOccurrences(of: "\\ ", with: " ")
            guard !path.hasPrefix("//"), !path.contains("://"), !path.contains("\0") else { return nil }
            var choices = [path]
            // Plain ls may print unquoted names containing spaces. Try
            // longer suffixes in this field, checking existence only on click.
            var start = range.location
            if !quoted && !path.hasPrefix("/") && !path.hasPrefix("~/") {
                while start > 1 && source.character(at: start - 1) == 32 && choices.count < 12 {
                    let end = start - 1
                    var word = end
                    while word > 0 && source.character(at: word - 1) != 32 { word -= 1 }
                    let prefix = source.substring(with: NSRange(location: word, length: end - word))
                    guard !prefix.isEmpty,
                        !PreviewKind.acceptedExtensions.contains(
                            (prefix as NSString).pathExtension.lowercased()),
                        prefix.rangeOfCharacter(from: CharacterSet(charactersIn: "'\"|:<>")) == nil
                    else { break }
                    start = word
                    choices.append(prefix + " " + choices.last!)
                }
            }
            let low = max(0, offsets[range.location])
            let high = min(shot.dimensions.cols, offsets[NSMaxRange(range) - 1] + 1)
            return Self(paths: choices, row: shot.rows[first].absoluteRow, columns: low..<high)
        }
        return nil
    }

    func resolved() -> URL? {
        let candidates = paths.compactMap { path -> URL? in
            guard !path.hasPrefix("//"), !path.contains("://"), !path.contains("\0") else { return nil }
            if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
            if path.hasPrefix("~/") {
                return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                    String(path.dropFirst(2)))
            }
            guard let folder else { return nil }
            return folder.appendingPathComponent(path)
        }
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.count > 1 { return nil }
        return existing.first ?? candidates.first
    }
}

/// zsh reports a trusted PWD at the prompt. A directory change within a
/// command makes intervening rows ambiguous. Avoid guessing after reflow.
struct PromptFolders {
    private var ranges: [(start: Int, folder: URL?)] = []
    private var prompt = 0
    private var columns = 0
    var current: URL? { ranges.last?.folder }

    mutating func note(_ folder: URL, row: Int, columns: Int) {
        if row < prompt || self.columns != columns { reflow(row: row, columns: columns) }
        if current != folder {
            if !ranges.isEmpty && row > prompt + 1 {
                ranges.append((prompt + 1, nil))
            }
            ranges.append((row, folder))
        }
        prompt = row
        self.columns = columns
        while ranges.count > 1 && ranges[1].start < row - 5000 { ranges.removeFirst() }
    }

    mutating func resize(row: Int, columns: Int) {
        if self.columns != columns { reflow(row: row, columns: columns) }
    }

    private mutating func reflow(row: Int, columns: Int) {
        if let current {
            ranges = [(ranges.count == 1 && ranges[0].start == 0 ? 0 : row, current)]
        }
        prompt = row
        self.columns = columns
    }

    func folder(at row: Int, columns: Int) -> URL? {
        guard self.columns == columns else { return nil }
        return ranges.last { $0.start <= row }?.folder
    }
}
