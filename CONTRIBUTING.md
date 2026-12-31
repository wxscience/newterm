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
- For ad hoc distribution, package `dist/NewTerm.app` using `ditto -c -k --keepParent --norsrc --noextattr --noacl` and include the first-launch warning from the README. For Developer ID distribution, use the [signing instructions](#sign-and-notarize-a-mac-release) below.
- Check both archives for private data and metadata. Pair them with SHA-256 checksums on the same tag. Match the README and release notes to that release's actual signing status. Verify the public downloads.

## Sign and notarize a Mac release

Normal builds stay ad hoc. Developer ID distribution identifies the signing person or organization and their Team ID in the app. Confirm the intended identity before publishing.

1. The Account Holder can create a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) in Xcode under **Settings → Accounts → team → Manage Certificates → +**. If you already have an identity on another Mac, import it with its private key. A downloaded certificate alone only works on a Mac with the matching key.
2. If Xcode reports a role error, check the team, membership status and pending agreements at [Apple Developer](https://developer.apple.com/account/). You can also create the certificate on the website with a [certificate signing request](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/) generated on the signing Mac.
3. In a private terminal session, run `xcrun notarytool store-credentials NewTerm`. Follow the interactive prompts for your Apple Account, Team ID and an [app-specific password](https://support.apple.com/en-us/102654). Keep private keys and credentials out of chat, source control and shell history.

From a clean checkout of the release commit, run the following. The check queries Apple's notarization history to validate the Keychain profile and discards the response. The submit step sends the signed app to Apple.

```sh
./Scripts/notarize.sh --check
./Scripts/package.sh
python3 Scripts/source-archive.py
./Scripts/notarize.sh --submit
```

If you have multiple identities, set `NEWTERM_SIGNING_IDENTITY` to the certificate fingerprint from `security find-identity -v -p codesigning`. Set `NEWTERM_NOTARY_PROFILE` to reuse a different Keychain profile.

The script signs a copy of the regular app with the hardened runtime and a secure timestamp. It waits for Apple's acceptance, staples the ticket, extracts the final ZIP and checks the signature, ticket and Gatekeeper result. Distribute the verified `dist/NewTerm-<version>-arm64-notarized.zip` alongside the matching source archive. Generate fresh checksums for both. For a rejected submission, use the submission ID to [inspect Apple's log](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

### Optional GitHub Actions workflow

Local signing keeps the private key on your Mac. The [manual workflow](.github/workflows/notarize.yml) requires a separate decision to entrust GitHub with signing credentials. Configure an environment named `macos-signing` restricted to `main`, require review and inspect the commit before approving the signing job. Use [GitHub environment secrets](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications) for the following values.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the password-protected Developer ID Application identity exported with its private key |
| `DEVELOPER_ID_P12_PASSWORD` | Export password |
| `ASC_KEY_BASE64` | Base64 of the App Store Connect team API key file for notarization |
| `ASC_KEY_ID` and `ASC_ISSUER_ID` | Key ID and issuer ID for that team key |

Run **Prepare notarized Mac release** on `main` from the Actions tab. Build and signing run on separate hosted Macs. The workflow outputs a `notarized-release` artifact for review. Publishing to a GitHub release is a separate step.

## Other contributions

To regenerate the icon, create an empty `.iconset` directory under `.build`, pass its path to `swift Scripts/Icon.swift` and use `iconutil -c icns` to produce `Resources/NewTerm.icns`.

Submit a focused pull request with the checks you ran. Contributions to NewTerm use [GPL-3.0-only](LICENSE). Preserve the original licenses and attribution for third-party code and fonts.
