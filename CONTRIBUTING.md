# Contributing to NewTerm

Build on an Apple silicon Mac with Swift tools 6.2 or later. Run `./Scripts/package.sh` for the complete app. See [the setup guide](README.md#build-from-source).

## Check a change

From the repository root run the following in a logged-in macOS desktop session. The Python checks use Python 3.9 or later.

```sh
swift test -c release --force-resolved-versions
python3 Scripts/check-shell.py
python3 Scripts/check-provider.py
./Scripts/check-app.sh
```

The shell check drives a disposable zsh through a pseudoterminal. The provider check runs a local stand-in for the Codex CLI and covers the handshake, disabling an example MCP server, and two questions with different sharing settings. The app check uses temporary projects, simulated notifications and synthetic chat. Its window captures are under `.build/`. Rerun `./Scripts/package.sh` after the app check to rebuild the regular executable.

An **optional live check** sends two synthetic questions using your signed-in Codex account. It may use account quota. The commands above do not run it.

```sh
mkdir -p .build
swiftc -parse-as-library Sources/NewTerm/ChatSession.swift Sources/NewTerm/CodexProvider.swift \
  Scripts/CheckCodex.swift -o .build/check-codex
.build/check-codex --live
```

## Add a sidebar provider

The extension point is a Swift protocol. NewTerm ships with Codex as the only built-in provider. Provider selection is a source change and a rebuild. NewTerm has no runtime plug-in loader.

1. Add a Swift file under `Sources/NewTerm/` that conforms to [AgentProvider](Sources/NewTerm/ChatSession.swift). Give it a short display name for menus and keep availability checks local. Return `.unavailable("…")` with a useful setup step if the executable is missing.
2. Set `Providers.current` in `ChatSession.swift` to your type, for example `ExampleProvider.self`. Rebuild. The sidebar, menus and terminal selection action use the provider name.
3. Add tests that inject `ChatSession(provider: ExampleProvider.self)`. Check an unavailable installation, two simultaneous panes, cancellation, late replies, errors, and a restarted shell. See the [mock provider tests](Tests/NewTermTests/AgentProviderTests.swift).

This minimal provider answers locally. It makes no network requests and proposes no commands.

```swift
@MainActor
final class ExampleProvider: AgentProvider {
    static let displayName = "Example"
    static let availability: AgentAvailability = .ready

    func send(_ request: AgentRequest, emit: @escaping @MainActor (AgentEvent) -> Void) {
        let text = request.attachment == nil ? "Question only." : "One excerpt attached."
        emit(.reply(Suggestion(answer: text, command: "")))
    }

    func cancel() {}
    func disconnect() {}
}
```

### Conversation lifecycle

Each pane has its own `ChatSession`. The first question creates a provider. The provider owns one conversation, which it can reuse across questions. Start any transport lazily and keep blocking work off the main actor. Emit optional `.status` updates and then exactly one `.reply` or `.failure` per turn. Make cancellation and cleanup safe to repeat. A timeout, error, reset or closed pane disconnects the provider. Old callbacks cannot update the next conversation.

`AgentRequest` contains the question and at most one reviewed selection, failure excerpt with status, or recent excerpt. Do not read additional terminal output, files, history or credentials. Leave shell access, context selection and execution approval to NewTerm. Return plain text plus one optional command. The common layer validates command shape and ties controls to the originating shell session. A syntactically valid command can still be destructive, so the user decides whether to run it.

The [Codex adapter](Sources/NewTerm/CodexProvider.swift) is an example of a persistent local process. Keep login, protocol details, model lookup and provider-specific errors inside your adapter. Use the user’s own authentication mechanism. Never log prompts, excerpts or sign-in details.

## Prepare a release

- Confirm the app version in `Resources/Info.plist`. Review the Git tree, author details, pinned versions and third-party licenses. Keep personal paths, credentials, settings, history, backups, build output and logs out of commits. Use synthetic examples in reports and screenshots.
- Run the checks above from a clean copy and build the regular app. Verify its arm64 architecture, deployment target, ad hoc signature and included resources. Open the extracted bundle with a clean home and no configured provider.
- In a clean checkout of the release commit with dependencies resolved, run `python3 Scripts/source-archive.py`. It exports Git objects at HEAD plus the pinned library sources, build plugin and notices. It omits upstream example projects, documentation assets and test fixtures. Check `./Scripts/package.sh --offline` in the extracted archive. The offline manifest targets only the macOS app and SwiftTerm library, generator and plugin.
- Package `dist/NewTerm.app` using `ditto -c -k --keepParent --norsrc --noextattr --noacl`. Check both archives for private data and metadata. Pair them with SHA-256 checksums on the same tag. Include the first-launch warning from the README and verify the public downloads.

To regenerate the icon, create an empty `.iconset` directory under `.build`, pass its path to `swift Scripts/Icon.swift` and use `iconutil -c icns` to produce `Resources/NewTerm.icns`.

Submit a focused pull request with the checks you ran. Contributions to NewTerm use [GPL-3.0-only](LICENSE). Preserve the original licenses and attribution for third-party code and fonts.
