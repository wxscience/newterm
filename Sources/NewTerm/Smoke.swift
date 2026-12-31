#if NEWTERM_SMOKE
    import AppKit
    import UserNotifications

    /// Compiled only for Scripts/check-app.sh. Runs a disposable shell, never
    /// sends an API request, and renders this app's own test window for review.
    @MainActor
    enum Smoke {
        static func check(_ ok: Bool, _ text: String) {
            if !ok {
                print("FAIL: \(text)")
                exit(1)
            }
            print("PASS: \(text)")
        }

        static func wait(_ test: () -> Bool) async -> Bool {
            for _ in 0..<100 {
                if test() { return true }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            return false
        }

        static func capture(_ shell: Shell, name: String) {
            guard let v = shell.view.window?.contentView, let layer = v.layer,
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width),
                    pixelsHigh: Int(v.bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                ),
                let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext
            else { return }
            print(
                name, "active", NSApp.isActive, "cursor", shell.view.caretFrame, "opacity",
                shell.view.backgroundOpacity,
                "lines", shell.view.terminalStateSnapshot().visibleRows.filter { !$0.text.isEmpty }.count)
            context.translateBy(x: 0, y: v.bounds.height)
            context.scaleBy(x: 1, y: -1)
            v.displayIfNeeded()
            // Render the separate transparent native backing store the same way
            // the window server composites it. SwiftTerm clears its own context.
            if let terminal = shell.view.layer,
                let buffer = shell.view.bitmapImageRepForCachingDisplay(in: shell.view.bounds)
            {
                let frame = shell.view.convert(shell.view.bounds, to: v)
                shell.view.cacheDisplay(in: shell.view.bounds, to: buffer)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                terminal.isHidden = true
                layer.render(in: context)
                terminal.isHidden = false
                context.translateBy(x: frame.minX, y: frame.maxY)
                context.scaleBy(x: 1, y: -1)
                if let image = buffer.cgImage {
                    context.draw(image, in: CGRect(origin: .zero, size: frame.size))
                }
                CATransaction.commit()
            }
            let file = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
                ".build/\(name).png")
            try? bitmap.representation(using: .png, properties: [:])?.write(to: file)
        }
        static func markdown(
            shell: Shell, chat: ChatSession, preview: MarkdownPreview, tab: @escaping () -> SidebarTab,
            select: (SidebarTab) -> Void
        ) async throws {
            let root = shell.bridge!.folder.resolvingSymlinksInPath()
            let other = root.appendingPathComponent("docs", isDirectory: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
            let file = root.appendingPathComponent("README.md")
            let sample = """
                # NewTerm

                A native **Swift terminal** for macOS with a built-in [Codex](https://openai.com) sidebar.

                ## Getting started

                1. Choose a theme in the status bar.
                2. Run \u{60}ls\u{60} and click a Markdown file.

                ~~~sh
                cd ~/Projects/Comet
                ./Scripts/package.sh
                ~~~

                > The preview refreshes on save.

                ## Shortcuts

                | Shortcut | Action |
                | --- | --- |
                | ⌘K | Return to Codex |
                | ⌘L | Focus the terminal |

                """
            let long = sample + "\n" + (1...45).map { "Section \($0) of the installation guide.\n\n" }.joined()
            try long.write(to: file, atomically: true, encoding: .utf8)
            try "Wrong file".write(
                to: other.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            let view = shell.view
            let width = view.bounds.width
            chat.draft = "Keep this draft"
            NotificationCenter.default.post(name: .toggleChat, object: view.window)
            check(await wait { view.bounds.width > width }, "hide sidebar for Markdown click")
            view.send(txt: "ls -1\r")
            check(await wait { shell.excerpt().contains("README.md") && shell.ready }, "filename in zsh output")
            try await Task.sleep(for: .milliseconds(140))
            func pointer(_ kind: NSEvent.EventType, _ col: Int, count: Int = 1) -> NSEvent {
                let row = view.terminalContentSnapshot(region: .viewport)!.rows.lastIndex {
                    $0.text == "README.md"
                }!
                let cell = view.caretFrame.size
                let local = CGPoint(
                    x: (Double(col) + 0.5) * cell.width,
                    y: view.bounds.height - (Double(row) + 0.5) * cell.height)
                return NSEvent.mouseEvent(
                    with: kind, location: view.convert(local, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window!.windowNumber,
                    context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            }
            func click(_ count: Int = 1) {
                view.mouseDown(with: pointer(.leftMouseDown, 2, count: count))
                view.mouseUp(with: pointer(.leftMouseUp, 2, count: count))
            }
            view.mouseDown(with: pointer(.leftMouseDown, 1))
            view.mouseDragged(with: pointer(.leftMouseDragged, 6))
            view.mouseUp(with: pointer(.leftMouseUp, 6))
            check(!(view.getSelection() ?? "").isEmpty, "drag selects filename")
            click()
            click(2)
            try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
            check(
                preview.url == nil && !(view.getSelection() ?? "").isEmpty,
                "double click selects without opening")
            view.send(txt: "cd docs\r")
            check(
                await wait { shell.directory.hasSuffix("docs") && shell.ready }, "change to a different folder")
            view.showLink(at: pointer(.mouseMoved, 2))
            check(
                view.layer?.sublayers?.contains(where: {
                    $0.frame.height == 1 && $0.frame.width == view.caretFrame.width * 9
                }) == true,
                "hover underlines all nine filename cells")
            click()
            let loaded = await wait {
                tab() == .preview && preview.document?.source == long && view.bounds.width == width
            }
            if !loaded {
                print(
                    "Preview", preview.url as Any, preview.problem as Any, "cwd", view.folders, "sheet",
                    view.window?.attachedSheet as Any)
            }
            check(loaded, "single click in older ls output opens original file and reveals sidebar")
            try await Task.sleep(for: .milliseconds(350))
            capture(shell, name: "markdown")
            let reader = preview.reader
            check(
                reader.window === view.window && view.process.running,
                "shell and preview share a live workspace")
            check(!shell.excerpt().contains("installation guide"), "preview stays out of terminal context")
            reader.contentView.scroll(to: CGPoint(x: 0, y: 850))
            let position = reader.contentView.bounds.minY
            let block = reader.topBlock!
            check(position > 700, "scroll in document")
            let updated = "## Added above\n\nThe file changed.\n\n" + long
            try updated.write(to: file, atomically: true, encoding: .utf8)
            check(
                await wait { preview.document?.source == updated && reader.topBlock == block + 2 },
                "atomic save preserves passage")
            let moved = reader.contentView.bounds.minY
            check(moved > position, "restore pixel offset after insert")
            try long.write(to: file, atomically: false, encoding: .utf8)
            check(
                await wait {
                    preview.document?.source == long && abs(reader.contentView.bounds.minY - position) <= 1
                },
                "in-place save restores reading offset")
            NotificationCenter.default.post(name: .toggleChat, object: view.window)
            check(await wait { tab() == .assistant && reader.window == nil }, "Cmd-K goes back to Codex")
            try updated.write(to: file, atomically: true, encoding: .utf8)
            check(
                await wait {
                    preview.document?.source == updated && chat.draft == "Keep this draft"
                        && chat.messages.count == 2 && tab() == .assistant
                },
                "background save preserves chat, draft and tab")
            select(.preview)
            let reopened = await wait {
                reader.window != nil && reader.topBlock == block + 2
                    && abs(reader.contentView.bounds.minY - moved) <= 1
            }
            if !reopened {
                print(
                    "Reading position", reader.topBlock as Any, reader.contentView.bounds, "expected",
                    block + 2, moved, "frame", reader.documentView!.frame, reader.window as Any)
            }
            check(
                reopened,
                "reopening Preview restores the passage after a background edit")
            try FileManager.default.removeItem(at: file)
            check(
                await wait { preview.problem != nil && preview.document?.source == updated },
                "missing file keeps last good version")
            try long.write(to: file, atomically: true, encoding: .utf8)
            check(
                await wait { preview.problem == nil && preview.document?.source == long },
                "recreated file reopens")
            UserDefaults.standard.set("Ion Blue", forKey: "theme")
            check(
                await wait {
                    guard let storage = (reader.documentView as? NSTextView)?.textStorage,
                        let range = storage.string.range(of: "cd ~/Projects/Comet")
                    else { return false }
                    let index = NSRange(range, in: storage.string).location
                    let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
                    return font?.familyName == "JetBrains Mono" && reader.topBlock == block
                }, "theme updates code font and keeps reading position")
            UserDefaults.standard.set("Overdrive", forKey: "theme")
            check(await wait { view.font.familyName == "Azeret Mono" }, "return to default font")
            view.send(txt: "ls -1\r")
            check(
                await wait { shell.excerpt().components(separatedBy: "README.md").count == 3 && shell.ready },
                "new listing in second folder")
            let latest = view.terminalContentSnapshot(region: .viewport)!.rows.last { $0.text == "README.md" }!
            let folder = view.folders.folder(
                at: latest.absoluteRow, columns: view.terminalStateSnapshot().dimensions.cols)
            check(folder?.path == other.path, "new listing uses new folder")
            click()
            check(
                await wait { preview.document?.source == "Wrong file" && reader.contentView.bounds.minY == 0 },
                "second file reuses the tab and starts at the top")
            try updated.write(to: file, atomically: true, encoding: .utf8)
            try await Task.sleep(for: .milliseconds(300))
            check(preview.document?.source == "Wrong file", "old file changes leave new preview intact")
            select(.assistant)
            chat.draft = ""
        }

        static func checkSessions(_ sessions: WindowSessions) async {
            let first = sessions.active
            let firstTab = sessions.current
            let sessionID = first.shell.sessionID
            first.chat.draft = "private to first"
            first.show(.preview)
            sessions.split()
            let second = sessions.active
            check(
                await wait {
                    second !== first && second.shell.ready && first.shell.view.window != nil
                        && second.shell.view.window != nil && second.shell.view.bounds.width > 160
                }, "split displays two live terminal views")
            check(
                second.chat.draft.isEmpty && second.tab == .assistant && second.preview.url == nil,
                "new pane has its own sidebar")
            first.chat.messages.append(ChatMessage(user: false, text: "late reply"))
            check(
                second.chat.messages.isEmpty && sessions.active === second,
                "late reply leaves focus in second pane")
            first.shell.focus()
            check(
                await wait { sessions.active === first && first.preview.reader.window != nil },
                "focus switches panes and restores preview")
            second.shell.focus()
            check(await wait { sessions.active === second }, "keyboard focus follows the active shell")
            second.shell.view.send(txt: "echo only-in-second > second\r")
            check(
                await wait {
                    second.shell.ready
                        && FileManager.default.fileExists(
                            atPath:
                                second.shell.bridge!.folder.appendingPathComponent("second").path)
                }, "second shell accepts commands")
            check(
                !FileManager.default.fileExists(atPath: first.shell.cwd!.appendingPathComponent("second").path),
                "second shell command is isolated")
            let proposal = ChatMessage(
                user: false, text: "Create a marker", command: "echo submitted >> approved",
                shellSessionID: sessionID)
            first.chat.messages.append(proposal)
            let approvals = first.shell.cwd!.appendingPathComponent("approved")
            first.chat.applyProposal(proposal.id, in: second.shell.sessionID, action: .run) { _, _, _ in
                check(false, "proposal crossed into another shell")
            }
            sessions.selectPane(first)
            first.chat.applyProposal(proposal.id, in: sessionID, action: .run, send: first.shell.apply)
            sessions.selectPane(second)
            check(
                await wait { first.shell.ready && first.chat.messages.last?.proposal.run == .submitted },
                "approved suggestion confirmed while another pane is active")
            sessions.selectPane(first)
            first.chat.applyProposal(proposal.id, in: sessionID, action: .run) { _, _, _ in
                check(false, "approved command repeated after remount")
            }
            check(
                (try? String(contentsOf: approvals, encoding: .utf8)) == "submitted\n",
                "approved command ran once across pane changes")
            sessions.selectPane(second)
            first.shell.view.send(txt: "sleep 0.35; echo remained-alive > live\r")
            let output = first.shell.cwd!.appendingPathComponent("live")
            sessions.newTab()
            let third = sessions.active
            check(
                await wait {
                    third.shell.ready && first.shell.view.window == nil
                        && FileManager.default.fileExists(atPath: output.path)
                },
                "hidden tab keeps both shells running")
            check(
                first.shell.sessionID == sessionID && first.shell.view.process.running
                    && second.shell.view.process.running,
                "switching tabs preserves shell identity")
            sessions.selectTab(firstTab.id)
            check(
                await wait { first.shell.view.window != nil && sessions.active === second },
                "tab remembers selected split")
            check(
                !sessions.returnTo(paneID: first.id, sessionID: UUID()) && sessions.active === second,
                "stale notification cannot target a restarted shell")
            let alerts = CommandCompletionAlerts.shared
            var notices = [UNNotificationRequest]()
            alerts.testDelivery = { notices.append($0) }
            defer { alerts.testDelivery = nil }
            func finish(_ pane: Pane, status: Int) {
                alerts.completed(
                    paneID: pane.id, sessionID: pane.shell.sessionID, elapsed: 45,
                    status: status, isAway: sessions.active !== pane, enabled: true, threshold: 30,
                    tabNumber: 1, paneNumber: 1)
            }
            finish(second, status: 0)
            check(notices.isEmpty, "returning before completion suppresses the alert")
            finish(first, status: 1)
            check(
                notices.count == 1 && notices[0].content.title.contains("failed")
                    && notices[0].content.userInfo.isEmpty,
                "one private failure alert sent to the test sink when away")
            alerts.open(requestID: notices[0].identifier)
            check(
                await wait { sessions.active === first },
                "clicking a failure alert restores the originating pane")
            finish(second, status: 0)
            check(
                notices.count == 2 && notices[1].content.title.contains("completed"),
                "one success alert when working in another pane")
            alerts.open(requestID: notices[1].identifier)
            check(await wait { sessions.active === second }, "success alert returns to the second pane")
            alerts.open(requestID: notices[0].identifier)
            check(sessions.active === second, "a consumed notification cannot route again")
            sessions.selectPane(first)
            check(
                await wait {
                    first.chat.draft == "private to first" && first.tab == .preview
                        && first.preview.reader.window != nil
                },
                "tab restores pane draft and preview")
            sessions.closeTab(sessions.tabs.last!.id)
            check(
                third.closed && sessions.tabs.count == 1 && !first.closed,
                "closing a hidden tab affects only that tab")
            finish(second, status: 1)
            sessions.closePane(second)
            alerts.open(requestID: notices.last!.identifier)
            check(sessions.active === first, "closing the originating pane invalidates its pending alert")
            check(
                !sessions.returnTo(paneID: second.id, sessionID: second.shell.sessionID),
                "closed pane ignores old notifications")
            check(
                await wait {
                    second.closed && !first.closed && sessions.current.panes.count == 1
                        && first.shell.view.bounds.width > 480
                },
                "close split and restore full width")
            first.chat.draft = ""
        }

        static func checkFiles(_ sessions: WindowSessions) async throws {
            let pane = sessions.active
            let shell = pane.shell
            let view = shell.view
            let base = shell.cwd!
            let fm = FileManager.default
            let dir = base.appendingPathComponent("Sam's Files", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            let files = [
                (
                    "Example.swift",
                    "import SwiftUI\n\nstruct Example: View {\n    var body: some View {\n        Text(\"Hello\")\n    }\n}\n"
                ),
                ("Config.json", "{\"target\":\"NewTerm\",\"tabs\":[true, false],\"options\":{\"live\":true}}"),
                ("People.csv", "Name,City,Role\n\"West, Anna\",Tokyo,Developer\nAri,Chicago,Designer\n"),
            ]
            for (name, text) in files {
                try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            pane.show(.files)
            check(
                await wait { pane.browser.terminalFolder?.path == base.path && !pane.browser.loading },
                "Files follows original pane")
            pane.browser.browse(dir)
            check(
                await wait { pane.browser.entries.count == 3 && shell.cwd == base },
                "browsing leaves shell location alone")
            capture(shell, name: "files")
            view.send(txt: "half-typed")
            check(await wait { !shell.ready }, "half-typed command")
            shell.changeDirectory(to: dir)
            view.send(txt: "\u{15}")
            check(await wait { shell.ready && shell.cwd == base }, "folder change never queued over input")
            shell.changeDirectory(to: dir)
            check(
                await wait { shell.ready && shell.cwd?.path == dir.path && pane.browser.followsTerminal },
                "explicit folder change with quotes and spaces")
            view.send(txt: "ls -1\r")
            check(
                await wait { shell.ready && shell.excerpt().contains("Example.swift") },
                "listing includes source file")
            try await Task.sleep(for: .milliseconds(160))
            let row = view.terminalContentSnapshot(region: .viewport)!.rows.lastIndex {
                $0.text == "Example.swift"
            }!
            func pointer(_ kind: NSEvent.EventType, _ col: Int) -> NSEvent {
                let cell = view.caretFrame.size
                let local = CGPoint(
                    x: (Double(col) + 0.5) * cell.width,
                    y: view.bounds.height - (Double(row) + 0.5) * cell.height)
                return NSEvent.mouseEvent(
                    with: kind, location: view.convert(local, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window!.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: pointer(.leftMouseDown, 3))
            view.mouseUp(with: pointer(.leftMouseUp, 3))
            check(
                await wait {
                    pane.tab == .preview && pane.preview.asset != nil
                        && pane.preview.url?.lastPathComponent == "Example.swift"
                },
                "single click on source file in shell opens Preview")
            try await Task.sleep(for: .milliseconds(140))
            capture(shell, name: "source")
            view.mouseDown(with: pointer(.leftMouseDown, 0))
            view.mouseDragged(with: pointer(.leftMouseDragged, 6))
            view.mouseUp(with: pointer(.leftMouseUp, 6))
            let selection = view.getSelection() ?? ""
            let item = view.menu(for: pointer(.rightMouseDown, 3))?.item(withTitle: "Ask \(pane.chat.name)")
            check(!selection.isEmpty && item != nil, "terminal selection exposes Ask Codex")
            NSApp.sendAction(item!.action!, to: item!.target, from: item!)
            check(
                await wait { pane.tab == .assistant && pane.chat.attachmentForReview?.text == selection },
                "only highlighted terminal text enters review")
            pane.chat.cancelAttachmentReview()
            for (name, _) in files.dropFirst() {
                pane.open(dir.appendingPathComponent(name))
                check(await wait { pane.preview.asset != nil && pane.preview.problem == nil }, "read \(name)")
                try await Task.sleep(for: .milliseconds(180))
                capture(shell, name: name)
            }
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 60, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0)!
            let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
            ctx.setFillColor(NSColor.cyan.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
            let png = dir.appendingPathComponent("Sample.png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: png)
            pane.open(png)
            check(await wait { pane.preview.asset != nil && pane.preview.problem == nil }, "read image")
            try await Task.sleep(for: .milliseconds(140))
            let pdf = dir.appendingPathComponent("Sample.pdf")
            var page = CGRect(x: 0, y: 0, width: 340, height: 520)
            let pdfContext = CGContext(pdf as CFURL, mediaBox: &page, nil)!
            pdfContext.beginPDFPage(nil)
            pdfContext.fill(CGRect(x: 30, y: 40, width: 180, height: 120))
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            pane.open(pdf)
            check(await wait { pane.preview.asset != nil && pane.preview.problem == nil }, "read PDF")
            try await Task.sleep(for: .milliseconds(180))
            capture(shell, name: "pdf")
            pane.show(.assistant)
        }

        static func checkTools(_ sessions: WindowSessions) async throws {
            let pane = sessions.active
            let shell = pane.shell
            let tab = sessions.current
            guard let window = shell.view.window, let testRoot = shell.bridge?.folder,
                let folder = shell.cwd, shell.clean,
                folder.resolvingSymlinksInPath().path.hasPrefix(testRoot.resolvingSymlinksInPath().path + "/"),
                folder.lastPathComponent == "Sam's Files"
            else {
                check(false, "expected a disposable directory")
                return
            }
            NotificationCenter.default.post(name: .showGit, object: window)
            check(await wait { pane.tab == .git && pane.git.error != nil }, "Git explains a non-repository")
            let initial = shell.lastResult?.id
            shell.view.send(
                txt: "git init -q -b main && git add -- Example.swift && echo '// changed' >> Example.swift\r")
            check(
                await wait { shell.ready && shell.lastResult?.id != initial && shell.lastResult?.status == 0 },
                "initialize disposable Git repository")
            check(
                await wait { pane.git.repository?.branch == "main" },
                "Git automatically refreshes on command completion")
            let changes = pane.git.repository!.changes
            check(
                changes.contains { $0.path == "Example.swift" && $0.staged }
                    && changes.contains { $0.code == "?" }, "Git lists staged and untracked files")
            capture(shell, name: "git")
            guard let change = changes.first(where: { $0.path == "Example.swift" && !$0.staged }) else {
                check(false, "missing unstaged file")
                return
            }
            pane.git.choose(change)
            check(await wait { pane.git.diffLines?.contains("+// changed") == true }, "unstaged diff")
            try await Task.sleep(for: .milliseconds(150))
            capture(shell, name: "diff")

            let before = shell.excerpt()
            let count = pane.chat.messages.count
            let previous = shell.lastResult?.id
            let matches = await shell.searchHistory("git init")
            check(matches.contains { $0.contains("git init -q") }, "pane zsh history accessible")
            check(
                shell.excerpt() == before && pane.chat.messages.count == count
                    && shell.lastResult?.id == previous,
                "local search preserves transcript, chat and command state")
            let savedExample = SavedPaletteCommand(
                id: UUID(), name: "Disposable test", command: "echo unexpected >> accidental")
            UserDefaults.standard.register(defaults: [
                "savedPaletteCommands": try JSONEncoder().encode([savedExample])
            ])
            NotificationCenter.default.post(name: .showPalette, object: window)
            check(await wait { window.attachedSheet != nil }, "palette opens on active pane")
            if let sheet = window.attachedSheet {
                try await Task.sleep(for: .milliseconds(420))
                check(
                    sheet.frame.width <= window.frame.width && sheet.frame.height <= window.frame.height,
                    "palette fits the app window")
                func press(_ key: String, code: UInt16) {
                    if let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                        context: nil,
                        characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
                    {
                        sheet.sendEvent(event)
                    }
                }
                press("\r", code: 36)
                try await Task.sleep(for: .milliseconds(230))
                check(
                    window.attachedSheet === sheet && shell.lastResult?.id == previous
                        && !FileManager.default.fileExists(
                            atPath: folder.appendingPathComponent("accidental").path),
                    "Return opens saved command review without running it")
                press("\u{1b}", code: 53)
                try await Task.sleep(for: .milliseconds(230))
                check(window.attachedSheet === sheet, "Escape returns from review to palette results")
                press("\u{1b}", code: 53)
                check(await wait { window.attachedSheet == nil }, "Escape dismisses palette")
            }
            check(
                tab === sessions.current && shell.excerpt() == before && shell.lastResult?.id == previous,
                "palette leaves the shell untouched")
            try await Task.sleep(for: .milliseconds(270))
            NotificationCenter.default.post(name: .showPalette, object: window)
            check(await wait { window.attachedSheet != nil }, "reopen palette with keyboard focus")
            try await Task.sleep(for: .milliseconds(420))
            if let sheet = window.attachedSheet {
                guard let editor = sheet.firstResponder as? NSTextView else {
                    check(false, "palette should focus the search field")
                    return
                }
                editor.insertText("browse files", replacementRange: editor.selectedRange())
                try await Task.sleep(for: .milliseconds(340))
                if let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                    context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
                {
                    sheet.sendEvent(event)
                }
                check(
                    await wait { window.attachedSheet == nil && pane.tab == .files },
                    "palette action opens the requested sidebar after dismissal")
            }
        }

        static func checkAppearance(_ sessions: WindowSessions) async throws {
            let pane = sessions.active
            let shell = pane.shell
            guard let window = shell.view.window else {
                check(false, "terminal window")
                return
            }
            let oldFrame = window.frame
            let prefs = UserDefaults.standard
            let appearance = AppearanceSettings.shared
            defer {
                appearance.reset("Overdrive")
                prefs.set(true, forKey: "showStats")
                window.setFrame(oldFrame, display: true)
            }

            let stats = SystemStats()
            stats.start()
            check(
                await wait {
                    guard let sample = stats.sample, let cpu = sample.cpuUsage,
                        let memory = sample.memoryUsedBytes,
                        let down = sample.receiveBytesPerSecond, let up = sample.sendBytesPerSecond
                    else { return false }
                    return (0...1).contains(cpu) && memory > 0 && memory <= sample.memoryTotalBytes && down >= 0
                        && up >= 0
                }, "Mac CPU, memory and traffic sampling")
            stats.stop()
            check(stats.sample == nil, "hiding stats stops sampling")

            pane.open(shell.cwd!.appendingPathComponent("Example.swift"))
            check(
                await wait { pane.preview.asset != nil && pane.preview.problem == nil },
                "open preview for layout checks")
            window.setContentSize(NSSize(width: 840, height: 505))
            for preset in Palette.all {
                prefs.set(preset.id, forKey: "theme")
                try await Task.sleep(for: .milliseconds(155))
                check(
                    shell.view.font.familyName == preset.family && shell.view.bounds.width >= 450
                        && shell.view.bounds.width < 540 && shell.view.bounds.height >= 300,
                    "compact layout \(preset.id)")
            }
            prefs.set("Overdrive", forKey: "theme")
            let previous = shell.lastResult?.id
            shell.view.send(txt: "clear && false\r")
            check(
                await wait { shell.lastResult?.id != previous && shell.lastResult?.status == 1 },
                "failure indicator in narrow layout")
            try await Task.sleep(for: .milliseconds(180))
            capture(shell, name: "compact")
            prefs.set(false, forKey: "showStats")
            appearance.update(\.accent, to: 0x08FFC7, for: "Overdrive")
            appearance.update(\.base, to: 0x111829, for: "Overdrive")
            appearance.update(\.panel, to: 0xF4F7FF, for: "Overdrive")
            appearance.update(\.bar, to: 0x171332, for: "Overdrive")
            appearance.update(\.opacity, to: 0.94, for: "Overdrive")
            appearance.update(\.glow, to: 0.4, for: "Overdrive")
            try await Task.sleep(for: .milliseconds(280))
            capture(shell, name: "custom")
            pane.show(.assistant)
            try await Task.sleep(for: .milliseconds(250))
            capture(shell, name: "compactChat")
            window.setContentSize(NSSize(width: 1280, height: 760))
            prefs.set(true, forKey: "showStats")
            pane.show(.preview)
            check(
                await wait {
                    shell.view.bounds.width > 745
                        && shell.view.font.familyName == Palette.named("Overdrive").family
                },
                "wide custom layout restores the terminal and preview")
            try await Task.sleep(for: .milliseconds(220))
            capture(shell, name: "wide")
        }

        /// Render the README using only a disposable project and a scripted reply.
        static func documentationScreens(_ sessions: WindowSessions) async throws {
            let pane = sessions.active
            let shell = pane.shell
            guard shell.clean, let root = shell.bridge?.folder else { return }
            let project = root.appendingPathComponent("Projects/Comet", isDirectory: true)
            try FileManager.default.createDirectory(
                at: project.appendingPathComponent("Sources"), withIntermediateDirectories: true)
            let readme = project.appendingPathComponent("README.md")
            try """
            # Comet

            A small Swift command line tool for exploring the night sky.

            ## Getting started

            1. Choose an observing site.
            2. Run the build script.
            3. Look up tonight’s sky events.

            \u{60}\u{60}\u{60}sh
            ./build.sh
            comet tonight
            \u{60}\u{60}\u{60}

            ## Project files

            | File | Purpose |
            | --- | --- |
            | Sources | Swift code |
            | build.sh | Local build |
            """.write(to: readme, atomically: true, encoding: .utf8)
            try "#!/bin/zsh\nswift build\n".write(
                to: project.appendingPathComponent("build.sh"), atomically: true, encoding: .utf8)
            shell.view.window?.setContentSize(NSSize(width: 1130, height: 690))
            pane.chat.reset()
            pane.show(.assistant)
            func command(_ text: String) async -> Bool {
                let previous = shell.lastResult?.id
                shell.view.send(txt: text + "\r")
                return await wait { shell.ready && shell.lastResult?.id != previous }
            }
            check(await command("cd ~/Projects/Comet && clear"), "open disposable documentation project")
            check(await command("ls -1"), "list sample files")
            check(
                await command("./build.sh") && shell.lastResult?.status == 126, "sample script permission error"
            )
            shell.directory = "~/Projects/Comet"
            pane.chat.messages = [
                ChatMessage(user: true, text: "Why won’t my build script run?", attachment: shell.excerpt()),
                ChatMessage(
                    user: false,
                    text:
                        "The file exists, but zsh can’t execute it. Check its permissions first. Look for an x in the first column of the listing.",
                    command: "ls -l ./build.sh", shellSessionID: shell.sessionID),
            ]
            try await Task.sleep(for: .milliseconds(650))
            capture(shell, name: "NewTerm")
            UserDefaults.standard.set("Ion Blue", forKey: "theme")
            pane.open(readme)
            check(await wait { pane.preview.document?.url == readme }, "sample Markdown preview")
            try await Task.sleep(for: .milliseconds(550))
            capture(shell, name: "Preview")
            UserDefaults.standard.set("Overdrive", forKey: "theme")
        }

        static func run(
            shell: Shell, chat: ChatSession, preview: MarkdownPreview, tab: @escaping () -> SidebarTab,
            select: @escaping (SidebarTab) -> Void, sessions: WindowSessions
        ) {
            Task { @MainActor in
                shell.view.suspendsRenderingWhenNotVisible = false
                shell.start(clean: true)
                guard let bridge = shell.bridge else { exit(1) }
                let checkFile = bridge.folder.appendingPathComponent("check")
                func contents() -> String { (try? String(contentsOf: checkFile, encoding: .utf8)) ?? "" }
                let ok = await wait { shell.ready }
                if !ok { print("Synthetic shell:", shell.excerpt()) }
                check(ok, "zsh present and ready")
                shell.view.send(txt: "cd ~; clear\r")
                _ = await wait { shell.excerpt().prefix(1) == "~" && shell.ready }
                print(
                    "Window:", String(describing: shell.view.window?.frame), "Terminal:", shell.view.frame,
                    "foreground:", tcgetpgrp(shell.view.process.childfd), "pid:", shell.view.process.shellPid)
                for font in Fonts.families {
                    let actual = Fonts.mono(font, size: 15)
                    print(actual.fontName)
                    check(actual.familyName == font, "Font \(font)")
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                capture(shell, name: "launch")
                var decision: Bool?
                shell.apply("echo once >> check", run: true) { decision = $0 }
                let ran = await wait { decision != nil && shell.ready && contents() == "once\n" }
                if !ran { print("Ack:", String(describing: decision), "output:", shell.excerpt()) }
                check(ran && decision == true, "one click ran the displayed command exactly once")
                decision = nil
                shell.apply("echo twice >> check", run: false) { decision = $0 }
                check(
                    await wait { decision == true && shell.excerpt().contains("echo twice") }, "insert visible")
                check(contents() == "once\n" && !shell.ready, "insert waits for Return")
                shell.view.send(txt: "\u{15}")
                check(await wait { shell.ready }, "empty line after Ctrl-U")
                shell.view.send(txt: "cat\r")
                check(await wait { !shell.ready }, "foreground command")
                check(await wait { shell.commandRunning }, "command timer starts on execution")
                decision = nil
                shell.apply("echo ignored >> check", run: true) { decision = $0 }
                check(decision == false && contents() == "once\n", "input rejected while shell busy")
                shell.view.send(txt: "\u{03}")
                check(await wait { shell.ready }, "interrupted")
                check(
                    await wait { !shell.commandRunning && shell.lastResult?.interrupted == true },
                    "interrupted command ends without failure help")
                shell.view.send(txt: "cd ~; touch build.sh; ./build.sh\r")
                check(
                    await wait { shell.excerpt().contains("permission denied") && shell.ready },
                    "recent output includes error")
                check(
                    await wait {
                        shell.lastResult?.status == 126
                            && sessions.active.failureOutput?.contains("permission denied") == true
                    },
                    "failed command captures its reviewable excerpt")
                sessions.active.explain()
                check(
                    chat.attachmentForReview?.kind.failureStatus == 126 && chat.messages.isEmpty
                        && !chat.working,
                    "Explain waits for review before sending")
                chat.cancelAttachmentReview()
                let failedID = shell.lastResult?.id
                shell.view.send(txt: "test")
                check(
                    await wait { !shell.ready && !shell.commandRunning && shell.lastResult?.id == failedID },
                    "typing does not start a command timer")
                shell.view.send(txt: "\u{15}")
                check(await wait { shell.ready }, "clear input after timer test")
                chat.messages = [
                    ChatMessage(user: true, text: "Why did that fail?", attachment: shell.excerpt()),
                    ChatMessage(
                        user: false,
                        text: "The script may be missing execute permission. Check its permissions first.",
                        command: "ls -l ./build.sh", shellSessionID: shell.sessionID),
                ]
                try? await Task.sleep(nanoseconds: 400_000_000)
                capture(shell, name: "chat")
                let width = shell.view.bounds.width
                NotificationCenter.default.post(name: .toggleChat, object: shell.view.window)
                check(
                    await wait { shell.view.bounds.width > width && shell.view.process.running },
                    "sidebar can hide without closing the shell")
                NotificationCenter.default.post(name: .toggleChat, object: shell.view.window)
                check(await wait { shell.view.bounds.width == width }, "sidebar can reopen")
                do {
                    try await markdown(shell: shell, chat: chat, preview: preview, tab: tab, select: select)
                } catch { check(false, "Markdown \(error)") }
                for p in Palette.all {
                    UserDefaults.standard.set(p.id, forKey: "theme")
                    try? await Task.sleep(nanoseconds: 210_000_000)
                    check(shell.view.font.familyName == p.family, "theme \(p.id)")
                    if p.id == "Blackout" || p.id == "Ion Blue" { capture(shell, name: p.id) }
                }
                await checkSessions(sessions)
                do { try await checkFiles(sessions) } catch { check(false, "Files: \(error)") }
                do { try await checkTools(sessions) } catch { check(false, "Project tools: \(error)") }
                do { try await checkAppearance(sessions) } catch { check(false, "Appearance: \(error)") }
                do { try await documentationScreens(sessions) } catch { check(false, "Screenshots: \(error)") }
                sessions.stop()
                try? FileManager.default.removeItem(at: bridge.folder)
                print("App smoke checks complete")
                exit(0)
            }
        }
    }
#endif
