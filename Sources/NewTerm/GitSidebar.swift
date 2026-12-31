import SwiftUI

@MainActor
final class GitDashboard: ObservableObject {
    @Published private(set) var repository: Repository?
    @Published private(set) var error: String?
    @Published private(set) var selected: GitChange?
    @Published private(set) var diffLines: [String]?
    @Published private(set) var loading = false
    private var work: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var folder: URL?

    func follow(_ folder: URL?) {
        if self.folder != folder {
            self.folder = folder
            repository = nil
            choose(nil)
        }
        refresh()
    }

    func refresh() {
        work?.cancel()
        reading?.cancel()
        guard let folder else {
            loading = false
            error = "Waiting for the terminal folder…"
            return
        }
        loading = true
        error = nil
        work = Task { [weak self] in
            do {
                let repo = try await Repository.load(folder)
                guard let self, !Task.isCancelled else { return }
                self.repository = repo
                self.loading = false
                if let id = self.selected?.id { self.choose(repo.changes.first { $0.id == id }) }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.repository = nil
                self.choose(nil)
                self.error = error.localizedDescription
                self.loading = false
            }
        }
    }

    func choose(_ change: GitChange?) {
        reading?.cancel()
        selected = change
        diffLines = nil
        guard let change, let repository else { return }
        reading = Task { [weak self] in
            do {
                let diff = try await repository.diff(for: change)
                guard !Task.isCancelled else { return }
                self?.diffLines = diff.components(separatedBy: "\n")
            } catch {
                if !Task.isCancelled { self?.diffLines = [error.localizedDescription] }
            }
        }
    }

    func stop() {
        work?.cancel()
        reading?.cancel()
    }
}

struct GitSidebar: View {
    @ObservedObject var dashboard: GitDashboard
    let p: Palette

    var body: some View {
        VStack(spacing: 0) {
            let header = p.foregrounds(on: p.bar)
            HStack(spacing: 8) {
                if dashboard.selected != nil {
                    Button {
                        dashboard.choose(nil)
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .help("All changes").accessibilityLabel("All changes")
                }
                Image(systemName: "arrow.triangle.branch").foregroundStyle(header.key.tint)
                Text(dashboard.repository?.branch ?? "Working tree")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                if dashboard.loading { ProgressView().controlSize(.small) }
                Button(action: dashboard.refresh) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh Git status").help("Refresh Git status")
            }
            .buttonStyle(.plain).padding(.horizontal, 15).frame(height: 39)
            .foregroundStyle(header.ink.tint)
            .background(p.customColors ? p.bar.tint : p.bar.tint.opacity(0.7))
            if let error = dashboard.error {
                note(error, "folder")
            } else if let file = dashboard.selected {
                diff(file)
            } else if let repo = dashboard.repository {
                if repo.changes.isEmpty {
                    note("No pending changes in \(repo.root.lastPathComponent).", "checkmark.circle")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            group(repo.changes.filter(\.staged), title: "Staged")
                            group(repo.changes.filter { !$0.staged }, title: "Unstaged")
                        }.padding(.horizontal, 10).padding(.bottom)
                    }
                }
            } else {
                Spacer()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func note(_ text: String, _ icon: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(p.key.tint)
            Text(text).foregroundStyle(p.muted.tint).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func group(_ entries: [GitChange], title: String) -> some View {
        if !entries.isEmpty {
            Text("\(title) · \(entries.count)").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.muted.tint).padding(.top, 17).padding(.bottom, 4).padding(.leading, 5)
            ForEach(entries) { file in
                Button {
                    dashboard.choose(file)
                } label: {
                    HStack(spacing: 9) {
                        let label = p.foregrounds(on: p.bar)
                        Text(file.code).font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(
                                (file.code == "D" ? label.warning : file.staged ? label.success : label.branch)
                                    .tint
                            )
                            .frame(width: 20, height: 22)
                            .background(p.bar.tint, in: RoundedRectangle(cornerRadius: 4))
                        Text(verbatim: file.path).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(p.muted.tint)
                    }.padding(5).contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(file.label) · \(file.path)")
            }
        }
    }

    @ViewBuilder private func diff(_ file: GitChange) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: file.path).lineLimit(2).truncationMode(.middle).font(.headline)
            Text("\(file.staged ? "Staged" : "Unstaged") · \(file.label)")
                .font(.caption).foregroundStyle(p.muted.tint).padding(.top, 4)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { p.edge.tint.frame(height: 1) }
        if let lines = dashboard.diffLines {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { i in
                        let line = lines[i]
                        let tint = color(for: line)
                        Text(verbatim: line.isEmpty ? " " : line)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(tint.tint).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.horizontal, 10).padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(tint == p.ink || tint == p.muted ? .clear : tint.tint.opacity(0.09))
                    }
                }.padding(.vertical, 8)
            }
        } else {
            ProgressView().controlSize(.small).frame(maxHeight: .infinity)
        }
    }

    private func color(for line: String) -> Int {
        if line.hasPrefix("@@") { return p.key }
        if line.hasPrefix("+++ ") || line.hasPrefix("--- ") || line.hasPrefix("diff ")
            || line.hasPrefix("index ")
        {
            return p.muted
        }
        if line.hasPrefix("+") { return p.success }
        if line.hasPrefix("-") { return p.warning }
        return p.ink
    }
}
