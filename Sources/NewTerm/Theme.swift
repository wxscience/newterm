import CoreText
import SwiftTerm
import SwiftUI

typealias Ink = SwiftUI.Color

extension Int {
    var native: NSColor {
        NSColor(
            srgbRed: CGFloat((self >> 16) & 255) / 255, green: CGFloat((self >> 8) & 255) / 255,
            blue: CGFloat(self & 255) / 255, alpha: 1)
    }
    var tint: Ink { Ink(nsColor: native) }
    var ansi: SwiftTerm.Color {
        SwiftTerm.Color(
            red8: UInt16((self >> 16) & 255), green8: UInt16((self >> 8) & 255), blue8: UInt16(self & 255))
    }

    private var luminance: Double {
        let channels = [16, 8, 0].map { shift in
            let component = Double((self >> shift) & 255) / 255
            return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }

    func contrast(with background: Int) -> Double {
        let a = luminance
        let b = background.luminance
        return (Swift.max(a, b) + 0.05) / (Swift.min(a, b) + 0.05)
    }

    fileprivate func mixed(with color: Int, fraction: Double) -> Int {
        [16, 8, 0].reduce(0) { result, shift in
            let source = (self >> shift) & 255
            let target = (color >> shift) & 255
            return result | (Int((Double(source) + Double(target - source) * fraction).rounded()) << shift)
        }
    }

    func readable(on background: Int, ratio: Double = 4.5) -> Int {
        guard contrast(with: background) < ratio else { return self }
        let target = 0xffffff.contrast(with: background) > 0x0.contrast(with: background) ? 0xffffff : 0
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<9 {
            let middle = (lower + upper) * 0.5
            if mixed(with: target, fraction: middle).contrast(with: background) >= ratio {
                upper = middle
            } else {
                lower = middle
            }
        }
        return mixed(with: target, fraction: upper)
    }

    fileprivate var prefersDarkText: Bool { 0x0.contrast(with: self) > 0xffffff.contrast(with: self) }
}

enum Fonts {
    static let families = ["Azeret Mono", "JetBrains Mono", "IBM Plex Mono", "Space Mono", "Menlo"]
    static func register() {
        let folder = Assets.root.appendingPathComponent("Fonts")
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            ?? []
        where url.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
    static func mono(_ family: String, size: Double) -> NSFont {
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
            ?? NSFont(name: family, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func title(_ size: Double) -> Font {
        let face =
            NSFontManager.shared.font(withFamily: "Orbitron", traits: .boldFontMask, weight: 9, size: size)
            ?? NSFont(name: "Orbitron", size: size) ?? .systemFont(ofSize: size, weight: .bold)
        return Font(face)
    }
}

struct Palette: Identifiable {
    let id: String
    let family: String
    let base, panel, bar, edge, ink, muted, key, accent, branch, success, warning, beam: Int
    let skyline: Double
    let glow: Double
    let opacity: Double
    let customColors: Bool
    var visualID: String { "\(id)-\(base)-\(panel)-\(bar)-\(accent)-\(ink)-\(key)" }

    init(
        _ name: String, _ font: String, _ colors: [Int], city: Double = 0, glow: Double = 1,
        opacity: Double = 1,
        customColors: Bool = false
    ) {
        precondition(colors.count == 12)
        id = name
        family = font
        (base, panel, bar, edge) = (colors[0], colors[1], colors[2], colors[3])
        (ink, muted, key, accent) = (colors[4], colors[5], colors[6], colors[7])
        (branch, success, warning, beam) = (colors[8], colors[9], colors[10], colors[11])
        skyline = city
        self.glow = glow
        self.opacity = opacity
        self.customColors = customColors
    }
    static let all = [
        Palette(
            "Overdrive", "Azeret Mono",
            [
                0x0b0618, 0x140d25, 0x201331, 0x493058, 0xfaf3ff, 0xbea9d3, 0x44fff2, 0xff47aa, 0xe2fa63,
                0x5af3cc, 0xff8293, 0x7935ff,
            ], city: 0.66),
        Palette(
            "Ion Blue", "JetBrains Mono",
            [
                0x020d26, 0x061836, 0x0a2353, 0x1b4483, 0xe3f6ff, 0x98b9e4, 0x53dfff, 0x6392ff, 0x9dbaff,
                0x52f4ec, 0xffac98, 0x154fff,
            ], city: 0.72),
        Palette(
            "Blackout", "IBM Plex Mono",
            [
                0x000000, 0x07080a, 0x111115, 0x25242d, 0xd4d6df, 0x9896a7, 0xada0ea, 0x88bac3, 0xa9a9b7,
                0x8db8af, 0xe89d9e, 0x252631,
            ], city: 0.08),
        Palette(
            "Neon Tokyo", "JetBrains Mono",
            [
                0x0b0b1a, 0x111124, 0x17172d, 0x333453, 0xe7eaff, 0xa5a7cb, 0x52f2ed, 0xff69b6, 0xba99ff,
                0x78f3af, 0xff899b, 0x8045c6,
            ]),
        Palette(
            "Phosphor", "IBM Plex Mono",
            [
                0x06120e, 0x0a1a13, 0x102319, 0x254c38, 0xd3f7df, 0x96bca7, 0x64fb99, 0xd2fa6c, 0x4be8be,
                0x8efda7, 0xffc673, 0x2f7945,
            ]),
        Palette(
            "Afterglow", "Space Mono",
            [
                0x1c1020, 0x241428, 0x301a30, 0x55314a, 0xffefe6, 0xccabbf, 0xffb26d, 0xff739e, 0xf095ff,
                0xf4de82, 0xff98a1, 0x963f77,
            ]),
    ]
    static func named(_ name: String) -> Self { all.first { $0.id == name } ?? all[0] }

    @MainActor
    static func named(_ name: String, appearance: AppearanceSettings) -> Self {
        let preset = named(name)
        let options = appearance.options(for: preset.id)
        return Self(
            preset.id, preset.family,
            [
                options.base ?? preset.base, options.panel ?? preset.panel, options.bar ?? preset.bar,
                preset.edge,
                preset.ink, preset.muted, preset.key, options.accent ?? preset.accent, preset.branch,
                preset.success, preset.warning, preset.beam,
            ], city: preset.skyline, glow: options.glow, opacity: options.opacity,
            customColors: [options.base, options.panel, options.bar, options.accent].contains { $0 != nil })
    }

    func foregrounds(on background: Int) -> Self {
        guard customColors else { return self }
        let foregrounds =
            [ink.readable(on: background, ratio: 10), muted.readable(on: background, ratio: 6)]
            + [key, accent, branch, success, warning].map { $0.readable(on: background, ratio: 5) }
        return Self(
            id, family, [base, panel, bar, edge] + foregrounds + [beam], city: skyline,
            glow: glow, opacity: opacity, customColors: true)
    }

    @MainActor
    func apply(to view: ConsoleView, family: String, size: Double) {
        let display = foregrounds(on: base)
        let font = Fonts.mono(family, size: size)
        if view.font != font { view.font = font }
        let colors = [
            edge, display.warning, display.success, display.branch, 0x7eabff, display.accent, display.key,
            display.ink,
            display.muted, display.warning, display.success, 0xffda85, 0x9bc8ff, display.accent, display.key,
            0xffffff,
        ]
        view.installColors(colors.map { (customColors ? $0.readable(on: base) : $0).ansi })
        view.nativeForegroundColor = display.ink.native
        view.nativeBackgroundColor = base.native.withAlphaComponent(0)
        view.caretColor = display.key.native
        view.caretTextColor = (customColors ? base.readable(on: display.key) : base).native
        view.selectedTextBackgroundColor =
            beam.native.blended(withFraction: 0.50, of: base.native) ?? edge.native
        let selectedBackground = beam.mixed(with: base, fraction: 0.5)
        view.selectedTextForegroundColor = (customColors ? ink.readable(on: selectedBackground) : ink).native
        view.updateColorScheme(customColors && base.prefersDarkText ? .light : .dark)
        view.needsDisplay = true
    }
}

struct Skyline: View {
    let p: Palette
    let running: Bool
    let exitStatus: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(p: Palette, running: Bool = false, exitStatus: Int? = nil) {
        self.p = p
        self.running = running
        self.exitStatus = exitStatus
    }

    private var signal: Ink {
        if running { return p.key.tint }
        guard let exitStatus else { return p.key.tint }
        return (exitStatus == 0 ? p.success : p.warning).tint
    }

    nonisolated static func animates(running: Bool, reduceMotion: Bool) -> Bool {
        running && !reduceMotion
    }

    var body: some View {
        let animating = Self.animates(running: running, reduceMotion: reduceMotion)
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animating)) { timeline in
            let phase =
                animating
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 24)
                : 0
            city(phase: phase)
        }
        .aspectRatio(360 / 250, contentMode: .fit)
        .mask(LinearGradient(colors: [.clear, .white, .white], startPoint: .leading, endPoint: .trailing))
        .opacity(p.skyline)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func city(phase: Double) -> some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 360, y: size.height / 250)
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(CGRect(x: x, y: y, width: w, height: h))
            }
            ctx.drawLayer { layer in
                layer.clip(to: Path(ellipseIn: CGRect(x: 170, y: 45, width: 136, height: 136)))
                let glow = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [p.accent.tint, p.beam.tint]), startPoint: CGPoint(x: 238, y: 45),
                    endPoint: CGPoint(x: 238, y: 181))
                layer.fill(rect(164, 45, 150, 42), with: glow)
                for n in 0..<8 {
                    layer.fill(rect(164, 89 + CGFloat(n) * 12, 150, 10 - CGFloat(n)), with: glow)
                }
            }
            var horizon = Path()
            for x in stride(from: -160.0, through: 520.0, by: 32.0) {
                horizon.move(to: CGPoint(x: 241, y: 157))
                horizon.addLine(to: CGPoint(x: x, y: 250))
            }
            for y in [171, 178, 188, 202, 221, 245] {
                horizon.move(to: CGPoint(x: 0, y: y))
                horizon.addLine(to: CGPoint(x: 360, y: y))
            }
            ctx.stroke(horizon, with: .color(p.beam.tint.opacity(0.20)), lineWidth: 0.65)
            let towers: [(Int, Int, Int)] = [
                (34, 214, 33), (76, 180, 27), (109, 151, 17), (127, 189, 31),
                (163, 124, 21), (188, 187, 14), (204, 162, 25), (234, 211, 16), (250, 128, 18), (263, 78, 20),
                (286, 177, 17), (303, 115, 22), (330, 91, 31),
            ]
            for (i, building) in towers.enumerated() {
                let (x, y, w) = (CGFloat(building.0), CGFloat(building.1), CGFloat(building.2))
                if [2, 4, 9, 12].contains(i) {
                    let height: CGFloat = i == 9 ? 60 : 33
                    let beacon = i == 9 ? signal : p.key.tint
                    let pulse = running ? 0.72 + 0.24 * cos(phase * .pi / 2 + Double(i)) : 0.92
                    ctx.fill(rect(x + w / 2, y - height, 1, height), with: .color(beacon.opacity(0.68)))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x + w / 2 - 4, y: y - height - 4, width: 9, height: 9)),
                        with: .color(beacon.opacity(0.16 * pulse * p.glow)))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x + w / 2 - 1.5, y: y - height - 2, width: 4, height: 4)),
                        with: .color(beacon.opacity(pulse)))
                    ctx.fill(rect(x + 5, y - 9, w - 10, 9), with: .color(p.base.tint))
                }
                let shape = rect(x, y, w, 255 - y)
                ctx.fill(shape, with: .color(p.base.tint))
                ctx.stroke(shape, with: .color(p.accent.tint.opacity(0.82)), lineWidth: 0.9)
                for row in stride(from: y + 6, to: 240, by: 7) {
                    if (Int(row) + i) % 5 < 3 {
                        let light = running ? 0.46 + 0.16 * sin(phase * .pi / 3 + Double(i + Int(row))) : 0.48
                        ctx.fill(rect(x + 4, row, w - 9, 1.4), with: .color(p.key.tint.opacity(light)))
                    }
                }
            }
            for i in 0..<13 {
                let x = CGFloat(60 + 25 * i)
                let y = CGFloat(227 - (i * 17) % 37 - i * 3)
                let shape = rect(x, y, 25, 259 - y)
                ctx.fill(shape, with: .color(p.base.tint))
                ctx.stroke(shape, with: .color(p.key.tint.opacity(0.8)), lineWidth: 0.9)
                for j in 0..<12 where (j + 2 * i) % 3 != 0 {
                    ctx.fill(
                        rect(x + 4 + CGFloat(j % 3) * 6, y + 6 + CGFloat(j / 3) * 7, 3, 2),
                        with: .color(p.accent.tint.opacity(0.65)))
                }
            }
            if running {
                for lane in 0..<3 {
                    let x =
                        (phase * (372 / 24) * Double(lane + 2) + Double(lane) * 119)
                        .truncatingRemainder(dividingBy: 372) - 12
                    let y = 201 + CGFloat(lane) * 13
                    let color = lane.isMultiple(of: 2) ? p.accent.tint : p.key.tint
                    ctx.fill(rect(x, y, 15, 1), with: .color(color.opacity(0.28)))
                    ctx.fill(rect(x + 12, y, 4, 1.5), with: .color(color.opacity(0.8)))
                }
            }
        }
    }
}
