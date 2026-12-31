import AppKit
import SwiftTerm

enum Assets {
    static let root: URL = {
        let bundled = Bundle.main.resourceURL ?? URL(fileURLWithPath: "/")
        if FileManager.default.fileExists(atPath: bundled.appendingPathComponent("Integration.zsh").path) {
            return bundled
        }
        #if NEWTERM_SMOKE || DEBUG
            return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        #else
            // A distributed app must never source shell integration from the developer's tree.
            return bundled
        #endif
    }()
}

/// A short-lived ZDOTDIR relays the user's zsh startup files, then hands
/// control back to their normal environment. No changes to ~/.zshrc.
final class ShellBridge {
    let folder: URL
    let token = UUID().uuidString
    var input: URL { folder.appendingPathComponent("input") }

    init() throws {
        let fm = FileManager.default
        folder = fm.temporaryDirectory.appendingPathComponent("NewTerm-\(token)", isDirectory: true)
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        guard mkfifo(input.path, 0o600) == 0 else { throw POSIXError(.EIO) }
        for name in [".zshenv", ".zprofile", ".zshrc"] {
            let start =
                name == ".zshenv"
                ? """
                typeset -g _nt_dir="$ZDOTDIR" _nt_token="\(token)" _nt_style="$NT_STYLED"
                typeset -g _nt_original="$NT_DOTDIR" _nt_script="$NT_INTEGRATION"
                unset NT_DOTDIR NT_INTEGRATION NT_STYLED
                """ : ""
            let finish =
                name == ".zshrc"
                ? """
                builtin source "$_nt_script"
                unset _nt_original _nt_style _nt_script _nt_dir
                """
                : """
                _nt_original=${ZDOTDIR-}
                export ZDOTDIR="$_nt_dir"
                """
            let script = """
                \(start)
                if [[ -n "$_nt_original" ]]; then export ZDOTDIR="$_nt_original"; else unset ZDOTDIR; fi
                if [[ -r "${ZDOTDIR:-$HOME}/\(name)" ]]; then
                    builtin source "${ZDOTDIR:-$HOME}/\(name)"
                fi
                \(finish)

                """
            try script.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func environment(clean: Bool, styled: Bool) -> [String] {
        var env = ProcessInfo.processInfo.environment
        // A shell launched during the internal smoke test never loads personal dotfiles.
        if clean {
            env = [
                "HOME": folder.resolvingSymlinksInPath().path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "LANG": "en_US.UTF-8", "USER": NSUserName(),
                "ZDOTDIR": folder.appendingPathComponent("empty").path,
            ]
        }
        env["NT_DOTDIR"] = env["ZDOTDIR"] ?? ""
        env["ZDOTDIR"] = folder.path
        env["NT_STYLED"] = styled ? "1" : "0"
        env["NT_INTEGRATION"] = Assets.root.appendingPathComponent("Integration.zsh").path
        env["TERM"] = "xterm-256color"
        env["TERM_PROGRAM"] = "NewTerm"
        env["COLORTERM"] = "truecolor"
        env["SHELL"] = "/bin/zsh"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env.map { "\($0.key)=\($0.value)" }
    }

    /// One short atomic write. The terminal gets only a private function key,
    /// never raw proposal text or Return. zsh verifies the editor state again.
    func queue(_ command: String, epoch: Int, run: Bool) -> Bool {
        guard Suggestion.valid(command) else { return false }
        return writeRequest("\(epoch):\(run ? "run" : "insert"):\(command)\n")
    }

    func queueHistory(_ request: HistoryRequest, epoch: Int) -> Bool {
        writeRequest("\(epoch):history:\(request.id.uuidString)\n")
    }

    private func writeRequest(_ request: String) -> Bool {
        let fd = open(input.path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let bytes = Array(request.utf8)
        guard bytes.count <= PIPE_BUF else { return false }
        return bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) == $0.count }
    }

    static func directoryCommand(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        guard url.isFileURL, host.isEmpty || host == "localhost" else { return nil }
        let path = url.path
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        var quoted = "builtin cd -- $'"
        for scalar in path.unicodeScalars {
            let character = String(scalar)
            switch scalar {
            case "'", "\\": quoted += "\\" + character
            case _ where Suggestion.valid("a" + character + "b"): quoted += character
            default:
                for byte in character.utf8 { quoted += String(format: "\\%03o", Int(byte)) }
            }
        }
        return quoted + "'"
    }
}

final class ConsoleView: LocalProcessTerminalView {
    var onExit: ((String, Int32?) -> Void)?
    var onMarkdown: ((MarkdownLink) -> Void)?
    var onActivate: (() -> Void)?
    var onAskSelection: ((String) -> Void)?
    var folders = PromptFolders()
    private var monitor: Any?
    private let underline = CALayer()
    private var hoverIndex: Int?
    private var pressed: MarkdownLink?
    private var click: DispatchWorkItem?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        clearLink()
        // Let an already-pressed filename open in this pane even if it is hidden.
        guard window != nil else { return }
        // Follow SwiftTerm's macOS 26 workaround for synthetic mouse presses
        // from tracking areas. Never consume a mouse event.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited, .scrollWheel]) {
            [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .mouseMoved && self.window?.isKeyWindow == true {
                self.showLink(at: event)
            } else {
                self.clearLink()
            }
            return event
        }
    }

