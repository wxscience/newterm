import SwiftUI

struct StatusBar: View {
    let pane: Pane
    @ObservedObject var shell: Shell
    let p: Palette
    let family: String
    @Binding var theme: String
    @Binding var typeface: String
    @Binding var size: Double
    @Binding var artwork: Bool
    @Binding var open: Bool
    @ObservedObject private var appearance = AppearanceSettings.shared
    @State private var panel = 0
    @AppStorage("showStats") private var showStats = true

    var body: some View {
        HStack(spacing: 12) {
            CommandFeedback(shell: shell, p: p, explain: pane.explain)
            Spacer(minLength: 4)
            if showStats { StatsStrip(p: p) }
            AlertButton(p: p)
            p.edge.tint.frame(width: 1, height: 16)
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 7) {
                    HStack(spacing: 2) {
                        p.key.tint.frame(width: 5, height: 13)
                        p.accent.tint.frame(width: 5, height: 13)
                    }.rotationEffect(.degrees(13))
                    Text(p.id).foregroundStyle(p.ink.tint)
                    Text("\(family) \(Int(size))").font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                    Image(systemName: "slider.horizontal.3")
                }.padding(.vertical, 6)
            }
            .buttonStyle(.plain).help("Appearance, font and system stats")
            .accessibilityLabel("Appearance, \(p.id), \(family), \(Int(size)) points")
            .popover(isPresented: $open, arrowEdge: .top) { settings }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(p.muted.tint)
        .padding(.horizontal, 16).frame(height: 42).background(p.bar.tint)
        .overlay(alignment: .top) { p.edge.tint.frame(height: 1) }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Appearance", selection: $panel) {
                Text("Presets").tag(0)
                Text("Customize").tag(1)
            }.pickerStyle(.segmented).labelsHidden()
            if panel == 0 {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                    ForEach(Palette.all) { item in
                        let preset = Palette.named(item.id, appearance: appearance)
                        let colors = preset.foregrounds(on: preset.base)
                        Button {
                            theme = item.id
                        } label: {
                            HStack(spacing: 7) {
                                Circle().fill(colors.key.tint).frame(width: 9, height: 9)
                                Circle().fill(colors.accent.tint).frame(width: 9, height: 9)
                                Text(item.id).font(.system(size: 12, weight: .medium))
                                Spacer()
                                if theme == item.id {
                                    Image(systemName: "checkmark").foregroundStyle(colors.key.tint)
                                }
                            }
                            .foregroundStyle(colors.ink.tint).padding(.horizontal, 11).frame(height: 36)
                            .background(colors.base.tint, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7).stroke(
                                    theme == item.id ? colors.key.tint : colors.edge.tint))
                        }.buttonStyle(.plain)
                    }
                }
                Picker("Typeface", selection: $typeface) {
                    Text("Theme default").tag("")
                    ForEach(Fonts.families, id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Text("Size")
                    Slider(value: $size, in: 10...28, step: 1)
                    Text("\(Int(size)) pt").monospacedDigit()
                }
                Toggle("Show skyline", isOn: $artwork)
                Text("Available in Overdrive, Ion Blue, and Blackout.").font(.caption).foregroundStyle(
                    .secondary)
                Toggle("Show system stats", isOn: $showStats)
            } else {
                Text("Customize \(theme)").font(.headline)
                ThemeControls(appearance: appearance, preset: p.id, p: p)
            }
        }.padding(18).frame(width: 358)
    }
}

private struct StatsStrip: View {
    let p: Palette
    @StateObject private var stats = SystemStats()

    private func rate(_ bytes: Double?) -> String {
        guard let bytes, bytes.isFinite, bytes >= 0 else { return "–" }
        if bytes < 1_000 { return "\(Int(bytes)) B/s" }
        if bytes < 1_000_000 { return "\(Int(bytes / 1_000)) KB/s" }
        return String(format: "%.1f MB/s", bytes / 1_000_000)
    }

    var body: some View {
        let sample = stats.sample
        let cpu = sample?.cpuUsage.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
        let memory =
            sample?.memoryUsedBytes.map { String(format: "%.1f GB", Double($0) / 1_073_741_824) } ?? "–"
        let down = rate(sample?.receiveBytesPerSecond)
        let up = rate(sample?.sendBytesPerSecond)
        let detail = "Mac CPU \(cpu)   Memory used \(memory)   Download \(down)   Upload \(up)"
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                value("CPU", cpu)
                value("MEM", memory)
                value("↓", down)
                value("↑", up)
            }
            HStack(spacing: 8) {
                value("CPU", cpu)
                value("MEM", memory)
                value(
                    "↕",
                    rate(
                        sample.flatMap {
                            guard let received = $0.receiveBytesPerSecond, let sent = $0.sendBytesPerSecond
                            else { return nil }
                            return received + sent
                        }))
            }
            Image(systemName: "waveform.path.ecg")
        }
        .font(.system(size: 11, design: .monospaced))
        .help(detail)
        .accessibilityElement(children: .ignore).accessibilityLabel(detail)
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }

    private func value(_ name: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(p.muted.tint)
            Text(text).foregroundStyle(p.ink.tint)
        }.fixedSize()
    }
}
