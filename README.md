# NewTerm

A native Swift terminal for Apple silicon Macs. Run zsh in tabs or split panes, open a live Markdown preview by clicking a filename, and ask Codex about an error without leaving your prompt. Each pane has its own sidebar. The terminal works without an AI account.

[Download the notarized Mac app](https://github.com/wxscience/newterm/releases/download/v2.0.0/NewTerm-2.0.0-arm64-notarized.zip) · [Get the full source](https://github.com/wxscience/newterm/releases/download/v2.0.0/NewTerm-2.0.0-source.tar.gz) · [Release notes and checksums](https://github.com/wxscience/newterm/releases/tag/v2.0.0)

**NewTerm 2.0.0 requires macOS 14 or later on Apple silicon.** The recommended ZIP is signed with Developer ID and includes Apple’s notarization ticket. You can also [build from source](#build-from-source).

![NewTerm in Overdrive showing a sample zsh permission error and a suggested command awaiting approval](Docs/NewTerm.png)

## Get started

1. Download the [notarized ZIP](https://github.com/wxscience/newterm/releases/download/v2.0.0/NewTerm-2.0.0-arm64-notarized.zip). To verify it, save the [matching checksum](https://github.com/wxscience/newterm/releases/download/v2.0.0/NewTerm-2.0.0-arm64-notarized.zip.sha256) in the same folder and run `shasum -a 256 -c NewTerm-2.0.0-arm64-notarized.zip.sha256` there.
2. Unzip it, drag **NewTerm.app** into Applications and open it. If macOS blocked the original ad hoc build, quit NewTerm and replace that copy with the notarized app. The fonts are private to the app.
3. The first window opens a login zsh in your home folder. Try **⌘P** to find an action, **⌘D** to split the window, or **⌘2** to browse files. Click **Overdrive** in the bottom bar to try Ion Blue, Blackout and the other presets.

**Before asking Codex** review the Recent output toggle. It starts on in each new pane. [See what gets shared](#asking-codex).

## Build from source

Use an Apple silicon Mac with Xcode 26 or newer and Swift tools 6.2 or newer. Check the active toolchain with `swift --version`. NewTerm targets macOS 14. The release was built with Xcode 27.3 and Swift 6.4.4.

The [full source archive](https://github.com/wxscience/newterm/releases/download/v2.0.0/NewTerm-2.0.0-source.tar.gz) includes pinned library sources under `Dependencies/`. After downloading it, run these commands from the download folder to build without fetching packages.

```sh
tar -xzf NewTerm-2.0.0-source.tar.gz
cd NewTerm-2.0.0
./Scripts/package.sh --offline
open dist/NewTerm.app
```

For a Git checkout, Swift Package Manager fetches the revisions in `Package.resolved` on the first build. GitHub’s automatically generated source ZIP and tarball also use this build path.

```sh
git clone --branch v2.0.0 https://github.com/wxscience/newterm.git
cd newterm
./Scripts/package.sh
open dist/NewTerm.app
```

Both commands create a local ad hoc signed bundle in `dist/`. They leave Applications and your dotfiles alone. Use the bundle to get the shell integration, icon and typefaces.

## Connect Codex

1. Install the [Codex CLI](https://learn.chatgpt.com/docs/codex/cli) if needed. With Homebrew, use `brew install --cask codex`.
2. Run `codex login` in a terminal and follow the [sign-in prompts](https://learn.chatgpt.com/docs/auth). Check `codex login status`. NewTerm uses your own CLI sign-in.
3. Press **⌘1** in NewTerm, review the output setting, type a question and press Return. For a first test, turn sharing off and ask “How do I list the files in this folder?”

NewTerm starts a local [Codex App Server](https://learn.chatgpt.com/docs/app-server) and exchanges JSON messages over standard input and output. The sidebar disables MCP servers, shell tools, hooks and web search. It uses an ephemeral, read-only thread. Questions and included excerpts go to the configured Codex service. There is no MCP setup step.

Codex is the first built-in sidebar provider. You can run other command-line agents directly in zsh under their own permissions. Developers can [add a sidebar provider](CONTRIBUTING.md#add-a-sidebar-provider) and rebuild.

<details>
<summary>Codex missing or unable to connect?</summary>

Run `codex --version` and `codex login status`. The adapter was checked against CLI 0.153.4. If NewTerm cannot verify the restricted settings, update the CLI and retry.

NewTerm checks `NEWTERM_CODEX_PATH` in the app’s environment, then the `CodexExecutable` preference. An explicit override must point to a trusted executable by absolute path. Without an override it checks these locations in order.

- `/opt/homebrew/bin/codex`
- `/usr/local/bin/codex`
- `~/.local/bin/codex`
- `/Applications/Codex.app/Contents/Resources/codex`
- `/Applications/ChatGPT.app/Contents/Resources/codex-cli/codex`

For a custom installation, check `command -v codex` and use its absolute path in the following command. Quit and relaunch NewTerm to apply the change.

```sh
defaults write local.newterm.mac CodexExecutable -string /absolute/path/to/codex
```

Run `defaults delete local.newterm.mac CodexExecutable` to restore automatic discovery. NewTerm does not search the current project or read the interactive shell’s PATH to find a provider.

</details>

## Keyboard shortcuts

| Shortcut | What it does |
| --- | --- |
| ⌘N / ⌘T | Open a window / add a terminal tab |
| ⌘D | Split the current tab into two panes, then switch between them |
| ⇧⌘[ / ⇧⌘] | Move to the previous / next tab |
| ⇧⌘W | Close the active pane |
| ⌘1 / ⌘2 / ⌘3 / ⌘4 | Show Codex / Files / Preview / Git |
| ⌘K | Toggle Codex or return to it from another sidebar tab |
| ⌘O | Choose a file for Preview |
| ⌘L | Focus the terminal |
| ⌘P | Open the command palette |
| ⌘= / ⌘− / ⌘0 | Enlarge / shrink / reset terminal text |

Click a pane or its header to activate it. Drag the divider to resize a split. Each pane keeps its own shell, Codex conversation, unsent draft, sidebar, file browser and preview. New tabs and splits start in the active shell’s last confirmed directory. Hidden panes keep running. Closing a pane ends its shell and discards its chat.

NewTerm reads your normal zsh startup files and adds hooks for this session. Your dotfiles stay unchanged. Use **Terminal → Use Original zsh Prompt in New Shells** to keep your usual prompt.

## Working with files and Git

**Files** follows the folder reported by zsh. Browse without moving the shell. Click **Follow terminal** to return, or **Change terminal folder** to make the shell enter the displayed directory. That button needs an empty prompt. Paths too long for the shell bridge can still be entered manually.

**Preview** opens when you single-click a supported local filename in the terminal or Files. Try `ls` in this project and click `README.md`. Drag and double-click still select text. Full-screen programs and programs handling the mouse retain their own controls. For spaced names, click near the extension. NewTerm offers a picker if a relative path is ambiguous.

Save the file in your editor for a live refresh. Markdown keeps your reading position when possible. It renders locally without running scripts or downloading images. Web links open in your browser. The other readers support highlighted source with line numbers, expandable JSON, scrollable CSV, zoomable images and PDFs. Size limits are 4 MB for source, JSON and CSV, 32 MB for images, and 64 MB for PDFs. CSV displays up to 5,000 rows and 100 columns.

**Git** shows the current branch and changes in the shell’s repository. Select a file under Staged or Unstaged to inspect that diff. A file can appear in both lists. The dashboard refreshes after a command finishes while visible and when you reopen it. Use the refresh arrow for changes made in another app. It uses the Mac’s Git executable and provides read-only controls.

![A live Markdown preview beside a sample shell in Ion Blue](Docs/Preview.png)

Both screenshots use a disposable project and synthetic chat messages.

## Asking Codex

Opening the sidebar sends nothing. The arrow sends your question. The pencil starts a fresh chat. NewTerm holds the conversation in memory. Earlier turns can influence follow-ups, even after you switch sharing off. Shell history settings and the provider’s data policies still apply.

- **Recent output** starts on and includes up to 45 terminal rows and 5,000 characters with a question. Click it to review and freeze the excerpt or turn it off. Check for secrets, unfinished input and text from earlier commands. **Use this output** attaches that snapshot and enables Recent output for later questions in the same pane. **Exclude** turns sharing off.
- **Ask Codex** is available when you select terminal text and right-click. Review it, choose **Attach selection**, and send your question. Only the selection is added as new terminal context for that message. Removing the attachment also excludes recent output for that question. Your normal setting resumes afterward.
- **Explain exit** appears on a failed command. Review the captured excerpt and exit status before sending. The excerpt can include earlier commands and output. Select just the error instead if you need a narrower excerpt.

Opening a preview, searching history and viewing a diff never send those items to Codex. Text printed into the terminal can be included with a later question.

Read each suggestion before approving it. **Copy** uses the clipboard. **Insert** places a command at the prompt for editing. **Run once** submits it with your account privileges. Insert and Run once need the original shell session at an empty prompt. Restarting a shell disables its old suggestions.

## Finding and reusing commands

Use **⌘P**, then ↑, ↓ and Return to open a result. Escape goes back or closes the palette. Selecting a saved or historical command opens a review with Copy, Insert and Run once. Only single-line commands up to 460 bytes with supported characters can be submitted through these controls.

- **Save a command** gives a command a name. You can also use **Save as** on a history result. Saved commands are stored in local app preferences in plain text. Keep passwords and tokens out of them.
- **zsh history** searches locally at an empty prompt. Try a literal fragment or a description such as “compress a video”. Ranking uses words and common tool descriptions, with up to 30 results. Availability depends on zsh’s retained history, configured history file and exclusions. Other shells’ unsaved commands are unavailable. A private temporary snapshot is removed after reading.
- **Files** searches previewable filenames beneath the shell folder. Search examines up to 8,000 entries and eight levels, skips hidden files, symbolic links and common build or private folders, and returns up to 60 matches. Use ⌘O for a specific file outside that search.

## Command results and appearance

The bottom bar shows the latest foreground command’s time and result. Timing ends when zsh returns to the prompt. A background job launched with `&` can continue beyond that point. The skyline reacts to work and errors, and respects Reduce Motion.

The bell controls completion notifications. By default, commands lasting at least 30 seconds can alert you when another pane, tab, window or app is active at completion. Interrupted and suspended commands stay quiet. Alerts include the result, elapsed time and location, with command text and output omitted. Click to return to the original live shell. If needed, allow NewTerm under **System Settings → Notifications**.

Click the theme name at bottom right for six presets, fonts, text size, skyline visibility and optional Mac-wide CPU, memory and network readings. The arrows show download and upload rates, or combined traffic in compact layouts. **Customize** adjusts accent, backgrounds, glow and opacity for the selected preset. **Reset preset appearance** restores that preset.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md) for testing, the provider interface and release checks. [NewTerm’s code is licensed under GNU GPL version 3 only](LICENSE) (GPL-3.0-only).

The terminal uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). [Third-party notices](Licenses/) include SwiftTerm, Ghostty, Unicode, Swift Argument Parser, swift-png and h. Azeret Mono, Orbitron, JetBrains Mono, IBM Plex Mono and Space Mono come from [Google Fonts](https://github.com/google/fonts) under their [bundled font licenses](Resources/Fonts/). The skyline and app icon are drawn in Swift.
