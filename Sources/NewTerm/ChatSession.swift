import Combine
import Foundation

struct Suggestion: Codable, Equatable {
    let answer: String
    let command: String

    // The command shown and the bytes given to the editor must agree. Treat
    // invisible controls, multiline output and very large scripts as prose.
    static func valid(_ command: String) -> Bool {
        !command.isEmpty && command.utf8.count <= 460
            && command.trimmingCharacters(in: .whitespacesAndNewlines) == command
            && command.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                    && ![0x061C, 0x200B, 0x200E, 0x200F, 0xFEFF].contains($0.value)
                    && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
            }
    }

    static func parse(_ raw: String) -> Suggestion {
        guard let result = try? JSONDecoder().decode(Suggestion.self, from: Data(raw.utf8)) else {
            return Suggestion(answer: raw, command: "")
        }
        guard !result.command.isEmpty && !valid(result.command) else { return result }
        return Suggestion(answer: result.answer + "\n\n" + result.command, command: "")
    }
}

struct ChatMessage: Identifiable {
    let id = UUID()
    let user: Bool
    let text: String
    var command = ""
    var attachment: String?
    var failed = false
    var attachmentKind = AttachmentKind.recent
    var shellSessionID: UUID?
    var proposal = ProposalState()

    func canApplyProposal(in sessionID: UUID) -> Bool {
        !user && !failed && shellSessionID == sessionID && Suggestion.valid(command)
    }
}

enum AttachmentKind: Equatable {
    case recent, selection
    case failure(status: Int)

    var title: String {
        switch self {
        case .recent: return "Recent output"
        case .selection: return "Selected text"
        case .failure: return "Command output"
        }
    }

    var failureStatus: Int? {
        if case .failure(let status) = self { return status }
        return nil
    }

    var reviewLabel: String {
        switch self {
        case .recent: return "Review recent output"
        case .selection: return "Review selection"
        case .failure: return "Review error output"
        }
    }
}

struct ChatAttachment: Equatable {
    let kind: AttachmentKind
    let text: String
}

enum ProposalAction: Equatable {
    case insert, run
}

enum ProposalRun: Equatable {
    case available, submitted, unconfirmed
}

struct ProposalState {
    var pending: ProposalAction?
    var run = ProposalRun.available
    var feedback: String?
}

/// A request contains only the new text the user chose to share. A provider
/// gets neither a shell handle nor the ability to approve its own suggestions.
struct AgentRequest: Equatable {
    let question: String
    let attachment: ChatAttachment?
}

enum AgentAvailability: Equatable {
    case ready
    case unavailable(String)
}

enum AgentEvent {
    case status(String)
    case reply(Suggestion)
    case failure(String)
}

/// One instance per conversation. Start the transport lazily on the first
/// send. Report one terminal event (reply or failure) for each request.
@MainActor
protocol AgentProvider: AnyObject {
    static var displayName: String { get }
    static var availability: AgentAvailability { get }
    init()
    func send(_ request: AgentRequest, emit: @escaping @MainActor (AgentEvent) -> Void)
    func cancel()
    func disconnect()
}

enum Providers {
    static let current: any AgentProvider.Type = CodexProvider.self
}

/// All approval and attachment state belongs to this pane, across view remounts.
@MainActor
final class ChatSession: ObservableObject {
    let providerType: any AgentProvider.Type
    var name: String { providerType.displayName }
    private var provider: (any AgentProvider)?
    private var timer: Task<Void, Never>?
    private var pending: UUID?
    private let timeout: Duration

    init(provider: any AgentProvider.Type = Providers.current, timeout: Duration = .seconds(120)) {
        self.providerType = provider
        self.timeout = timeout
    }

    @Published var messages = [ChatMessage]()
    @Published var working = false
    @Published var status = ""
    @Published var draft = ""
    @Published var share = true
    @Published var preview: String?
    @Published private(set) var attachmentForReview: ChatAttachment?
    @Published private(set) var nextAttachment: ChatAttachment?
    @Published private(set) var excludeRecentOnce = false

    @discardableResult
    func attachSelection(_ text: String) -> Bool {
        guard !text.isEmpty, attachmentForReview == nil else { return false }
        attachmentForReview = ChatAttachment(kind: .selection, text: text)
        return true
    }

    @discardableResult
    func attachFailure(output: String, status: Int) -> Bool {
        guard status != 0, attachmentForReview == nil else { return false }
        attachmentForReview = ChatAttachment(kind: .failure(status: status), text: output)
        return true
    }

