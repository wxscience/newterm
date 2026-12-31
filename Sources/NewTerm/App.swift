import Combine
import Darwin
import SwiftUI

@main
struct NewTermApp: App {
    init() {
        Fonts.register()
        UserDefaults.standard.register(defaults: [
            CommandCompletionAlerts.enabledKey: true,
            CommandCompletionAlerts.thresholdKey: CommandCompletionAlerts.defaultThreshold,
        ])
        CommandCompletionAlerts.shared.onOpen = { pane, session in
            NotificationCenter.default.post(
                name: .revealCommand, object: nil, userInfo: ["pane": pane, "session": session])
        }
        #if !NEWTERM_SMOKE
            CommandCompletionAlerts.shared.start()
        #endif
        NSWindow.allowsAutomaticWindowTabbing = false
        #if NEWTERM_SMOKE
            UserDefaults.standard.set("Overdrive", forKey: "theme")
        #endif
    }

    var body: some Scene {
        WindowGroup("NewTerm") {
            Workspace()
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1130, height: 690)
        .commands {
            CommandMenu("Terminal") {
                Button("New Terminal Tab") { notify(.newTab) }.keyboardShortcut("t")
                Button("Split or Switch Pane") { notify(.split) }.keyboardShortcut("d")
                Button("Close Active Pane") { notify(.closePane) }.keyboardShortcut(
                    "w", modifiers: [.command, .shift])
                Button("Previous Tab") { notify(.previousTab) }.keyboardShortcut(
                    "[", modifiers: [.command, .shift])
                Button("Next Tab") { notify(.nextTab) }.keyboardShortcut("]", modifiers: [.command, .shift])
                Divider()
                Button("Command Palette…") { notify(.showPalette) }.keyboardShortcut("p")
                Button("Show \(Providers.current.displayName)") { notify(.showAssistant) }.keyboardShortcut("1")
                Button("Toggle \(Providers.current.displayName)") { notify(.toggleChat) }.keyboardShortcut("k")
                Button("Show Files") { notify(.showFiles) }.keyboardShortcut("2")
                Button("Show Preview") { notify(.showPreview) }.keyboardShortcut("3")
                Button("Show Git") { notify(.showGit) }.keyboardShortcut("4")
                Button("Open File…") { notify(.openMarkdown) }.keyboardShortcut("o")
                Button("Focus Terminal") { notify(.focusShell) }.keyboardShortcut("l")
                Divider()
                Button("Bigger Text") { notify(.bigger) }.keyboardShortcut("=")
                Button("Smaller Text") { notify(.smaller) }.keyboardShortcut("-")
                Button("Actual Size") { notify(.originalSize) }.keyboardShortcut("0")
                Divider()
                Toggle(
                    "Use Original zsh Prompt in New Shells",
                    isOn: UserDefaults.standard.binding("originalPrompt"))
            }
        }
    }
    func notify(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: NSApp.keyWindow)
    }
}

extension UserDefaults {
    func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { self.bool(forKey: key) }, set: { self.set($0, forKey: key) })
    }
}
extension Notification.Name {
    static let newTab = Notification.Name("NewTerm.tab.add")
    static let split = Notification.Name("NewTerm.split")
    static let closePane = Notification.Name("NewTerm.pane.close")
    static let previousTab = Notification.Name("NewTerm.tab.back")
    static let nextTab = Notification.Name("NewTerm.tab.forward")
    static let toggleChat = Notification.Name("NewTerm.toggleChat")
    static let showPalette = Notification.Name("NewTerm.palette")
    static let showGit = Notification.Name("NewTerm.git")
    static let showAssistant = Notification.Name("NewTerm.assistant")
    static let showFiles = Notification.Name("NewTerm.showFiles")
    static let showPreview = Notification.Name("NewTerm.showPreview")
    static let openMarkdown = Notification.Name("NewTerm.openMarkdown")
    static let focusShell = Notification.Name("NewTerm.focusShell")
    static let bigger = Notification.Name("NewTerm.bigger")
    static let smaller = Notification.Name("NewTerm.smaller")
    static let originalSize = Notification.Name("NewTerm.originalSize")
}

struct TerminalSurface: NSViewRepresentable {
    let shell: Shell
    var p: Palette
    let family: String
    let size: Double