    func cancelPendingClick() {
        click?.cancel()
        click = nil
        pressed = nil
    }

    func syncColumns() {
        guard folders.current != nil, let snap = terminalContentSnapshot(region: .rows(0..<0), buffer: .normal)
        else { return }
        folders.resize(row: snap.cursorRow, columns: snap.dimensions.cols)
        clearLink()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if !inLiveResize { syncColumns() }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        syncColumns()
    }

    private func link(at event: NSEvent) -> (MarkdownLink, Int)? {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            bounds.contains(convert(event.locationInWindow, from: nil)),
            let shot = terminalContentSnapshot(region: .viewport),
            shot.dimensions.cols > 0
        else { return nil }
        let index = characterIndex(for: event.locationInWindow)
        let row = index / shot.dimensions.cols
        guard var link = MarkdownLink.find(in: shot, row: row, column: index % shot.dimensions.cols)
        else { return nil }
        link.folder = folders.folder(at: link.row, columns: shot.dimensions.cols)
        return (link, row)
    }

    func clearLink() {
        hoverIndex = nil
        if underline.superlayer != nil && NSCursor.current == .pointingHand { NSCursor.iBeam.set() }
        underline.removeFromSuperlayer()
    }

    func showLink(at event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else {
            clearLink()
            return
        }
        let index = characterIndex(for: event.locationInWindow)
        guard index != hoverIndex else { return }
        clearLink()
        hoverIndex = index
        guard let (link, row) = link(at: event) else { return }
        let cell = caretFrame.size
        underline.frame = CGRect(
            x: Double(link.columns.lowerBound) * cell.width,
            y: bounds.height - Double(row + 1) * cell.height + 1,
            width: Double(link.columns.count) * cell.width, height: 1)
        underline.backgroundColor = caretColor.cgColor
        layer?.addSublayer(underline)
        NSCursor.pointingHand.set()
    }

    override func scrolled(source: TerminalView, position: Double) {
        super.scrolled(source: source, position: position)
        clearLink()
    }

    override var hasFocus: Bool {
        get { super.hasFocus }
        set {
            let wasFocused = super.hasFocus
            super.hasFocus = newValue
            if newValue && !wasFocused { onActivate?() }
        }
    }

    private func activate() {
        guard let window else { return }
        if window.firstResponder === self {
            onActivate?()
        } else {
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        activate()
        click?.cancel()
        clearLink()
        pressed = event.clickCount == 1 ? link(at: event)?.0 : nil
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        activate()
        super.rightMouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        pressed = nil
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        defer { pressed = nil }
        guard let target = pressed, target == link(at: event)?.0, getSelection()?.isEmpty != false else {
            return
        }
        // Leave SwiftTerm's word and line selection gestures intact.
        let work = DispatchWorkItem { [weak self] in self?.onMarkdown?(target) }
        click = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let inherited = super.menu(for: event)
        guard terminalInputStateSnapshot()?.mouseMode == .off else { return inherited }
        guard let selection = getSelection(), !selection.isEmpty, onAskSelection != nil else {
            return inherited
        }
        let menu = (inherited?.copy() as? NSMenu) ?? editMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let item = menu.addItem(
            withTitle: "Ask \(Providers.current.displayName)", action: #selector(askSelection(_:)),
            keyEquivalent: "")
        item.target = self
        item.representedObject = selection
        return menu
    }

    private func editMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "").target = self
        return menu
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(askSelection(_:)) { return onAskSelection != nil }
        return super.validateUserInterfaceItem(item)
    }

    @objc private func askSelection(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? String else { return }
        onActivate?()
        onAskSelection?(selection)
    }

    override func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        super.processTerminated(source, exitCode: exitCode)
        onExit?("Shell exited", exitCode)
    }
    override func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {
        super.processFailedToStart(source, error: error)
        onExit?("Couldn’t start zsh", nil)
    }
}

