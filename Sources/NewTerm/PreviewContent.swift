import CoreFoundation
import Foundation
import ImageIO

enum PreviewReadError: LocalizedError {
    case unsupported
    case tooLarge(Int)
    case invalidImage, invalidPDF
    case csv(Int)

    var errorDescription: String? {
        switch self {
        case .unsupported: "This file type can’t be previewed."
        case .tooLarge(let megabytes): "The file exceeds the \(megabytes) MB preview limit."
        case .invalidImage: "The image could not be decoded."
        case .invalidPDF: "The PDF could not be opened."
        case .csv(let row): "Invalid CSV near row \(row)."
        }
    }
}

enum PreviewBytes {
    static func read(_ url: URL, limitMB: Int? = nil) throws -> Data {
        guard url.isFileURL else { throw PreviewReadError.unsupported }
        // Check the opened descriptor so a pipe or device cannot block the preview.
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw PreviewReadError.unsupported
        }
        guard let limitMB else { return try handle.readToEnd() ?? Data() }
        let limit = limitMB * 1_048_576
        guard info.st_size <= limit else { throw PreviewReadError.tooLarge(limitMB) }
        var bytes = Data()
        while let chunk = try handle.read(upToCount: min(64 * 1024, limit - bytes.count + 1)), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes.append(chunk)
            guard bytes.count <= limit else { throw PreviewReadError.tooLarge(limitMB) }
        }
        return bytes
    }

    static func text(_ data: Data) throws -> String {
        guard let value = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return value.hasPrefix("\u{feff}") ? String(value.dropFirst()) : value
    }
}

struct PreviewAsset {
    enum Contents {
        case source([String])
        case json(JSONValue)
        case csv(CSVSheet)
        case image(CGImage)
        case pdf(Data)
    }

    let id = UUID()
    let contents: Contents
    let bytes: Data

    static func read(_ url: URL, kind: PreviewKind, previous: Data?) async throws -> Self? {
        let limit: Int
        switch kind {
        case .image: limit = 32
        case .pdf: limit = 64
        default: limit = 4
        }
        let data = try PreviewBytes.read(url, limitMB: limit)
        guard data != previous else { return nil }
        try Task.checkCancellation()
        let content: Contents
        switch kind {
        case .source:
            let text = try PreviewBytes.text(data)
            content = .source(
                text.isEmpty
                    ? []
                    : text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).map(
                        String.init))
        case .json:
            content = .json(try JSONValue.parse(data))
        case .csv:
            content = .csv(try CSVSheet.parse(PreviewBytes.text(data)))
        case .image:
            let options =
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096,
                ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            else { throw PreviewReadError.invalidImage }
            content = .image(image)
        case .pdf:
            guard let provider = CGDataProvider(data: data as CFData),
                let pdf = CGPDFDocument(provider), !pdf.isEncrypted || pdf.isUnlocked,
                pdf.numberOfPages > 0
            else { throw PreviewReadError.invalidPDF }
            content = .pdf(data)
        case .markdown:
            throw PreviewReadError.unsupported
        }
        return Self(contents: content, bytes: data)
    }
}

struct JSONValue {
    let display: String
    let kind: Kind
    let children: [Child]

    enum Kind { case string, literal, object, array }
    struct Child {
        let key: String
        let value: JSONValue
    }

    static func parse(_ data: Data) throws -> Self {
        let value = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return build(value)
    }

    private static func build(_ value: Any) -> Self {
        switch value {
        case let dictionary as [String: Any]:
            return Self(
                display: "{\(dictionary.count)}", kind: .object,
                children: dictionary.keys.sorted().compactMap { key in
                    dictionary[key].map { Child(key: key, value: build($0)) }
                })
        case let array as [Any]:
            return Self(
                display: "[\(array.count)]", kind: .array,
                children: array.enumerated().map { index, value in
                    Child(key: String(index), value: build(value))
                })
        case let string as String:
            return Self(display: String(reflecting: string), kind: .string, children: [])
        case let number as NSNumber:
            let text =
                CFGetTypeID(number) == CFBooleanGetTypeID()
                ? String(number.boolValue) : number.stringValue
            return Self(display: text, kind: .literal, children: [])
        default:
            return Self(display: "null", kind: .literal, children: [])
        }
    }
}

struct CSVSheet {
    let rows: [[String]]
    let columns: Int
    let truncated: Bool

    private enum State { case start, value, quoted, afterQuote }

    static func parse(_ text: String) throws -> Self {
        let rowLimit = 5_000
        let columnLimit = 100
        var rows: [[String]] = []
        var row: [String] = []
        var columns = 0
        var fieldCount = 0
        var field = ""
        var state = State.start
        var truncated = false

        func finishField() {
            fieldCount += 1
            if row.count < columnLimit { row.append(field) }
            field = ""
            state = .start
        }

        func finishRow() {
            finishField()
            columns = max(columns, row.count)
            truncated = truncated || fieldCount > columnLimit
            rows.append(row)
            row = []
            fieldCount = 0
        }

        for character in text {
            if rows.count == rowLimit {
                truncated = true
                break
            }
            switch (state, character) {
            case (.start, "\""): state = .quoted
            case (.quoted, "\""): state = .afterQuote
            case (.afterQuote, "\""):
                field.append(character)
                state = .quoted
            case (.quoted, _): field.append(character)
            case (_, ","): finishField()
            case (_, "\n"), (_, "\r"), (_, "\r\n"): finishRow()
            case (.afterQuote, _), (.value, "\""):
                throw PreviewReadError.csv(rows.count + 1)
            default:
                field.append(character)
                state = .value
            }
        }
        guard state != .quoted else { throw PreviewReadError.csv(rows.count + 1) }
        if state != .start || fieldCount > 0 { finishRow() }
        return Self(rows: rows, columns: columns, truncated: truncated)
    }
}
