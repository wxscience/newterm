import Foundation

enum PreviewKind: String, CaseIterable {
    case markdown, source, json, csv, image, pdf

    var extensions: [String] {
        switch self {
        case .markdown: ["md", "markdown"]
        case .source:
            [
                "txt", "log", "swift", "c", "h", "cc", "cpp", "cxx", "hpp", "m", "mm", "cs", "go", "rs",
                "js", "jsx", "mjs", "cjs", "ts", "tsx", "py", "rb", "php", "java", "kt", "kts", "sh", "bash",
                "zsh", "fish", "lua", "pl", "r", "sql", "html", "htm", "css", "scss", "xml", "yaml", "yml",
                "toml", "ini", "conf", "cfg", "diff", "patch",
            ]
        case .json: ["json"]
        case .csv: ["csv"]
        case .image: ["png", "jpg", "jpeg", "gif", "webp", "tiff", "tif", "heic", "heif", "bmp", "ico"]
        case .pdf: ["pdf"]
        }
    }

    private static let byExtension = Dictionary(
        uniqueKeysWithValues: allCases.flatMap { kind in kind.extensions.map { ($0, kind) } })
    static let acceptedExtensions = Set(byExtension.keys)

    init?(url: URL) {
        guard url.isFileURL, let kind = Self.byExtension[url.pathExtension.lowercased()] else { return nil }
        self = kind
    }

    static func accepts(_ url: URL) -> Bool { Self(url: url) != nil }
}