    func keepReviewedAttachment() {
        guard let attachment = attachmentForReview else { return }
        nextAttachment = attachment
        attachmentForReview = nil
        if attachment.kind.failureStatus != nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            draft = "Why did this command fail?"
        }
    }

    func cancelAttachmentReview() { attachmentForReview = nil }

    func removeNextAttachment() {
        guard nextAttachment != nil else { return }
        excludeRecentOnce = true
        nextAttachment = nil
    }

    func useRecentOutput() {
        excludeRecentOnce = false
        share = true
    }

    func takeQuestion(excerpt: String) -> AgentRequest? {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !working, attachmentForReview == nil else { return nil }
        let recent = share && !excludeRecentOnce ? ChatAttachment(kind: .recent, text: preview ?? excerpt) : nil
        let attached = nextAttachment ?? recent
        let context = attached.flatMap { $0.kind == .recent && $0.text.isEmpty ? nil : $0 }
        messages.append(
            ChatMessage(
                user: true, text: question, attachment: context?.text,
                attachmentKind: context?.kind ?? .recent))
        draft = ""
        if nextAttachment == nil, !excludeRecentOnce { preview = nil }
        nextAttachment = nil
        excludeRecentOnce = false
        return AgentRequest(question: question, attachment: context)
    }

    func ask(excerpt: String, shellSessionID: UUID? = nil) {
        guard let request = takeQuestion(excerpt: excerpt) else { return }
        if provider == nil {
            if case .unavailable(let reason) = providerType.availability {
                fail(reason)
                return
            }
            provider = providerType.init()
        }
        let marker = UUID()
        pending = marker
        working = true
        status = "Connecting…"
        timer = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, self.pending == marker else { return }
            self.fail("\(self.name) timed out. Check your connection and try again.")
        }

        provider?.send(request) { [weak self] event in
            guard let self, self.pending == marker else { return }
            switch event {
            case .status(let value):
                self.status = value
            case .failure(let message):
                self.fail(message)
            case .reply(let response):
                // Validate at the common boundary even for a custom adapter.
                let command = response.command
                let valid = Suggestion.valid(command)
                let text = response.answer + (valid || command.isEmpty ? "" : "\n\n" + command)
                self.messages.append(
                    ChatMessage(
                        user: false, text: text, command: valid ? command : "",
                        shellSessionID: shellSessionID))
                self.finish()
            }
        }
    }

    func applyProposal(
        _ id: UUID, in sessionID: UUID, action: ProposalAction,
        send: (String, Bool, @escaping (Bool) -> Void) -> Void
    ) {
        guard let index = messages.firstIndex(where: { $0.id == id }),
            messages[index].canApplyProposal(in: sessionID), messages[index].proposal.pending == nil,
            action == .insert || messages[index].proposal.run == .available
        else { return }
        let command = messages[index].command
        messages[index].proposal.pending = action
        messages[index].proposal.feedback = nil
        var sent = false
        send(command, action == .run) { [weak self] accepted in
            guard let self, let index = self.messages.firstIndex(where: { $0.id == id }),
                self.messages[index].proposal.pending == action
            else { return }
            // A synchronous rejection never reached zsh. An asynchronous
            // failure can mean the acknowledgement was lost after execution.
            if action == .run && (sent || accepted) {
                self.messages[index].proposal.run = accepted ? .submitted : .unconfirmed
            }
            self.messages[index].proposal.pending = nil
            self.messages[index].proposal.feedback =
                accepted
                ? (action == .run ? "Submitted to zsh" : "Inserted for editing")
                : "Couldn’t confirm. Check the terminal first."
        }
        sent = true
    }

    private func finish() {
        pending = nil
        timer?.cancel()
        timer = nil
        working = false
        status = ""
    }

    private func fail(_ text: String) {
        disconnect()
        messages.append(ChatMessage(user: false, text: String(text.prefix(600)), failed: true))
    }

    func cancel() {
        guard working else { return }
        finish()
        provider?.cancel()
        fail("Stopped. Send a message to start a new conversation.")
    }

    func reset() {
        disconnect()
        messages = []
        draft = ""
        preview = nil
        attachmentForReview = nil
        nextAttachment = nil
        excludeRecentOnce = false
    }

    func disconnect() {
        finish()
        provider?.disconnect()
        provider = nil
    }
}
