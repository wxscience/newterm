import SwiftUI

extension Notification.Name {
    static let revealCommand = Notification.Name("NewTerm.revealCommand")
}

struct CommandFeedback: View {
    @ObservedObject var shell: Shell
    let p: Palette
    let explain: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            if shell.commandRunning {
                Label("Running", systemImage: "hourglass").foregroundStyle(p.key.tint)
            } else if let result = shell.lastResult {
                let failed = !result.interrupted && result.status != 0
                let icon = result.interrupted ? "pause.circle" : failed ? "xmark.circle" : "checkmark.circle"
                Label(Self.duration(result.duration), systemImage: icon)
                    .foregroundStyle(
                        result.interrupted ? p.muted.tint : failed ? p.warning.tint : p.success.tint
                    )
                    .help(result.interrupted ? "Interrupted" : "Exit status \(result.status)")
                if failed {
                    Button(action: explain) {
                        HStack(spacing: 5) {
                            Image(systemName: "diamond.inset.filled")
                            Text("Explain exit \(result.status)")
                        }.foregroundStyle(p.warning.tint)
                            .padding(.horizontal, 8).frame(height: 27)
                            .background(p.warning.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).help(
                        "Review recent output before asking \(Providers.current.displayName)")
                }
            } else {
                Label("zsh", systemImage: "terminal").foregroundStyle(p.muted.tint)
            }
        }
        .fixedSize()
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
    }

    static func duration(_ value: Double) -> String {
        if value < 1 { return "\(Int((value * 1000).rounded())) ms" }
        if value < 60 { return String(format: "%.1f s", value) }
        return String(
            format: "%.0fm %02.0fs", floor(value / 60), floor(value.truncatingRemainder(dividingBy: 60)))
    }
}

struct AlertButton: View {
    let p: Palette
    @AppStorage(CommandCompletionAlerts.enabledKey) private var enabled = true
    @AppStorage(CommandCompletionAlerts.thresholdKey) private var threshold = CommandCompletionAlerts
        .defaultThreshold
    @State private var show = false
    @State private var permission = true

    var body: some View {
        Button {
            show.toggle()
        } label: {
            Image(systemName: enabled && permission ? "bell" : "bell.slash")
                .frame(width: 28, height: 28).foregroundStyle(p.muted.tint)
        }
        .buttonStyle(.plain).accessibilityLabel("Command notifications").help("Command notifications")
        .popover(isPresented: $show, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Command notifications").font(.headline)
                Toggle("Notify me when I’m away from the pane", isOn: $enabled)
                    .onChange(of: enabled) {
                        if enabled { request() } else { CommandCompletionAlerts.shared.disable() }
                    }
                Stepper(
                    "Commands lasting at least \(threshold) seconds", value: $threshold, in: 5...3600, step: 5
                )
                .monospacedDigit().disabled(!enabled)
                if enabled && !permission {
                    Text(
                        "Allow NewTerm alerts in System Settings → Notifications. Results also appear in the status bar."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Alerts show the result and elapsed time. Click one to return to the pane.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(18).frame(width: 333)
                .task { permission = await CommandCompletionAlerts.shared.authorized() }
        }
        .task {
            #if !NEWTERM_SMOKE
                if enabled { request() }
            #endif
        }
    }

    private func request() {
        Task { permission = await CommandCompletionAlerts.shared.requestPermission() }
    }
}
