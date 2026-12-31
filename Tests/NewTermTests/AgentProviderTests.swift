import Foundation
import XCTest

@testable import NewTerm

/// A complete provider with no process, credentials, or network access. The
/// tests decide exactly when each answer arrives, including after cancellation.
@MainActor
private final class MockAgent: AgentProvider {
    static let displayName = "Test assistant"
    static let availability: AgentAvailability = .ready
    static weak var latest: MockAgent?
    var requests = [AgentRequest]()
    var replies = [@MainActor (AgentEvent) -> Void]()
    var cancelled = false
    var disconnected = false

    init() { Self.latest = self }

    func send(_ request: AgentRequest, emit: @escaping @MainActor (AgentEvent) -> Void) {
        requests.append(request)
        replies.append(emit)
        emit(.status("Waiting"))
    }

    func cancel() { cancelled = true }
    func disconnect() { disconnected = true }
}

@MainActor
private final class UnavailableAgent: AgentProvider {
    static let displayName = "Missing"
    static let availability: AgentAvailability = .unavailable("Install the test CLI.")
    init() { XCTFail("A missing provider should not start") }
    func send(_ request: AgentRequest, emit: @escaping @MainActor (AgentEvent) -> Void) { XCTFail() }
    func cancel() {}
    func disconnect() {}
}

final class AgentProviderTests: XCTestCase {
    @MainActor
    func testMissingProviderFailsLocally() async {
        let chat = ChatSession(provider: UnavailableAgent.self)
        chat.draft = "Test"
        chat.ask(excerpt: "local only")
        XCTAssertFalse(chat.working)
        XCTAssertTrue(chat.messages.last?.failed == true)
        XCTAssertEqual(chat.messages.last?.text, "Install the test CLI.")
    }

    @MainActor
    func testProviderGetsOnlyChosenContextAndReusesOneConversation() async throws {
        let chat = ChatSession(provider: MockAgent.self)
        XCTAssertEqual(chat.name, "Test assistant")
        chat.draft = "Question one"
        chat.ask(excerpt: "first")
        let agent = try XCTUnwrap(MockAgent.latest)
        XCTAssertEqual(chat.status, "Waiting")
        XCTAssertEqual(
            agent.requests,
            [AgentRequest(question: "Question one", attachment: ChatAttachment(kind: .recent, text: "first"))])
        chat.draft = "Question two"
        chat.ask(excerpt: "ignored while busy")
        XCTAssertEqual(agent.requests.count, 1)
        agent.replies[0](.reply(Suggestion(answer: "Ready", command: "")))
        XCTAssertTrue(chat.attachSelection("only this selection"))
        chat.keepReviewedAttachment()
        chat.ask(excerpt: "unrelated output")
        XCTAssertEqual(
            agent.requests.last,
            AgentRequest(
                question: "Question two",
                attachment: ChatAttachment(kind: .selection, text: "only this selection")))
        agent.replies[1](.reply(Suggestion(answer: "Done", command: "")))
        chat.share = false
        chat.draft = "Question three"
        chat.ask(excerpt: "omit")
        XCTAssertNil(agent.requests.last?.attachment)
        agent.replies[2](.failure("Sign in to continue"))
        XCTAssertTrue(agent.disconnected)
        XCTAssertEqual(chat.messages.last?.text, "Sign in to continue")
        XCTAssertFalse(chat.working)
    }

    @MainActor
    func testLateReplyAndApprovalStayInOriginalPane() async throws {
        let first = ChatSession(provider: MockAgent.self)
        let second = ChatSession(provider: MockAgent.self)
        let session = UUID()
        first.draft = "Inspect"
        first.ask(excerpt: "", shellSessionID: session)
        let a = try XCTUnwrap(MockAgent.latest)
        second.draft = "Separate"
        second.ask(excerpt: "", shellSessionID: UUID())
        let b = try XCTUnwrap(MockAgent.latest)
        XCTAssertFalse(a === b)
        a.replies[0](.reply(Suggestion(answer: "List files", command: "ls")))
        let message = try XCTUnwrap(first.messages.last)
        XCTAssertTrue(second.working)
        XCTAssertEqual(second.messages.count, 1)
        XCTAssertEqual(message.shellSessionID, session)
        first.applyProposal(message.id, in: UUID(), action: .run) { _, _, _ in XCTFail("Stale shell") }
        var calls = 0
        for _ in 0..<2 {
            first.applyProposal(message.id, in: session, action: .run) { _, _, done in
                calls += 1
                done(true)
            }
        }
        XCTAssertEqual(calls, 1)
        b.replies[0](.reply(Suggestion(answer: "Unsafe input", command: "ls\npwd")))
        XCTAssertEqual(second.messages.last?.command, "")
    }

    @MainActor
    func testCancellationAndResetDiscardStaleEvents() async throws {
        let chat = ChatSession(provider: MockAgent.self)
        chat.draft = "A"
        chat.ask(excerpt: "")
        let old = try XCTUnwrap(MockAgent.latest)
        chat.cancel()
        XCTAssertTrue(old.cancelled && old.disconnected)
        chat.draft = "B"
        chat.ask(excerpt: "")
        let new = try XCTUnwrap(MockAgent.latest)
        old.replies[0](.reply(Suggestion(answer: "stale", command: "pwd")))
        XCTAssertTrue(chat.working)
        XCTAssertEqual(chat.messages.last?.text, "B")
        chat.reset()
        new.replies[0](.failure("too late"))
        XCTAssertTrue(new.disconnected && chat.messages.isEmpty)
    }

    @MainActor
    func testTimeoutClosesProvider() async throws {
        let chat = ChatSession(provider: MockAgent.self, timeout: .milliseconds(15))
        chat.draft = "Timeout"
        chat.ask(excerpt: "")
        let agent = try XCTUnwrap(MockAgent.latest)
        for _ in 0..<100 where chat.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(agent.disconnected)
        XCTAssertTrue(chat.messages.last?.text.contains("timed out") == true)
    }

    @MainActor
    func testCustomExecutableRequiresAbsolutePathToExecutableFile() async {
        let home = FileManager.default.temporaryDirectory
        XCTAssertNil(CodexProvider.locate(override: "./codex", home: home))
        XCTAssertNil(CodexProvider.locate(override: home.path, home: home))
        XCTAssertNil(CodexProvider.locate(override: "/missing/executable", home: home))
        XCTAssertEqual(CodexProvider.locate(override: "/bin/echo", home: home)?.path, "/bin/echo")
    }
}
