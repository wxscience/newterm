import SwiftUI

struct ChatSidebar: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var shell: Shell
    let p: Palette
    var writing: FocusState<Bool>.Binding
    @State private var inspecting: ChatAttachment?
    @State private var showPreview = false
    @State private var showHistory = false

    var body: some View {
        VStack(spacing: 0) {
            if chat.messages.isEmpty {
                emptyState
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(chat.messages) { item in
                                bubble(item)
                            }
                            if chat.working {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(chat.status).foregroundStyle(p.muted.tint)
                                }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                    .onChange(of: chat.messages.count, initial: true) {
                        DispatchQueue.main.async { scroller.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
            composer
        }
        .background(p.panel.tint)
        .popover(isPresented: $showHistory) {
            if let inspecting { sharedOutputView(inspecting) }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            Image(systemName: "terminal").font(.system(size: 26, weight: .medium))
                .foregroundStyle(p.key.tint).shadow(color: p.key.tint.opacity(0.3), radius: 7)
            Text("Ask about your terminal").font(.system(size: 20, weight: .semibold))
            Text("Get a command or troubleshoot an error. You choose what runs.")
                .font(.system(size: 14)).foregroundStyle(p.muted.tint).fixedSize(
                    horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(
                    ["Why did that fail?", "Explain the last command", "What should I try next?"], id: \.self
                ) { prompt in
                    Button {
                        chat.draft = prompt
                        writing.wrappedValue = true
                    } label: {
                        HStack {
                            Text(prompt).foregroundStyle(p.foregrounds(on: p.bar).ink.tint)
                            Spacer()
                            Image(systemName: "arrow.up.left").foregroundStyle(
                                p.foregrounds(on: p.bar).key.tint)
                        }.padding(.horizontal, 12).padding(.vertical, 9)
                            .background(p.bar.tint, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(.top, 5)
            Spacer()
        }.padding(.horizontal, 21).padding(.bottom, 12)
    }

    @ViewBuilder
    private func bubble(_ item: ChatMessage) -> some View {
        if item.user {
            VStack(alignment: .trailing, spacing: 5) {
                Text(item.text).foregroundStyle(p.foregrounds(on: p.bar).ink.tint).textSelection(.enabled)
                    .padding(11)
                    .background(p.bar.tint, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(alignment: .bottom) {
                        Capsule().fill(p.accent.tint.opacity(0.65)).frame(height: 1).padding(.horizontal, 9)
                    }
                if let context = item.attachment {
                    Button {
                        inspecting = ChatAttachment(kind: item.attachmentKind, text: context)
                        showHistory = true
                    } label: {
                        Label("Shared \(item.attachmentKind.title.lowercased())", systemImage: "paperclip")
                            .font(.caption).foregroundStyle(p.muted.tint)
                    }.buttonStyle(.plain)
                }
            }.padding(.leading, 18).frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    item.failed ? "Connection" : chat.name,
                    systemImage: item.failed ? "exclamationmark.triangle" : "diamond.inset.filled"
                )
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.failed ? p.warning.tint : p.key.tint)
                Text(item.text).textSelection(.enabled).lineSpacing(3).fixedSize(
                    horizontal: false, vertical: true)
                if !item.command.isEmpty {
                    Proposal(item: item, p: p.foregrounds(on: p.base), shell: shell) { action in
                        chat.applyProposal(item.id, in: shell.sessionID, action: action, send: shell.apply)
                    }
                }
                if item.failed {
                    Button("Restore question") { restoreQuestion(before: item.id) }.buttonStyle(.link)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var composer: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    if specificAttachment == nil, chat.preview == nil { chat.preview = shell.excerpt() }
                    showPreview = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: includesOutput ? "paperclip" : "paperclip.badge.ellipsis")
                        Text(outputLabel)
                        Image(systemName: "chevron.up").font(.system(size: 9))
                    }.font(.system(size: 12)).foregroundStyle(includesOutput ? p.key.tint : p.muted.tint)
                }.buttonStyle(.plain)
                    .help("Review exactly what will go with your next question")
                    .popover(isPresented: $showPreview) {
                        if let specificAttachment {
                            specificOutputView(specificAttachment)
                        } else {
                            recentOutputView
                        }
                    }
                    .onChange(of: chat.attachmentForReview, initial: true) { _, attachment in
                        if attachment != nil { showPreview = true }
                    }
                Spacer()
                Toggle("Include terminal output", isOn: $chat.share)
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .disabled(specificAttachment != nil || chat.excludeRecentOnce)
                    .help("Include recent terminal output with regular questions")
                    .onChange(of: chat.share) { if !chat.share { chat.preview = nil } }
            }
            let input = p.foregrounds(on: p.base)
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    "", text: $chat.draft,
                    prompt: Text("Ask \(chat.name)…").foregroundColor(input.muted.tint), axis: .vertical
                )
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(input.ink.tint)
                .focused(writing)
                .lineLimit(1...6)
                .onSubmit { send() }
                .onKeyPress(keys: [.return], phases: .down) { key in
                    if key.modifiers.contains(.shift) { return .ignored }
                    send()
                    return .handled
                }
                .onExitCommand {
                    writing.wrappedValue = false
                    shell.focus()
                }
                .padding(.vertical, 5)
                Button {
                    if chat.working { chat.cancel() } else { send() }
                } label: {
                    Image(systemName: chat.working ? "stop.fill" : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 27, height: 27).foregroundStyle(p.base.tint)
                        .background(canSend || chat.working ? input.key.tint : input.muted.tint, in: Circle())
                }.buttonStyle(.plain).disabled(!chat.working && !canSend)
                    .accessibilityLabel(chat.working ? "Stop response" : "Send question")
                    .help(chat.working ? "Stop the current chat" : "Send question")
            }
            .padding(10)
            .background(p.base.tint, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                    writing.wrappedValue ? p.key.tint.opacity(0.8) : p.edge.tint))
            Text(
                specificAttachment != nil
                    ? "This attachment is for one question."
                    : includesOutput
                        ? "Review output before sending if it contains secrets."
                        : "Only the question will be added to this chat."
            )
            .font(.system(size: 11)).foregroundStyle(p.muted.tint)
            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(16)
    }

    private var specificAttachment: ChatAttachment? { chat.attachmentForReview ?? chat.nextAttachment }
    private var includesOutput: Bool { specificAttachment != nil || (chat.share && !chat.excludeRecentOnce) }
    private var outputLabel: String {
        if let attachment = chat.attachmentForReview { return attachment.kind.reviewLabel }
        if let attachment = chat.nextAttachment { return attachment.kind.title }
        if chat.excludeRecentOnce { return "Output off for next question" }
        if !chat.share { return "Output off" }
        return chat.preview == nil ? "Recent output" : "Reviewed output"
    }

    private var canSend: Bool {
        chat.attachmentForReview == nil && !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func send() {
        guard !chat.working, canSend else { return }
        chat.ask(
            excerpt: chat.nextAttachment == nil && includesOutput && chat.preview == nil ? shell.excerpt() : "",
            shellSessionID: shell.sessionID)
    }

    private func restoreQuestion(before responseID: UUID) {
        guard let response = chat.messages.firstIndex(where: { $0.id == responseID }),
            let question = chat.messages[..<response].last(where: { $0.user })
        else { return }
        chat.draft = question.text
        if let attachment = question.attachment {
            switch question.attachmentKind {
            case .recent: break
            case .selection: chat.attachSelection(attachment)
            case .failure(let status): chat.attachFailure(output: attachment, status: status)
            }
        }
        writing.wrappedValue = true
    }

    private func outputView(
        _ value: String, title: String, exitStatus: Int? = nil, @ViewBuilder actions: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if let exitStatus {
                Label("Exit status \(exitStatus)", systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(p.warning.tint)
            }
            ScrollView {
                Text(value.isEmpty ? "No terminal text captured" : value).font(
                    .system(size: 12, design: .monospaced)
                )
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.foregroundStyle(p.foregrounds(on: p.base).ink.tint).background(
                p.base.tint, in: RoundedRectangle(cornerRadius: 8))
            actions()
        }.padding(16).frame(width: 430, height: 340).foregroundStyle(.primary)
    }

    private var recentOutputView: some View {
        outputView(chat.preview ?? "", title: "Output for your next question") {
            HStack {
                Button("Exclude") {
                    chat.share = false
                    chat.preview = nil
                    showPreview = false
                }
                Spacer()
                Button("Refresh") { chat.preview = shell.excerpt() }
                Button("Use this output") {
                    chat.useRecentOutput()
                    showPreview = false
                }
            }
        }
    }

    private func specificOutputView(_ attachment: ChatAttachment) -> some View {
        outputView(
            attachment.text, title: "\(attachment.kind.title) for your next question",
            exitStatus: attachment.kind.failureStatus
        ) {
            if chat.attachmentForReview != nil {
                HStack {
                    Button("Cancel") {
                        chat.cancelAttachmentReview()
                        showPreview = false
                        writing.wrappedValue = true
                    }
                    Spacer()
                    Button(attachmentActionTitle(attachment.kind)) {
                        chat.keepReviewedAttachment()
                        showPreview = false
                        writing.wrappedValue = true
                    }
                }
            } else {
                HStack {
                    Button("Remove attachment") {
                        chat.removeNextAttachment()
                        showPreview = false
                    }
                    Spacer()
                    Button("Done") { showPreview = false }
                }
            }
        }
    }

    private func attachmentActionTitle(_ kind: AttachmentKind) -> String {
        if chat.nextAttachment != nil { return "Replace attachment" }
        return kind == .selection ? "Attach selection" : "Attach error output"
    }

    private func sharedOutputView(_ attachment: ChatAttachment) -> some View {
        outputView(
            attachment.text, title: "\(attachment.kind.title) sent with this question",
            exitStatus: attachment.kind.failureStatus
        ) {
            Button("Done") { showHistory = false }
        }
    }
}

struct Proposal: View {
    let item: ChatMessage
    let p: Palette
    @ObservedObject var shell: Shell
    let apply: (ProposalAction) -> Void
    @State private var copied = false

    private var sameSession: Bool { item.canApplyProposal(in: shell.sessionID) }
    private var canApply: Bool { sameSession && shell.ready && item.proposal.pending == nil }

    private var runTitle: String {
        switch item.proposal.run {
        case .available: return "Run once"
        case .submitted: return "Ran"
        case .unconfirmed: return "Run unconfirmed"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: item.command).foregroundStyle(p.ink.tint).font(
                .system(size: 13, design: .monospaced)
            )
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { buttons }
                VStack(alignment: .leading, spacing: 6) { buttons }
            }
            if let note = copied ? "Copied" : item.proposal.feedback {
                Text(note).foregroundStyle(p.muted.tint).font(.caption)
            }
            if !sameSession {
                Text("Insert and Run once require the shell session from this question.")
                    .foregroundStyle(p.muted.tint).font(.caption)
            } else if item.proposal.pending != nil {
                Text("Waiting for zsh…").foregroundStyle(p.muted.tint).font(.caption)
            } else if !shell.ready {
                Text("Insert and Run once need an empty zsh prompt.")
                    .foregroundStyle(p.muted.tint).font(.caption)
            }
        }.padding(12).background(p.base.tint, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(p.edge.tint))
    }

    @ViewBuilder private var buttons: some View {
        Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.command, forType: .string)
            copied = true
        }.buttonStyle(ActionButton(p: p))
        Button("Insert") {
            copied = false
            apply(.insert)
        }.buttonStyle(ActionButton(p: p)).disabled(!canApply)
        Button(runTitle) {
            copied = false
            apply(.run)
        }.buttonStyle(ActionButton(p: p, primary: true))
            .disabled(!canApply || item.proposal.run != .available)
    }
}

struct ActionButton: ButtonStyle {
    let p: Palette
    var primary = false
    @Environment(\.isEnabled) var enabled
    @Environment(\.isFocused) var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 29)
            .foregroundStyle(
                primary
                    ? (p.customColors ? p.foregrounds(on: p.key).ink.tint : p.base.tint)
                    : p.foregrounds(on: p.bar).ink.tint
            )
            .background(primary ? p.key.tint : p.bar.tint, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? p.ink.tint : .clear))
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.7 : 1)
    }
}