    class Coordinator { var style = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> ConsoleView {
        shell.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        shell.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return shell.view
    }
    func updateNSView(_ v: ConsoleView, context: Context) {
        let style = "\(p.visualID)-\(family)-\(size)"
        if context.coordinator.style != style {
            context.coordinator.style = style
            p.apply(to: v, family: family, size: size)
            v.syncColumns()
        }
    }
}

struct Workspace: View {
    @StateObject private var sessions = WindowSessions()
    @State private var mounted = false
    var body: some View {
        let pane = sessions.active
        WorkspaceLayout(sessions: sessions, pane: pane, shell: pane.shell)
            .onAppear {
                guard !mounted else { return }
                mounted = true
                DispatchQueue.main.async {
                    let window = pane.shell.view.window
                    sessions.window = window
                    window?.isOpaque = false
                    window?.backgroundColor = .clear
                    window?.title = "NewTerm"
                    #if NEWTERM_SMOKE
                        Smoke.run(
                            shell: pane.shell, chat: pane.chat, preview: pane.preview,
                            tab: { pane.tab }, select: pane.show, sessions: sessions)
                    #endif
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .revealCommand)) { message in
                if let pane = message.userInfo?["pane"] as? UUID,
                    let session = message.userInfo?["session"] as? UUID
                {
                    sessions.returnTo(paneID: pane, sessionID: session)
                }
            }
            .onDisappear { sessions.stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
                _ in
                sessions.stop()
            }
    }
}

struct TerminalPanel: View {
    let pane: Pane
    @ObservedObject var shell: Shell
    let p: Palette
    let family: String
    let size: Double
    let artwork: Bool
    let split: Bool
    let selected: Bool
    let activate: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if split {
                let header = p.foregrounds(on: selected ? p.bar : p.panel)
                HStack(spacing: 8) {
                    Circle().fill(selected ? header.key.tint : p.edge.tint).frame(width: 6, height: 6)
                    Text(shell.directory)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(selected ? header.ink.tint : header.muted.tint)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 11)).frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain).foregroundStyle(header.muted.tint)
                    .help("Close this pane").accessibilityLabel("Close this pane")
                }
                .padding(.horizontal, 11).frame(height: 27)
                .background(selected ? p.bar.tint : p.panel.tint)
                .contentShape(Rectangle()).onTapGesture(perform: activate)
            }
            ZStack(alignment: .bottom) {
                TerminalBackdrop(shell: shell, p: p, artwork: artwork, inset: split ? 11 : 18)
                TerminalSurface(shell: shell, p: p, family: family, size: size)
                    .padding(.leading, split ? 11 : 18).padding(.trailing, 5).padding(.vertical, 15)
                if let ended = shell.ended {
                    HStack {
                        Text(ended).foregroundStyle(p.muted.tint)
                        Button("Restart shell", action: pane.restart)
                    }.padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding()
                } else if let notice = shell.notice {
                    Text(notice).foregroundStyle(p.foregrounds(on: p.bar).ink.tint).padding(8).background(
                        p.bar.tint, in: Capsule()
                    ).padding()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .onAppear { DispatchQueue.main.async { pane.launch() } }
    }
}

struct WorkspaceLayout: View {
    @ObservedObject var sessions: WindowSessions
    @ObservedObject var pane: Pane
    @ObservedObject var shell: Shell
    @State private var paletteTarget: Pane?
    @State private var afterPalette: (() -> Void)?
    @State private var closing: [Pane] = []
    @State private var confirmClose = false
    private var visible: Bool { pane.visible }
    private var tab: SidebarTab { pane.tab }
    private var chat: ChatSession { pane.chat }
    private var preview: MarkdownPreview { pane.preview }
    @State private var fontPanel = false
    @AppStorage("theme") private var theme = "Overdrive"
    @AppStorage("textSize") private var size: Double = 15
    @AppStorage("typeface") private var typeface = ""
    @AppStorage("artwork") private var artwork = true
    @FocusState private var writing: Bool
    @ObservedObject private var appearance = AppearanceSettings.shared
    private var p: Palette { Palette.named(theme, appearance: appearance) }
    private var family: String { typeface.isEmpty ? p.family : typeface }

