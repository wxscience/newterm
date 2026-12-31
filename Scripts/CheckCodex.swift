import Foundation

/// Optional live test. Sends only the synthetic example and follow-up below.
@main
struct CheckCodex {
    @MainActor
    static func main() async {
        if Array(CommandLine.arguments.dropFirst()) != ["--live"] {
            guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--fixture",
                CodexProvider.executable?.path == CommandLine.arguments[2]
            else {
                print("Choose --live to send two synthetic questions to your Codex account.")
                exit(3)
            }
        }
        let client = ChatSession(provider: CodexProvider.self)
        client.draft = "Why did this fail? Suggest one command to inspect script permissions. Do not run it."
        client.ask(excerpt: "% ./build.sh\nzsh: permission denied: ./build.sh")
        while client.working { try? await Task.sleep(nanoseconds: 150_000_000) }
        guard let answer = client.messages.last, !answer.failed else {
            print(client.messages.last?.text ?? "No reply")
            exit(1)
        }
        print("Reply:", answer.text, "Suggestion:", answer.command)
        client.share = false
        client.draft = "What was the script's filename? Reply only with its name."
        client.ask(excerpt: "Must not be shared")
        while client.working { try? await Task.sleep(nanoseconds: 150_000_000) }
        print("Follow-up:", client.messages.last?.text ?? "missing")
        client.disconnect()
        guard Suggestion.valid(answer.command), client.messages.last?.text.contains("build.sh") == true else {
            exit(2)
        }
    }
}