@MainActor
final class Shell: ObservableObject {
    private static let requestKey = "\u{1b}[6973~"
    let view = ConsoleView(frame: NSRect(x: 0, y: 0, width: 720, height: 450))
    @Published var directory = "~"
    @Published private(set) var cwd: URL?
    @Published var ready = false
    @Published var ended: String?
    @Published var notice: String?
    @Published private(set) var commandRunning = false
    @Published private(set) var lastResult: CommandResult?
    var bridge: ShellBridge?
    private var token: TerminalOscObservation?
    private var epoch = 0
    private var pending: ((Bool) -> Void)?
    private var historyRequest: UUID?
    private var hasStarted = false
    private var commandSequence = 0
    private var activeCommand: (sequence: Int, id: UUID, startedAt: TimeInterval)?
    private(set) var clean = false
    private(set) var sessionID = UUID()
    var onOutput: (() -> Void)?
    var onResult: ((CommandResult) -> Void)?

    init() {
        view.changeScrollback(5000)
        view.lineSpacing = 1.15
        view.caretViewTracksFocus = true
        view.backgroundOpacity = 0
        view.collapseBrightColorsToBase = false
        view.onExit = { [weak self] reason, exitCode in
            guard let self else { return }
            self.ended = reason
            self.ready = false
            self.finish(false)
            if let active = self.activeCommand {
                let elapsed = ProcessInfo.processInfo.systemUptime - active.startedAt
                self.completeCommand(
                    duration: elapsed, status: Int(exitCode ?? 128), interrupted: exitCode == nil)
            }
        }
        token = view.observeOscEvents(codes: [6973, 6974]) { [weak self] event in
            let value = String(decoding: event.payload, as: UTF8.self)
            DispatchQueue.main.async {
                if event.code == 6973 { self?.receive(value) } else { self?.receiveCommandEvent(value) }
            }
        }
        view.setProcessOutputHandler { [weak self] in
            DispatchQueue.main.async {
                self?.view.clearLink()
                self?.onOutput?()
            }
        }
    }

    func start(clean: Bool = false, directory: URL? = nil) {
        guard !hasStarted || ended != nil else { return }
        hasStarted = true
        self.clean = clean
        sessionID = UUID()
        ended = nil
        notice = nil
        cwd = nil
        self.directory = "~"
        epoch = 0
        historyRequest = nil
        commandSequence = 0
        activeCommand = nil
        commandRunning = false
        lastResult = nil
        view.cancelPendingClick()
        view.folders = PromptFolders()
        ready = false
        let workingDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        bridge = nil
        do {
            let session = try ShellBridge()
            bridge = session
            let environment = session.environment(
                clean: clean, styled: !UserDefaults.standard.bool(forKey: "originalPrompt"))
            let defaultDirectory = clean ? session.folder.resolvingSymlinksInPath().path : workingDirectory
            view.startProcess(
                executable: "/bin/zsh", args: ["-il"], environment: environment,
                currentDirectory: directory?.path ?? defaultDirectory)
        } catch {
            notice = "Shell integration unavailable. You can still copy commands."
            if clean {
                ended = "Couldn’t set up clean zsh"
            } else {
                view.startProcess(
                    executable: "/bin/zsh", args: ["-il"], currentDirectory: directory?.path ?? workingDirectory
                )
            }
        }
        focus()
    }

    func stop() {
        guard hasStarted else { return }
        hasStarted = false
        activeCommand = nil
        commandRunning = false
        view.cancelPendingClick()
        view.setProcessOutputHandler(nil)
        view.updateUiClosed()
        view.terminate()
        bridge = nil
    }

    func focus() { view.window?.makeFirstResponder(view) }

    private func finish(_ success: Bool) {
        let result = pending
        pending = nil
        result?(success)
    }

