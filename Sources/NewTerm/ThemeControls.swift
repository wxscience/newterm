import SwiftUI

struct AppearanceOptions: Codable, Equatable {
    var base: Int?
    var panel: Int?
    var bar: Int?
    var accent: Int?
    var glow = 1.0
    var opacity = 1.0
}

@MainActor
final class AppearanceSettings: ObservableObject {
    static let shared = AppearanceSettings()
    private static let key = "appearanceOptions"
    private let defaults: UserDefaults
    @Published private var presets: [String: AppearanceOptions] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
            let presets = try? JSONDecoder().decode([String: AppearanceOptions].self, from: data)
        {
            self.presets = presets
        }
    }

    func options(for preset: String) -> AppearanceOptions { presets[preset] ?? AppearanceOptions() }

    func update<Value>(_ path: WritableKeyPath<AppearanceOptions, Value>, to value: Value, for preset: String) {
        var options = options(for: preset)
        options[keyPath: path] = value
        guard options != presets[preset] else { return }
        presets[preset] = options
        persist()
    }

    func reset(_ preset: String) {
        presets.removeValue(forKey: preset)
        persist()
    }

    private func persist() {
        if let bytes = try? JSONEncoder().encode(presets) { defaults.set(bytes, forKey: Self.key) }
    }
}

@MainActor
struct ThemeControls: View {
    @ObservedObject var appearance: AppearanceSettings
    let preset: String
    let p: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Backgrounds").font(.caption).foregroundStyle(.secondary)
                Spacer()
                picker("Terminal", path: \.base, current: p.base)
                picker("Sidebar", path: \.panel, current: p.panel)
                picker("Chrome", path: \.bar, current: p.bar)
            }
            ColorPicker("Accent", selection: color(\.accent, current: p.accent), supportsOpacity: false)
            control("Glow", path: \.glow, range: 0...1.5)
            control("Background opacity", path: \.opacity, range: 0.3...1)
            Button("Reset preset appearance") { appearance.reset(preset) }
                .buttonStyle(ActionButton(p: p.foregrounds(on: p.bar)))
                .disabled(appearance.options(for: preset) == AppearanceOptions())
        }
        .font(.system(size: 12))
    }

    private func picker(_ label: String, path: WritableKeyPath<AppearanceOptions, Int?>, current: Int)
        -> some View
    {
        VStack(spacing: 3) {
            ColorPicker(label, selection: color(path, current: current), supportsOpacity: false)
                .labelsHidden()
                .help(label)
                .accessibilityLabel("\(label) background")
            Text(label).font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private func color(_ path: WritableKeyPath<AppearanceOptions, Int?>, current: Int) -> Binding<Ink> {
        Binding(
            get: { (appearance.options(for: preset)[keyPath: path] ?? current).tint },
            set: { value in
                guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
                let channels = [color.redComponent, color.greenComponent, color.blueComponent].map {
                    Int((min(max($0, 0), 1) * 255).rounded())
                }
                let result = (channels[0] << 16) | (channels[1] << 8) | channels[2]
                appearance.update(path, to: result, for: preset)
            })
    }

    private func control(
        _ name: String, path: WritableKeyPath<AppearanceOptions, Double>, range: ClosedRange<Double>
    ) -> some View {
        let value = Binding(
            get: { appearance.options(for: preset)[keyPath: path] },
            set: { appearance.update(path, to: $0, for: preset) })
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name)
                Spacer()
                Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.05).accessibilityLabel(name)
        }
    }
}
