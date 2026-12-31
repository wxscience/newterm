import SwiftUI

struct CommandPaletteAction: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let perform: () -> Void
    var isSetting: Bool { id == "settings" || id.hasPrefix("theme-") }
}

struct SavedPaletteCommand: Codable, Identifiable {
    let id: UUID
    let name: String
    let command: String
}

enum PaletteFiles {
    static func search(_ query: String, in directory: URL?) -> [URL] {
        guard !query.isEmpty, let directory, directory.isFileURL else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard
            let walker = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
        else { return [] }
        let skippedFolders: Set<String> = [
            "library", "build", "node_modules", "deriveddata", "credentials", "secrets",
        ]
        let skippedPackages: Set<String> = ["app", "bundle", "framework", "xcodeproj", "xcworkspace"]
        let skippedExtensions: Set<String> = ["pem", "key", "p12", "pfx"]
        let resourceKeys = Set(keys)
        var matches = [URL]()
        for (index, entry) in walker.enumerated() {
            if Task.isCancelled { return [] }
            if index == 8000 { break }
            guard let file = entry as? URL else { continue }
            guard walker.level <= 8, let values = try? file.resourceValues(forKeys: resourceKeys),
                values.isSymbolicLink != true
            else {
                walker.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                if walker.level == 8 || skippedFolders.contains(file.lastPathComponent.lowercased())
                    || skippedPackages.contains(file.pathExtension.lowercased())
                {
                    walker.skipDescendants()
                }
            } else if values.isRegularFile == true, PreviewKind.accepts(file),
                !skippedExtensions.contains(file.pathExtension.lowercased()),
                relativePath(file, in: directory).localizedStandardContains(query)
            {
                matches.append(file)
                if matches.count == 60 { break }
            }
        }
        return matches.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func relativePath(_ file: URL, in directory: URL?) -> String {
        guard let directory else { return file.lastPathComponent }
        let base = directory.standardizedFileURL.path
        let prefix = base == "/" ? base : base + "/"
        let path = file.standardizedFileURL.path
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : file.lastPathComponent
    }
}

struct CommandPalette: View {
    @ObservedObject var shell: Shell
    let location: String
    let p: Palette
    let actions: [CommandPaletteAction]
    let openFile: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("savedPaletteCommands") private var savedData = Data()
    @FocusState private var focus: Field?
    @State private var query = ""
    @State private var selection: String?
    @State private var fileResults: (key: FileSearchKey, files: [URL])?
    @State private var historyResults: (key: HistorySearchKey, commands: [String])?
    @State private var historyInFlight: UUID?
    @State private var chosen: Item?
    @State private var session: UUID?
    @State private var pending = false
    @State private var requestedRuns = Set<String>()
    @State private var feedback: String?
    @State private var editing = false
    @State private var name = ""
    @State private var command = ""
    @State private var confirmDelete = false

    private enum Field { case search, name, copy }

    private struct FileSearchKey: Equatable {
        let query: String
        let directory: URL?
    }

    private struct HistorySearchKey: Equatable {
        let query: String
        let session: UUID
        let ready: Bool
    }

    private enum Item: Identifiable, Equatable {
        case saved(SavedPaletteCommand)
        case history(String)
        case file(URL)
        case action(CommandPaletteAction)

        static func == (lhs: Item, rhs: Item) -> Bool { lhs.id == rhs.id }

        var id: String {
            switch self {
            case .saved(let value): return "saved:\(value.id)"
            case .history(let value): return "history:\(value)"
            case .file(let value): return "file:\(value.path)"
            case .action(let value): return "action:\(value.id)"
            }
        }

        var title: String {
            switch self {
            case .saved(let value): return value.name
            case .history(let value): return value
            case .file(let value): return value.lastPathComponent
            case .action(let value): return value.title
            }
        }

        var icon: String {
            switch self {
            case .saved: return "bookmark"
            case .history: return "clock.arrow.circlepath"
            case .file: return "doc"
            case .action(let value): return value.icon
            }
        }

