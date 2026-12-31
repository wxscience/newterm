import SwiftUI

struct BrowserEntry: Identifiable {
    let url: URL
    let directory: Bool
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var canPreview: Bool { !directory && PreviewKind.accepts(url) }

    static func contents(of folder: URL, showHidden: Bool) async throws -> [Self] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: showHidden ? [] : [.skipsHiddenFiles]
        ).map { url in
            let info = try? url.resourceValues(forKeys: keys)
            let directory =
                info?.isSymbolicLink == true
                ? (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory)
                : info?.isDirectory
            return Self(url: url, directory: directory == true)
        }.sorted { first, second in
            if first.directory != second.directory { return first.directory }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }
}

@MainActor
final class FileBrowser: ObservableObject {
    @Published private(set) var folder = FileManager.default.homeDirectoryForCurrentUser
    @Published private(set) var terminalFolder: URL?
    @Published private(set) var followsTerminal = true
    @Published private(set) var showHidden = false
    @Published private(set) var entries: [BrowserEntry] = []
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published var position: URL?
    private var pending: Task<Void, Never>?

    func follow(_ folder: URL?) {
        let folder = folder?.standardizedFileURL
        guard terminalFolder != folder else { return }
        terminalFolder = folder
        if folder != nil { followTerminal() }
    }

    func browse(_ folder: URL) {
        followsTerminal = false
        updateFolder(folder.standardizedFileURL)
    }

    func followTerminal() {
        followsTerminal = true
        if let terminalFolder { updateFolder(terminalFolder) }
    }

    func toggleHidden() {
        showHidden.toggle()
        refresh()
    }

    func refresh() {
        pending?.cancel()
        let folder = folder
        let showHidden = showHidden
        loading = true
        problem = nil
        pending = Task { [weak self] in
            do {
                let entries = try await BrowserEntry.contents(of: folder, showHidden: showHidden)
                guard let self, !Task.isCancelled else { return }
                self.entries = entries
                self.loading = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.entries = []
                self.problem = error.localizedDescription
                self.loading = false
            }
        }
    }

    private func updateFolder(_ next: URL) {
        if folder != next {
            folder = next
            position = nil
            entries = []
        }
        refresh()
    }
}

@MainActor
struct FilesSidebar: View {
    @ObservedObject var browser: FileBrowser
    @ObservedObject var shell: Shell
    let p: Palette
    let open: (URL) -> Void

    private var parents: [URL] {
        var paths = [browser.folder]
        while let current = paths.last, current.path != "/" {
            paths.append(current.deletingLastPathComponent())
        }
        return paths.reversed()
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            p.edge.tint.frame(height: 1)
            listing.frame(maxWidth: .infinity, maxHeight: .infinity)
            p.edge.tint.frame(height: 1)
            HStack(spacing: 4) {
                Button {
                    browser.followTerminal()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: browser.followsTerminal ? "location.fill" : "location")
                        Text("Follow terminal").lineLimit(1)
                    }
                }
                .buttonStyle(ActionButton(p: p.foregrounds(on: p.bar)))
                .disabled(browser.terminalFolder == nil || browser.followsTerminal)
                .help("Follow the active terminal’s folder")
                Spacer(minLength: 2)
                Button {
                    shell.changeDirectory(to: browser.folder)
                } label: {
                    Text("Change terminal folder").lineLimit(1)
                }
                .buttonStyle(ActionButton(p: p.foregrounds(on: p.bar)))
                .disabled(!shell.ready || browser.folder == browser.terminalFolder || browser.problem != nil)
                .accessibilityLabel("Change terminal folder to \(folderLabel(browser.folder))")
                .help("Change terminal folder to \(browser.folder.path)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .onAppear { browser.refresh() }
    }

    private var toolbar: some View {
        let background = p.customColors ? p.bar.tint : p.bar.tint.opacity(0.65)
        let content = p.foregrounds(on: p.bar)
        return HStack(spacing: 10) {
            Button {
                browser.browse(browser.folder.deletingLastPathComponent())
            } label: {
                Image(systemName: "arrow.up").frame(width: 15, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(browser.folder.path == "/")
            .help("Go to parent folder")
            .accessibilityLabel("Go to parent folder")
            Menu {
                ForEach(parents, id: \.self) { folder in
                    Button(folderLabel(folder)) { browser.browse(folder) }
                }
            } label: {
                Label(folderLabel(browser.folder), systemImage: "folder")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
            .help(browser.folder.path)
            Spacer(minLength: 0)
            Toggle(isOn: Binding(get: { browser.showHidden }, set: { _ in browser.toggleHidden() })) {
                Image(systemName: "eye").foregroundStyle(
                    browser.showHidden ? content.key.tint : content.muted.tint)
            }
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .help("Show hidden files")
            .accessibilityLabel("Show hidden files")
            Button {
                browser.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh files")
            .accessibilityLabel("Refresh files")
        }
        .foregroundStyle(content.muted.tint)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(background)
    }

    @ViewBuilder private var listing: some View {
        if let problem = browser.problem {
            VStack(spacing: 6) {
                Text("Couldn’t list this folder").foregroundStyle(p.warning.tint)
                Text(problem).font(.caption)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(p.muted.tint)
            .padding(18)
        } else if browser.entries.isEmpty {
            if browser.loading {
                ProgressView().controlSize(.small)
            } else {
                Text("This folder is empty.").foregroundStyle(p.muted.tint).padding(18)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(browser.entries) { entry in
                        Button {
                            if entry.directory { browser.browse(entry.url) } else { open(entry.url) }
                        } label: {
                            BrowserRow(entry: entry, p: p)
                        }
                        .buttonStyle(.plain)
                        .disabled(!entry.directory && !entry.canPreview)
                        .help(
                            entry.canPreview || entry.directory
                                ? entry.name : "No preview available for \(entry.name)")
                    }
                }
                .scrollTargetLayout()
                .padding(6)
            }
            .scrollPosition(id: $browser.position)
        }
    }

    private func folderLabel(_ folder: URL) -> String { folder.path == "/" ? "/" : folder.lastPathComponent }
}

private struct BrowserRow: View {
    let entry: BrowserEntry
    let p: Palette
    @State private var hovered = false

    var body: some View {
        let canHighlight = hovered && (entry.directory || entry.canPreview)
        let content = p.foregrounds(on: canHighlight ? p.bar : p.panel)
        HStack(spacing: 9) {
            Image(systemName: entry.directory ? "folder.fill" : "doc.text")
                .foregroundStyle(entry.directory ? content.key.tint : content.muted.tint)
                .frame(width: 17)
                .accessibilityHidden(true)
            Text(entry.name).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(entry.directory || entry.canPreview ? content.ink.tint : content.muted.tint)
            Spacer()
            if entry.directory {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(content.muted.tint).accessibilityHidden(true)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(
            canHighlight ? p.bar.tint : .clear,
            in: RoundedRectangle(cornerRadius: 4)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityLabel(entry.directory ? "\(entry.name), folder" : entry.name)
    }
}