    var body: some View {
        VStack(spacing: 0) {
            titlebar
            LinearGradient(
                colors: [p.key.tint, p.beam.tint, p.accent.tint, p.key.tint],
                startPoint: .leading, endPoint: .trailing
            )
            .opacity(theme == "Blackout" ? 0.25 : 0.88).frame(height: 2)
            TerminalTabs(
                tabs: sessions.tabs, selected: sessions.current.id, p: p,
                select: sessions.selectTab, close: requestCloseTab, add: sessions.newTab, split: sessions.split)
            GeometryReader { box in
                HStack(spacing: 0) {
                    shells.id(sessions.current.id)
                    if visible {
                        p.edge.tint.frame(width: 1)
                        sidebar.id(pane.id)
                            .frame(width: max(316, min(510, box.size.width * 0.345)))
                    }
                }
            }
            p.edge.tint.frame(height: 1)
            footer
        }
        .background(Color.clear)
        .foregroundStyle(p.foregrounds(on: p.panel).ink.tint)
        .tint(p.key.tint)
        .ignoresSafeArea()
        .frame(minWidth: 840, minHeight: 505)
        .alert("Close this terminal?", isPresented: $confirmClose) {
            Button("Cancel", role: .cancel) { closing.removeAll() }
            Button("Close", role: .destructive) { closeNow(closing) }
        } message: {
            Text("Closing ends the shell and discards its conversation and unsent input.")
        }
        .onChange(of: pane.id) { paletteTarget = nil }
        .sheet(
            item: $paletteTarget,
            onDismiss: {
                // Wait for the sheet to go away before showing a picker or focusing a pane.
                let action = afterPalette
                afterPalette = nil
                action?()
            }
        ) { target in
            let tabNumber = (sessions.tabs.firstIndex { $0 === sessions.current } ?? 0) + 1
            let paneNumber = (sessions.current.panes.firstIndex { $0 === target } ?? 0) + 1
            CommandPalette(
                shell: target.shell, location: "Tab \(tabNumber) · Pane \(paneNumber)",
                p: p.foregrounds(on: p.panel), actions: paletteActions(for: target)
            ) { file in
                guard sessions.active === target else { return }
                target.open(file)
            }
            .preferredColorScheme(.dark)
        }
        .onReceive(Self.shortcuts, perform: shortcut)
    }

    private func paletteActions(for target: Pane) -> [CommandPaletteAction] {
        func action(
            _ id: String, _ title: String, _ detail: String, _ icon: String,
            _ block: @escaping () -> Void
        ) -> CommandPaletteAction {
            CommandPaletteAction(id: id, title: title, detail: detail, icon: icon) {
                afterPalette = {
                    guard sessions.active === target, !target.closed else { return }
                    block()
                }
            }
        }
        return [
            action("tab", "New terminal tab", "⌘T", "plus", sessions.newTab),
            action(
                "split", sessions.current.panes.count == 2 ? "Switch pane" : "Split terminal", "⌘D",
                "rectangle.split.2x1", sessions.split),
            action("assistant", "Ask \(chat.name)", "⌘1", "bubble.left") { select(.assistant) },
            action("files", "Browse files", "⌘2", "folder") { select(.files) },
            action("preview", "Show preview", "⌘3", "doc.richtext") { select(.preview) },
            action("git", "Git changes and diffs", "⌘4", "arrow.triangle.branch") { select(.git) },
            action("open", "Open file…", "⌘O", "doc", choose),
            action("next", "Next tab", "⇧⌘]", "chevron.right") { sessions.advance(1) },
            action("previous", "Previous tab", "⇧⌘[", "chevron.left") { sessions.advance(-1) },
            action("settings", "Appearance settings", "Themes, fonts and system stats", "slider.horizontal.3") {
                fontPanel = true
            },
            action("focus", "Focus terminal", "⌘L", "terminal", focus),
        ]
            + Palette.all.map { preset in
                action("theme-" + preset.id, "Use " + preset.id, "Theme", "paintpalette") { theme = preset.id }
            }
    }

    private static let shortcuts = Publishers.MergeMany(
        [
            .newTab, .split, .previousTab, .nextTab, .closePane, .toggleChat,
            .showPalette, .showAssistant, .showGit, .showFiles, .showPreview, .openMarkdown, .focusShell,
            .bigger,
            .smaller, .originalSize,
        ].map { (name: Notification.Name) in NotificationCenter.default.publisher(for: name) })

