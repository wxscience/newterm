import AppKit
import Foundation
import UniformTypeIdentifiers

/// The file source sees in-place writes. The directory source also sees an
/// editor's rename-over saves and the return of a temporarily missing file.
private final class FileWatch {
    let source: DispatchSourceFileSystemObject

    init?(_ url: URL, changed: @escaping () -> Void) {
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(descriptor) }
        source.activate()
    }

    deinit { source.cancel() }
}

struct MarkdownDocument {
    let id = UUID()
    let url: URL
    let body: AttributedString
    let source: String

    static func read(_ url: URL, previous: String?) async throws -> Self? {
        let text = try PreviewBytes.text(PreviewBytes.read(url))
        guard text != previous else { return nil }
        try Task.checkCancellation()
        let body = try AttributedString(markdown: text, options: .init(allowsExtendedAttributes: false))
        return Self(url: url, body: body, source: text)
    }
}

@MainActor
private final class PreviewPickerFilter: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return true }
        return PreviewKind.accepts(url)
    }
}

@MainActor
final class MarkdownPreview: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var document: MarkdownDocument?
    @Published private(set) var asset: PreviewAsset?
    @Published private(set) var problem: String?
    @Published var row: Int?
    @Published var jsonPosition: [String]?
    @Published var zoom = 1.0
    @Published var expandedJSON: Set<[String]> = [[]]
    private var file: FileWatch?
    private var parent: FileWatch?
    private var pending: Task<Void, Never>?
    let reader = MarkdownReader()
    lazy var pdfReader = PreviewPDFReader()

    func choose(in window: NSWindow?, folder: URL?, ambiguous: Bool = false) async -> URL? {
        guard let window else { return nil }
        let panel = NSOpenPanel()
        let filter = PreviewPickerFilter()
        panel.delegate = filter
        defer { withExtendedLifetime(filter) { panel.delegate = nil } }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = folder
        panel.prompt = "Preview"
        panel.message =
            ambiguous
            ? "This path is ambiguous. Choose the file to preview."
            : "Choose a file to preview."
        panel.allowedContentTypes = PreviewKind.acceptedExtensions.sorted().compactMap {
            UTType(filenameExtension: $0)
        }
        guard await panel.beginSheetModal(for: window) == .OK else { return nil }
        return panel.url
    }

    func show(_ target: URL) {
        if target != url {
            stop()
            if let url, PreviewKind(url: url) == .pdf { pdfReader.reset() }
            url = target
            document = nil
            asset = nil
            problem = nil
            row = nil
            jsonPosition = nil
            zoom = 1
            expandedJSON = [[]]
        }
        guard PreviewKind.accepts(target) else {
            problem = PreviewReadError.unsupported.localizedDescription
            return
        }
        parent = FileWatch(target.deletingLastPathComponent()) { [weak self] in
            self?.reload()
        }
        reload(immediate: true)
    }

    func stop() {
        pending?.cancel()
        pending = nil
        file = nil
        parent = nil
    }

    private func reload(immediate: Bool = false) {
        guard let url, let kind = PreviewKind(url: url) else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(140)) }
                try Task.checkCancellation()
                self?.file = FileWatch(url) { [weak self] in self?.reload() }
                if kind == .markdown {
                    let next = try await MarkdownDocument.read(url, previous: self?.document?.source)
                    guard !Task.isCancelled, let self else { return }
                    if let next { self.document = next }
                } else {
                    let next = try await PreviewAsset.read(url, kind: kind, previous: self?.asset?.bytes)
                    guard !Task.isCancelled, let self else { return }
                    if let next { self.asset = next }
                }
                guard !Task.isCancelled, let self else { return }
                self.problem = self.file == nil || self.parent == nil ? "Live updates unavailable." : nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                let reason =
                    (error as? POSIXError)?.code == .ENOENT
                    ? "File missing. Waiting for it to return."
                    : "Couldn’t open this file. \(error.localizedDescription)"
                self.problem =
                    (self.document == nil && self.asset == nil ? "" : "Preview out of date. ") + reason
            }
        }
    }
}