    private func receiveCommandEvent(_ value: String) {
        guard ended == nil, let token = bridge?.token, let event = CommandEvent(value, token: token) else {
            return
        }
        switch event {
        case .start(let sequence):
            guard sequence > commandSequence else { return }
            commandSequence = sequence
            activeCommand = (sequence, UUID(), ProcessInfo.processInfo.systemUptime)
            commandRunning = true
        case .finish(let sequence, let duration, let status, let interrupted):
            guard sequence == activeCommand?.sequence else { return }
            completeCommand(duration: duration, status: status, interrupted: interrupted)
        }
    }

    private func completeCommand(duration: TimeInterval, status: Int, interrupted: Bool) {
        guard let activeCommand else { return }
        self.activeCommand = nil
        commandRunning = false
        let result = CommandResult(
            id: activeCommand.id, duration: duration, status: status, interrupted: interrupted)
        lastResult = result
        onResult?(result)
    }

    private func receive(_ value: String) {
        let field = value.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard field.count == 4, String(field[0]) == bridge?.token, let next = Int(field[1]),
            next > epoch, ended == nil
        else { return }
        epoch = next
        let isReady = field[2] == "ready"
        if isReady, let path = Self.promptPath(field[3]) {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            if cwd != folder {
                cwd = folder
                directory = (path as NSString).abbreviatingWithTildeInPath
            }
            if let snap = view.terminalContentSnapshot(region: .rows(0..<0)) {
                view.folders.note(folder, row: snap.cursorRow, columns: snap.dimensions.cols)
            }
            notice = nil
        }
        ready = isReady
        if pending != nil { finish(field[2] == "accepted") }
    }

    static func promptPath(_ encoded: Substring) -> String? {
        let bytes = Array(encoded.utf8)
        guard bytes.count.isMultiple(of: 2) else { return nil }
        var path: [UInt8] = []
        path.reserveCapacity(bytes.count / 2)
        for i in stride(from: 0, to: bytes.count, by: 2) {
            guard let byte = UInt8(String(decoding: bytes[i...i + 1], as: UTF8.self), radix: 16),
                byte != 0
            else { return nil }
            path.append(byte)
        }
        guard path.first == 47 else { return nil }
        return String(bytes: path, encoding: .utf8)
    }

    func apply(_ command: String, run: Bool, completion: @escaping (Bool) -> Void) {
        guard historyRequest == nil, canRequestAtPrompt,
            bridge?.queue(command, epoch: epoch, run: run) == true
        else {
            completion(false)
            return
        }
        let issued = epoch
        pending = completion
        ready = false
        focus()
        view.scroll(toPosition: 1)
        view.send(txt: Self.requestKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.epoch == issued, self.pending != nil else { return }
            self.finish(false)
            self.notice = "No reply from zsh. Check the terminal before trying again."
        }
    }

    func changeDirectory(to url: URL) {
        guard let command = ShellBridge.directoryCommand(for: url) else { return }
        guard Suggestion.valid(command) else {
            notice = "That folder path is too long for the shell bridge."
            return
        }
        apply(command, run: true) { [weak self] accepted in
            if !accepted { self?.notice = "Use an empty zsh prompt to change folders." }
        }
    }

    func searchHistory(_ query: String) async -> [String] {
        let session = sessionID
        while historyRequest != nil, !Task.isCancelled, sessionID == session, ended == nil {
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return [] }
        }
        guard !Task.isCancelled, sessionID == session, canRequestAtPrompt,
            !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let bridge, let request = HistoryRequest(folder: bridge.folder),
            bridge.queueHistory(request, epoch: epoch)
        else { return [] }
        historyRequest = request.id
        defer { if historyRequest == request.id { historyRequest = nil } }
        view.send(txt: Self.requestKey)
        let matches = await request.matches(query)
        return Task.isCancelled || session != sessionID || !hasStarted || ended != nil ? [] : matches
    }

    private var canRequestAtPrompt: Bool {
        hasStarted && ended == nil && ready && pending == nil && view.process.running
            && tcgetpgrp(view.process.childfd) == view.process.shellPid
            && view.terminalInputStateSnapshot()?.isAlternateBuffer == false
    }

    func excerpt() -> String {
        guard let shot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 50)) else {
            return ""
        }
        var lines = shot.rows.suffix(max(60, shot.dimensions.rows + 50)).map { $0.text }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return String(lines.suffix(45).joined(separator: "\n").suffix(5000))
    }
}