    private func shortcut(_ event: Notification) {
        guard relevant(event) else { return }
        switch event.name {
        case .newTab: sessions.newTab()
        case .split: sessions.split()
        case .previousTab: sessions.advance(-1)
        case .nextTab: sessions.advance(1)
        case .closePane: requestClose([pane])
        case .toggleChat: toggle()
        case .showPalette: paletteTarget = pane
        case .showAssistant: select(.assistant)
        case .showGit: select(.git)
        case .showFiles: select(.files)
        case .showPreview: select(.preview)
        case .openMarkdown: choose()
        case .focusShell: focus()
        case .bigger: size = min(size + 1, 28)
        case .smaller: size = max(size - 1, 10)
        case .originalSize: size = 15
        default: break
        }
    }

    private func panel(_ item: Pane) -> some View {
        TerminalPanel(
            pane: item, shell: item.shell, p: p, family: family, size: size, artwork: artwork,
            split: sessions.current.panes.count == 2, selected: pane === item,
            activate: { sessions.selectPane(item) }, close: { requestClose([item]) }
        )
        .id(item.id)
    }

    @ViewBuilder private var shells: some View {
        let panes = sessions.current.panes
        if panes.count == 2 {
            DualPane {
                panel(panes[0])
            } right: {
                panel(panes[1])
            }
        } else {
            panel(panes[0])
        }
    }

    private func requestCloseTab(_ id: UUID) {
        if let tab = sessions.tabs.first(where: { $0.id == id }) { requestClose(tab.panes) }
    }
    private func requestClose(_ targets: [Pane]) {
        if targets.contains(where: {
            (!$0.shell.ready && $0.shell.ended == nil) || $0.chat.working || !$0.chat.draft.isEmpty
                || !$0.chat.messages.isEmpty
        }) {
            closing = targets
            confirmClose = true
        } else {
            closeNow(targets)
        }
    }
    private func closeNow(_ targets: [Pane]) {
        if targets.count == 1, let target = targets.first {
            sessions.closePane(target)
        } else if let target = targets.first,
            let tab = sessions.tabs.first(where: { $0.panes.first === target })
        {
            sessions.closeTab(tab.id)
        }
        closing.removeAll()
    }
    private func relevant(_ n: Notification) -> Bool {
        guard let window = n.object as? NSWindow else { return false }
        return window === sessions.window
    }
    private func focus() {
        writing = false
        shell.focus()
    }
    private func toggle() {
        if visible && tab == .assistant { hide() } else { select(.assistant) }
    }
    private func hide() {
        pane.visible = false
        focus()
    }
    private func select(_ selection: SidebarTab) {
        pane.show(selection)
        if selection == .assistant {
            DispatchQueue.main.async {
                if sessions.active === pane && visible && tab == .assistant { writing = true }
            }
        } else {
            focus()
        }
    }
    private func choose() { pane.choose() }

