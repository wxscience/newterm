import XCTest

@testable import NewTerm

final class CodexFeatureTests: XCTestCase {
    @MainActor
    func testUsingReviewedOutputReenablesSharingForThatPane() async throws {
        let chat = ChatSession()
        let otherPane = ChatSession()
        XCTAssertTrue(chat.share)
        chat.share = false
        otherPane.share = false
        chat.preview = "Frozen excerpt"
        chat.useRecentOutput()
        chat.draft = "First"
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "Changed after review")),
            ["question": "First", "recent_terminal_output": "Frozen excerpt"])
        chat.draft = "Second"
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "Fresh output")),
            ["question": "Second", "recent_terminal_output": "Fresh output"])
        XCTAssertFalse(otherPane.share)
    }

    @MainActor
    func testErrorReviewUsesTheCapturedOutputAndNonzeroStatus() async throws {
        let chat = ChatSession()
        XCTAssertFalse(chat.attachFailure(output: "Success", status: 0))
        XCTAssertTrue(chat.attachFailure(output: "zsh: permission denied", status: 126))
        XCTAssertEqual(chat.draft, "")
        XCTAssertNil(chat.takeQuestion(excerpt: "New terminal output"))
        chat.keepReviewedAttachment()
        XCTAssertEqual(chat.draft, "Why did this command fail?")
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "New terminal output")),
            [
                "question": "Why did this command fail?", "failed_command_output": "zsh: permission denied",
                "exit_status": "126",
            ])
        XCTAssertEqual(chat.messages.last?.attachmentKind, .failure(status: 126))

        chat.draft = "My own error question"
        chat.attachFailure(output: "", status: 1)
        chat.keepReviewedAttachment()
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "New terminal output")),
            ["question": "My own error question", "failed_command_output": "", "exit_status": "1"])
    }

    @MainActor
    func testSelectionOverridesRecentOutputWhenEnabled() async throws {
        let chat = ChatSession()
        chat.share = true
        chat.preview = "Previously frozen text"
        chat.draft = "Explain this"
        XCTAssertTrue(chat.attachSelection("selected line"))
        chat.keepReviewedAttachment()
        let request = try question(chat.takeQuestion(excerpt: "Unrelated output"))
        XCTAssertEqual(request, ["question": "Explain this", "selected_terminal_text": "selected line"])
        XCTAssertTrue(chat.share)
        XCTAssertNil(chat.nextAttachment)
        chat.draft = "Follow-up"
        let next = try question(chat.takeQuestion(excerpt: "Another change"))
        XCTAssertTrue(next.values.contains("Previously frozen text"))
    }

    func testCompletionNotificationsRequireOptInTimeAndAnAwayPane() {
        let threshold = CommandCompletionAlerts.defaultThreshold
        XCTAssertEqual(threshold, 30)
        XCTAssertTrue(
            CommandCompletionAlerts.shouldNotify(elapsed: 30, isAway: true, enabled: true, threshold: threshold)
        )
        XCTAssertFalse(
            CommandCompletionAlerts.shouldNotify(
                elapsed: 29.9, isAway: true, enabled: true, threshold: threshold))
        XCTAssertFalse(
            CommandCompletionAlerts.shouldNotify(
                elapsed: 100, isAway: false, enabled: true, threshold: threshold))
        XCTAssertFalse(
            CommandCompletionAlerts.shouldNotify(
                elapsed: 100, isAway: true, enabled: false, threshold: threshold))
        XCTAssertFalse(
            CommandCompletionAlerts.shouldNotify(elapsed: 50, isAway: true, enabled: true, threshold: 60))
    }

    @MainActor
    func testReviewedSelectionReplacesAllRecentOutputForOneQuestion() async throws {
        let chat = ChatSession()
        chat.draft = "What does this mean?"
        chat.preview = "Previously reviewed output"
        chat.share = false
        let selection = "  Just this line 🌱\n"

        XCTAssertTrue(chat.attachSelection(selection))
        XCTAssertFalse(chat.attachSelection("Another selection"))
        XCTAssertEqual(chat.draft, "What does this mean?")
        XCTAssertNil(chat.takeQuestion(excerpt: "Unreviewed output"))
        chat.keepReviewedAttachment()
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "Unreviewed output")),
            ["question": "What does this mean?", "selected_terminal_text": selection])
        XCTAssertEqual(chat.messages.last?.attachment, selection)
        XCTAssertEqual(chat.messages.last?.attachmentKind, .selection)
        XCTAssertNil(chat.nextAttachment)
        XCTAssertFalse(chat.share)

        chat.draft = "Follow-up"
        XCTAssertEqual(try question(chat.takeQuestion(excerpt: "Unreviewed output")), ["question": "Follow-up"])
    }

    @MainActor
    func testRemovingSelectionWithholdsRecentUntilFollowingQuestion() async throws {
        let chat = ChatSession()
        chat.draft = "Question"
        chat.attachSelection("Original")
        chat.keepReviewedAttachment()
        chat.attachSelection("Replacement")
        chat.cancelAttachmentReview()
        XCTAssertEqual(chat.nextAttachment?.text, "Original")

        chat.removeNextAttachment()
        XCTAssertTrue(chat.share)
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "First command output")), ["question": "Question"])
        XCTAssertNil(chat.messages.last?.attachment)
        chat.draft = "Follow-up"
        XCTAssertEqual(
            try question(chat.takeQuestion(excerpt: "Second command output")),
            ["question": "Follow-up", "recent_terminal_output": "Second command output"])
    }

    @MainActor
    func testProposalCanOnlyBeAppliedToItsOriginalShellSession() async {
        let chat = ChatSession()
        let current = UUID()
        chat.messages = [
            ChatMessage(user: false, text: "Earlier reply", command: "pwd", shellSessionID: UUID()),
            ChatMessage(user: false, text: "Unbound reply", command: "ls"),
        ]
        for message in chat.messages {
            for action in [ProposalAction.insert, .run] {
                chat.applyProposal(message.id, in: current, action: action) { _, _, _ in
                    XCTFail("A command outside the active shell session reached the shell")
                }
            }
        }
        XCTAssertTrue(chat.messages.allSatisfy { $0.proposal.pending == nil })
    }

    @MainActor
    func testRunClaimSurvivesRemountAndLostAcknowledgement() async {
        let chat = ChatSession()
        let session = UUID()
        let message = ChatMessage(
            user: false, text: "Check the folder", command: "pwd", shellSessionID: session)
        chat.messages = [message]
        let separateChat = ChatSession()
        separateChat.messages = [message]
        var finish: ((Bool) -> Void)?
        chat.applyProposal(message.id, in: session, action: .run) { command, run, callback in
            XCTAssertEqual(command, "pwd")
            XCTAssertTrue(run)
            finish = callback
        }
        XCTAssertEqual(chat.messages[0].proposal.pending, .run)
        XCTAssertNil(separateChat.messages[0].proposal.pending)
        chat.applyProposal(message.id, in: session, action: .run) { _, _, _ in
            XCTFail("A second Run reached a pending proposal")
        }
        finish?(false)
        XCTAssertNil(chat.messages[0].proposal.pending)
        XCTAssertEqual(chat.messages[0].proposal.run, .unconfirmed)
        chat.applyProposal(message.id, in: session, action: .run) { _, _, _ in
            XCTFail("An unconfirmed Run reached the shell twice")
        }
        chat.applyProposal(message.id, in: session, action: .insert) { _, run, callback in
            XCTAssertFalse(run)
            callback(true)
        }
        XCTAssertEqual(chat.messages[0].proposal.run, .unconfirmed)
    }

    @MainActor
    func testRejectedRunBeforeDispatchCanRetry() async {
        let chat = ChatSession()
        let session = UUID()
        let message = ChatMessage(
            user: false, text: "Check the folder", command: "pwd", shellSessionID: session)
        chat.messages = [message]
        chat.applyProposal(message.id, in: session, action: .run) { _, _, callback in callback(false) }
        XCTAssertNil(chat.messages[0].proposal.pending)
        XCTAssertEqual(chat.messages[0].proposal.run, .available)
        chat.applyProposal(message.id, in: session, action: .run) { _, _, callback in callback(true) }
        XCTAssertEqual(chat.messages[0].proposal.run, .submitted)
    }

    @MainActor private func question(_ payload: AgentRequest?) throws -> [String: String] {
        try JSONDecoder().decode(
            [String: String].self, from: Data(CodexProvider.encode(XCTUnwrap(payload)).utf8))
    }
}