        var command: String? {
            switch self {
            case .saved(let value): return value.command
            case .history(let value): return value
            case .file, .action: return nil
            }
        }

        func detail(in directory: URL?) -> String {
            switch self {
            case .saved(let value): return value.command
            case .history: return "zsh history"
            case .file(let value): return PaletteFiles.relativePath(value, in: directory)
            case .action(let value): return value.detail
            }
        }
    }

    private var saved: [SavedPaletteCommand] {
        (try? JSONDecoder().decode([SavedPaletteCommand].self, from: savedData)) ?? []
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var fileSearchKey: FileSearchKey {
        FileSearchKey(query: searchText, directory: shell.cwd)
    }

    private var historySearchKey: HistorySearchKey {
        HistorySearchKey(query: searchText, session: shell.sessionID, ready: shell.ready)
    }

    private var fileMatches: [URL]? {
        fileResults?.key == fileSearchKey ? fileResults?.files : nil
    }

    private var historyMatches: [String]? {
        guard let historyResults, historyResults.key.query == searchText,
            historyResults.key.session == shell.sessionID
        else { return nil }
        return historyResults.commands
    }

    private var groups: [(String, [Item])] {
        [
            ("Saved commands", saved.map(Item.saved).filter(matches)),
            ("Actions", actions.filter { !$0.isSetting }.map(Item.action).filter(matches)),
            ("Settings", actions.filter(\.isSetting).map(Item.action).filter(matches)),
            ("zsh history", historyMatches?.map(Item.history) ?? []),
            ("Files in current folder", fileMatches?.map(Item.file) ?? []),
        ].filter { !$0.1.isEmpty }
    }

    private var items: [Item] { groups.flatMap { $0.1 } }

    var body: some View {
        VStack(spacing: 0) {
            if editing {
                editor
            } else if let chosen, let command = chosen.command {
                review(chosen, command: command)
            } else {
                browser
            }
        }
        .frame(minWidth: 360, idealWidth: 580, maxWidth: 610, minHeight: 310, idealHeight: 470, maxHeight: 490)
        .background(p.panel.tint)
        .foregroundStyle(p.ink.tint)
        .preferredColorScheme(.dark)
        .onAppear {
            session = shell.sessionID
            focus = .search
        }
        .onExitCommand(perform: goBack)
    }

    private var browser: some View {
        let visibleGroups = groups
        let selectedID = selection ?? visibleGroups.first?.1.first?.id
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(p.key.tint).accessibilityHidden(true)
                TextField("Search commands, actions, and files", text: $query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($focus, equals: .search)
                    .accessibilityHint(
                        "Use the Up and Down Arrow keys to select a result, then Return to open it."
                    )
                    .onSubmit {
                        if let item = items.first(where: { $0.id == selection }) ?? items.first { select(item) }
                    }
                    .onKeyPress(.upArrow) {
                        move(-1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        move(1)
                        return .handled
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(p.muted.tint)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }.buttonStyle(.plain).foregroundStyle(p.muted.tint).accessibilityLabel("Close command palette")
            }.padding(16)
            Rectangle().fill(p.edge.tint).frame(height: 1)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(visibleGroups, id: \.0) { group in
                            Text(group.0).font(.caption.weight(.semibold)).foregroundStyle(p.muted.tint)
                                .padding(.horizontal, 8).padding(.top, 6).accessibilityAddTraits(.isHeader)
                            ForEach(group.1) { item in row(item, selected: item.id == selectedID).id(item.id) }
                        }
                        if visibleGroups.isEmpty {
                            let isSearching =
                                !searchText.isEmpty
                                && (fileMatches == nil || (shell.ready && historyMatches == nil))
                            Text(isSearching ? "Searching…" : "No matches")
                                .font(.subheadline).foregroundStyle(p.muted.tint).padding(10)
                        }
                        if !searchText.isEmpty && !shell.ready && historyMatches == nil {
                            Text("zsh history is available at an empty prompt.")
                                .font(.caption).foregroundStyle(p.muted.tint).padding(8)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }.onChange(of: selection) { _, id in
                    if let id { scroller.scrollTo(id) }
                }
            }
            Rectangle().fill(p.edge.tint).frame(height: 1)
            HStack(spacing: 12) {
                Text(location).font(.caption.weight(.semibold)).foregroundStyle(p.key.tint)
                Text("↑ ↓ Select   ↩ Open").font(.caption).foregroundStyle(p.muted.tint)
                    .accessibilityHidden(true)
                Spacer()
                Button {
                    edit()
                } label: {
                    Label("Save a command", systemImage: "plus")
                }
                .buttonStyle(ActionButton(p: p))
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onChange(of: query) { selection = nil }
        .task(id: fileSearchKey) { await searchFiles(fileSearchKey) }
        .task(id: historySearchKey) { await searchHistory(historySearchKey) }
    }

    private func row(_ item: Item, selected: Bool) -> some View {
        Button {
            selection = item.id
            select(item)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: item.icon).frame(width: 19).foregroundStyle(
                    selected ? p.key.tint : p.muted.tint
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    let detail = item.detail(in: shell.cwd)
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(p.muted.tint).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "return").font(.caption).foregroundStyle(p.key.tint).accessibilityHidden(
                        true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(selected ? p.key.tint.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func review(_ item: Item, command: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: goBack) { Label("Search results", systemImage: "chevron.left") }.buttonStyle(.link)
            Text("\(location) · \(shell.directory)").font(.caption).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(p.muted.tint)
            Label(item.title == command ? "zsh history" : item.title, systemImage: item.icon)
                .font(.title3.weight(.semibold)).lineLimit(2)
            ScrollView {
                Text(verbatim: command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .foregroundStyle(p.foregrounds(on: p.base).ink.tint)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.background(p.base.tint, in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 8) { commandButtons(command) }
            if let note = commandAvailability(command) ?? feedback {
                Text(note).font(.caption).foregroundStyle(p.muted.tint)
            }
            switch item {
            case .saved(let savedCommand):
                Button("Delete saved command…", role: .destructive) { confirmDelete = true }.buttonStyle(.link)
                    .confirmationDialog(
                        "Delete \(savedCommand.name)?", isPresented: $confirmDelete, titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            store(saved.filter { $0.id != savedCommand.id })
                            goBack()
                        }
                    }
            case .history:
                Button("Save as…") { edit(command) }.buttonStyle(.link).disabled(!Suggestion.valid(command))
            case .action, .file: EmptyView()
            }
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear { focus = .copy }
    }

    @ViewBuilder private func commandButtons(_ command: String) -> some View {
        Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            feedback = "Copied"
        }.buttonStyle(ActionButton(p: p)).focusable().focused($focus, equals: .copy)
        Button("Insert") { apply(command, run: false) }
            .buttonStyle(ActionButton(p: p)).disabled(!canApply(command))
        Button(requestedRuns.contains(command) ? "Run requested" : "Run once") { apply(command, run: true) }
            .buttonStyle(ActionButton(p: p, primary: true)).disabled(
                requestedRuns.contains(command) || !canApply(command))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save a command").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 5) {
                Text("Name").font(.subheadline).foregroundStyle(p.muted.tint).accessibilityHidden(true)
                TextField("Name", text: $name).focused($focus, equals: .name)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Command").font(.subheadline).foregroundStyle(p.muted.tint).accessibilityHidden(true)
                TextField("Command", text: $command, axis: .vertical).lineLimit(2...8)
                    .font(.system(.body, design: .monospaced))
                if let invalidCommand { Text(invalidCommand).font(.caption).foregroundStyle(p.warning.tint) }
            }
            Spacer(minLength: 8)
            HStack {
                Button("Cancel", action: goBack)
                Spacer()
                Button("Save", action: save)
                    .buttonStyle(ActionButton(p: p, primary: true))
                    .disabled(cleanName.isEmpty || invalidCommand != nil || !Suggestion.valid(cleanCommand))
            }
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanCommand: String { command.trimmingCharacters(in: .whitespaces) }
    private var invalidCommand: String? {
        if saved.contains(where: { $0.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame }) {
            return "There’s already a command with this name."
        }
        if !cleanCommand.isEmpty && !Suggestion.valid(cleanCommand) {
            return "Use one line of shell text, up to 460 bytes."
        }
        return nil
    }

    private func edit(_ initialCommand: String = "") {
        name = ""
        command = initialCommand
        editing = true
        focus = .name
    }

    private func save() {
        guard !cleanName.isEmpty, invalidCommand == nil, Suggestion.valid(cleanCommand) else { return }
        let added = SavedPaletteCommand(id: UUID(), name: cleanName, command: cleanCommand)
        store(saved + [added])
        editing = false
        reveal(.saved(added))
    }

    private func store(_ commands: [SavedPaletteCommand]) {
        if let data = try? JSONEncoder().encode(commands) { savedData = data }
    }

    private func matches(_ item: Item) -> Bool {
        let query = searchText
        return query.isEmpty || item.title.localizedStandardContains(query)
            || item.detail(in: shell.cwd).localizedStandardContains(query)
    }

    private func searchFiles(_ key: FileSearchKey) async {
        guard !key.query.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }
        let fileSearch = Task.detached(priority: .userInitiated) {
            PaletteFiles.search(key.query, in: key.directory)
        }
        let files = await withTaskCancellationHandler {
            await fileSearch.value
        } onCancel: {
            fileSearch.cancel()
        }
        guard !Task.isCancelled, fileSearchKey == key else { return }
        fileResults = (key, files)
    }

    private func searchHistory(_ key: HistorySearchKey) async {
        guard key.ready, !key.query.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }
        let request = UUID()
        historyInFlight = request
        defer { if historyInFlight == request { historyInFlight = nil } }
        let commands = await shell.searchHistory(key.query)
        guard !Task.isCancelled, historySearchKey == key else { return }
        var seen = Set<String>()
        historyResults = (key, commands.filter { !$0.isEmpty && seen.insert($0).inserted })
    }

    private func move(_ step: Int) {
        let available = items
        guard !available.isEmpty else { return }
        let index = available.firstIndex(where: { $0.id == selection }) ?? 0
        selection = available[min(available.count - 1, max(0, index + step))].id
    }

    private func select(_ item: Item) {
        switch item {
        case .action(let action):
            dismiss()
            action.perform()
        case .file(let url):
            dismiss()
            openFile(url)
        case .history, .saved:
            reveal(item)
        }
    }

    private func reveal(_ item: Item) {
        chosen = item
        feedback = nil
        focus = nil
    }

    private func goBack() {
        if editing {
            editing = false
            focus = chosen == nil ? .search : .copy
        } else if chosen != nil {
            guard !pending else { return }
            chosen = nil
            focus = .search
        } else {
            dismiss()
        }
    }

    private func commandAvailability(_ command: String) -> String? {
        if !Suggestion.valid(command) { return "This command is available to copy." }
        if session != shell.sessionID {
            return "The active shell session changed. Reopen the palette to continue."
        }
        if pending { return "Waiting for zsh…" }
        if historyInFlight != nil { return "Waiting for history search…" }
        if !shell.ready { return "Insert and Run once need an empty zsh prompt." }
        return nil
    }

    private func canApply(_ command: String) -> Bool { commandAvailability(command) == nil }

    private func apply(_ command: String, run: Bool) {
        guard canApply(command), !run || !requestedRuns.contains(command) else { return }
        pending = true
        if run { requestedRuns.insert(command) }
        feedback = nil
        var sent = false
        shell.apply(command, run: run) { accepted in
            pending = false
            if accepted {
                dismiss()
            } else {
                if run && !sent { requestedRuns.remove(command) }
                feedback = "Couldn’t confirm. Check the terminal first."
            }
        }
        sent = true
    }
}