    private var sidebar: some View {
        let p = self.p.foregrounds(on: self.p.panel)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(SidebarTab.allCases, id: \.self) { item in
                    Button {
                        select(item)
                    } label: {
                        HStack(spacing: 6) {
                            Text(item == .assistant ? chat.name : item.rawValue).font(
                                .system(size: 13, weight: .semibold)
                            ).fixedSize()
                        }
                        .foregroundStyle(tab == item ? p.key.tint : p.muted.tint)
                        .frame(height: 45)
                        .overlay(alignment: .bottom) {
                            if tab == item { p.key.tint.frame(height: 2) }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if tab == .assistant {
                    Button {
                        chat.reset()
                        writing = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }.help("New conversation").accessibilityLabel("New conversation")
                } else if tab == .preview {
                    Button {
                        choose()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Open File (⌘O)").accessibilityLabel("Open File")
                }
                Button(action: hide) { Image(systemName: "sidebar.right") }
                    .help("Hide sidebar").accessibilityLabel("Hide sidebar")
            }
            .foregroundStyle(p.muted.tint).buttonStyle(.plain).font(.system(size: 15))
            .padding(.horizontal, 14)
            p.edge.tint.frame(height: 1)
            if tab == .assistant {
                ChatSidebar(chat: chat, shell: shell, p: p, writing: $writing)
            } else if tab == .files {
                FilesSidebar(browser: pane.browser, shell: shell, p: p, open: pane.open)
                    .onChange(of: shell.cwd, initial: true) { pane.browser.follow(shell.cwd) }
                    .onChange(of: shell.lastResult?.id) { pane.browser.refresh() }
            } else if tab == .git {
                GitSidebar(dashboard: pane.git, p: p)
                    .onChange(of: shell.cwd, initial: true) { pane.git.follow(shell.cwd) }
                    .onChange(of: shell.lastResult?.id) { pane.git.refresh() }
            } else {
                PreviewSidebar(preview: preview, renderer: MarkdownRenderer(p: p, family: family, size: size)) {
                    choose()
                }
            }
        }.background(p.panel.tint)
    }

    private var titlebar: some View {
        let p = self.p.foregrounds(on: self.p.bar)
        return HStack(spacing: 12) {
            Image(systemName: "chevron.right.2").font(.system(size: 15, weight: .bold))
                .foregroundStyle(p.key.tint).shadow(color: p.key.tint.opacity(0.4 * p.glow), radius: 4)
            Text("NEWTERM").foregroundStyle(p.ink.tint).font(Fonts.title(14)).tracking(1.3).fixedSize()
            Text(shell.directory).font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(p.muted.tint)
            Text("—  zsh").font(.system(size: 12)).foregroundStyle(p.muted.tint)
            Spacer()
            Button {
                paletteTarget = pane
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("⌘P").font(.system(size: 11))
                }.foregroundStyle(p.muted.tint)
            }.buttonStyle(.plain).help("Command palette (⌘P)").accessibilityLabel("Command palette")
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: "sidebar.right")
                    Text(chat.name).fontWeight(.medium)
                    Text("⌘K").font(.system(size: 11)).foregroundStyle(p.muted.tint)
                }.foregroundStyle(visible && tab == .assistant ? p.key.tint : p.ink.tint)
            }.buttonStyle(.plain).help("Show or hide \(chat.name) (⌘K)")
        }
        .padding(.leading, 88).padding(.trailing, 18).frame(height: 49)
        .background(
            LinearGradient(
                colors: p.customColors ? [p.bar.tint, p.bar.tint] : [p.panel.tint, p.base.tint, p.bar.tint],
                startPoint: .leading, endPoint: .trailing))
    }

    private var footer: some View {
        StatusBar(
            pane: pane, shell: shell, p: p.foregrounds(on: p.bar), family: family, theme: $theme,
            typeface: $typeface, size: $size, artwork: $artwork, open: $fontPanel)
    }
}

struct TerminalBackdrop: View {
    @ObservedObject var shell: Shell
    let p: Palette
    let artwork: Bool
    let inset: Double
    @State private var fade = false
    @State private var caret = CGRect.zero
    @State private var scheduled = false
    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .bottomTrailing) {
                p.base.tint.opacity(p.opacity)
                if p.skyline > 0 {
                    RadialGradient(
                        colors: [p.beam.tint.opacity(0.13 * p.glow), .clear],
                        center: .topLeading, startRadius: 1, endRadius: 420)
                    if artwork {
                        Skyline(
                            p: p, running: shell.commandRunning,
                            exitStatus: shell.lastResult?.interrupted == true ? nil : shell.lastResult?.status
                        ).frame(width: min(420, box.size.width * 0.51))
                            .opacity(fade ? 0.10 : 1)
                    }
                    if !caret.isEmpty && p.id != "Blackout" {
                        Ellipse().fill(p.key.tint.opacity(0.55 * p.glow)).blur(radius: 7)
                            .frame(width: caret.width + 7, height: caret.height + 2)
                            .position(x: inset + caret.midX, y: box.size.height - 15 - caret.midY)
                    }
                }
            }
            .onChange(of: box.size) { schedule() }
        }
        .allowsHitTesting(false)
        .onAppear {
            shell.onOutput = { schedule() }
            schedule()
        }
        .onDisappear { shell.onOutput = nil }
        .onChange(of: p.visualID) { schedule() }
    }
    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            scheduled = false
            let view = shell.view
            let snap = view.terminalStateSnapshot()
            let rows = snap.visibleRows.suffix(
                max(3, Int(min(300, view.bounds.width * 0.36) / max(1, view.caretFrame.height))))
            fade = rows.contains { row in
                row.text.unicodeScalars.count > snap.dimensions.cols / 2
                    || row.cellWidths.prefix(row.text.count).reduce(0) { $0 + Int($1) } > snap.dimensions.cols
                        / 2
            }
            caret = view.scrollPosition > 0.98 || !view.canScroll ? view.caretFrame : .zero
        }
    }
}
