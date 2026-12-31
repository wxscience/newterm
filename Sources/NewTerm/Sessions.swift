import SwiftUI

/// The session owns the terminal and its sidebar. Removing its views while a tab
/// is hidden must not close the pty or discard in-flight work.
@MainActor
final class Pane: ObservableObject, Identifiable {
    let id = UUID()
    let shell = Shell()
    let chat = ChatSession()
    let preview = MarkdownPreview()
    let browser = FileBrowser()
    let git = GitDashboard()
    @Published var tab = SidebarTab.assistant
    @Published var visible = true
    private(set) var failureOutput: String?
    private(set) var closed = false
    private var started = false
    private let initialFolder: URL?

    init(folder: URL? = nil) { initialFolder = folder }

    func launch() {
        guard !started, !closed else { return }
        started = true
        #if NEWTERM_SMOKE
            shell.view.suspendsRenderingWhenNotVisible = false
            shell.start(clean: true)
        #else
            shell.start(directory: initialFolder)
        #endif
    }

    func show(_ selection: SidebarTab) {
        visible = true
        tab = selection
    }

    func record(_ result: CommandResult) {
        failureOutput = result.status != 0 && !result.interrupted ? shell.excerpt() : nil
    }

    func explain() {
        guard !closed, let failureOutput, let result = shell.lastResult, !shell.commandRunning,
            chat.attachFailure(output: failureOutput, status: result.status)
        else { return }
        show(.assistant)
    }

    func restart() {
        CommandCompletionAlerts.shared.invalidate(paneID: id, sessionID: shell.sessionID)
        failureOutput = nil
        shell.start(clean: shell.clean, directory: shell.cwd)
    }

    func open(_ url: URL) {
        guard !closed else { return }
        preview.show(url)
        show(.preview)
    }

    func choose(ambiguous: Bool = false) {
        let session = shell.sessionID
        Task { @MainActor [weak self] in
            guard let self, !self.closed,
                let url = await self.preview.choose(
                    in: self.shell.view.window,
                    folder: self.shell.cwd, ambiguous: ambiguous),
                self.shell.sessionID == session
            else { return }
            self.open(url)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        CommandCompletionAlerts.shared.invalidate(paneID: id, sessionID: shell.sessionID)
        shell.onResult = nil
        shell.view.onActivate = nil
        shell.view.onAskSelection = nil
        shell.view.onMarkdown = nil
        git.stop()
        preview.stop()
        chat.disconnect()
        shell.stop()
    }
}

@MainActor
final class SessionTab: ObservableObject, Identifiable {
    let id = UUID()
    @Published var panes: [Pane]
    @Published var selected: UUID
    var active: Pane { panes.first { $0.id == selected } ?? panes[0] }

    init(_ pane: Pane) {
        panes = [pane]
        selected = pane.id
    }
}

@MainActor
final class WindowSessions: ObservableObject {
    @Published private(set) var tabs: [SessionTab]
    @Published private(set) var current: SessionTab
    var active: Pane { current.active }
    weak var window: NSWindow?
    private(set) var closed = false

    init() {
        let tab = SessionTab(Pane())
        tabs = [tab]
        current = tab
        connect(tab.active)
    }

    private func connect(_ pane: Pane) {
        pane.shell.onResult = { [weak self, weak pane] result in
            guard let self, let pane, !pane.closed else { return }
            pane.record(result)
            guard !result.interrupted,
                let tabIndex = self.tabs.firstIndex(where: { $0.panes.contains(where: { $0 === pane }) }),
                let index = self.tabs[tabIndex].panes.firstIndex(where: { $0 === pane })
            else { return }
            let prefs = UserDefaults.standard
            CommandCompletionAlerts.shared.completed(
                paneID: pane.id, sessionID: pane.shell.sessionID, elapsed: result.duration,
                status: result.status,
                isAway: self.active !== pane || !NSApp.isActive || self.window?.isKeyWindow != true,
                enabled: prefs.bool(forKey: CommandCompletionAlerts.enabledKey),
                threshold: prefs.integer(forKey: CommandCompletionAlerts.thresholdKey),
                tabNumber: tabIndex + 1, paneNumber: index + 1)
        }
        pane.shell.view.onActivate = { [weak self, weak pane] in
            guard let self, let pane, !pane.closed, self.active !== pane,
                self.current.panes.contains(where: { $0 === pane })
            else { return }
            self.selectPane(pane, focus: false)
        }
        pane.shell.view.onMarkdown = { [weak pane] link in
            guard let pane, !pane.closed else { return }
            if let url = link.resolved() {
                guard FileManager.default.fileExists(atPath: url.path) else {
                    pane.shell.notice = "File not found: \(url.lastPathComponent)"
                    return
                }
                pane.open(url)
            } else if pane.shell.view.window?.firstResponder === pane.shell.view {
                pane.choose(ambiguous: true)
            }
        }
        pane.shell.view.onAskSelection = { [weak self, weak pane] text in
            guard let self, let pane, !pane.closed, self.active === pane,
                pane.chat.attachSelection(text)
            else { return }
            pane.show(.assistant)
        }
    }

    @discardableResult
    func returnTo(paneID: UUID, sessionID: UUID) -> Bool {
        guard !closed, let tab = tabs.first(where: { $0.panes.contains(where: { $0.id == paneID }) }),
            let pane = tab.panes.first(where: { $0.id == paneID }),
            !pane.closed, pane.shell.sessionID == sessionID
        else { return false }
        current = tab
        selectPane(pane)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return true
    }

    private func focusSoon(_ pane: Pane) {
        DispatchQueue.main.async { [weak self, weak pane] in
            guard let self, let pane, self.active === pane, !pane.closed else { return }
            pane.shell.focus()
        }
    }

    func selectTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        current = tab
        focusSoon(active)
    }

    func selectPane(_ pane: Pane, focus: Bool = true) {
        guard !pane.closed, current.panes.contains(where: { $0 === pane }) else { return }
        if current.selected != pane.id {
            objectWillChange.send()
            current.selected = pane.id
        }
        if focus { focusSoon(pane) }
    }

    func advance(_ step: Int) {
        guard let i = tabs.firstIndex(where: { $0 === current }) else { return }
        selectTab(tabs[(i + tabs.count + step) % tabs.count].id)
    }

    func newTab() {
        let pane = Pane(folder: active.shell.cwd)
        connect(pane)
        let tab = SessionTab(pane)
        tabs.append(tab)
        selectTab(tab.id)
    }

    func split() {
        if let other = current.panes.first(where: { $0 !== active }) {
            selectPane(other)
            return
        }
        let pane = Pane(folder: active.shell.cwd)
        connect(pane)
        current.panes.append(pane)
        selectPane(pane)
    }

    func closePane(_ pane: Pane) {
        guard let tab = tabs.first(where: { t in t.panes.contains(where: { $0 === pane }) }) else { return }
        if tab.panes.count == 1 {
            closeTab(tab.id)
            return
        }
        objectWillChange.send()
        tab.panes.removeAll { $0 === pane }
        tab.selected = tab.panes[0].id
        pane.close()
        if tab === current { focusSoon(active) }
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs.count == 1 {
            window?.performClose(nil)
            return
        }
        let tab = tabs.remove(at: index)
        if current === tab {
            current = tabs[min(index, tabs.count - 1)]
            focusSoon(active)
        }
        for pane in tab.panes { pane.close() }
    }

    func stop() {
        guard !closed else { return }
        closed = true
        for tab in tabs { for pane in tab.panes { pane.close() } }
    }
}
