import PDFKit
import SwiftUI

private struct SourceSyntax {
    private static let keywords =
        #"\b(?:async|await|break|case|catch|class|const|continue|def|defer|do|else|enum|export|extension|false|for|func|function|guard|if|import|in|interface|let|match|new|nil|null|package|private|protocol|pub|public|return|self|static|struct|switch|throw|throws|true|try|type|var|where|while|yield)\b"#
    private let pattern: NSRegularExpression?

    init(fileExtension: String) {
        switch fileExtension {
        case "txt", "log": pattern = nil
        default:
            let comment: String
            switch fileExtension {
            case "py", "rb", "sh", "bash", "zsh", "fish", "pl", "r", "yaml", "yml", "toml", "ini", "conf",
                "cfg":
                comment = "#.*"
            case "sql", "lua": comment = #"--.*"#
            case "html", "htm", "xml": comment = #"<!--.*?(?:-->|$)"#
            default: comment = #"//.*|/\*.*?(?:\*/|$)"#
            }
            let string = #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`"#
            let number = #"\b(?:0[xX][0-9a-fA-F]+|[0-9]+(?:\.[0-9]+)?)\b"#
            pattern = try? NSRegularExpression(
                pattern: "(\(comment))|(\(string))|(\(number))|(\(Self.keywords))")
        }
    }

    func highlight(_ line: String, p: Palette) -> AttributedString {
        guard let pattern else { return AttributedString(line) }
        let colors = [p.muted, p.success, p.branch, p.accent]
        var marked = AttributedString()
        var end = line.startIndex
        for match in pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let range = Range(match.range, in: line),
                let group = (1...colors.count).first(where: {
                    match.range(at: $0).location != NSNotFound
                })
            else { continue }
            marked += AttributedString(line[end..<range.lowerBound])
            var token = AttributedString(line[range])
            token.foregroundColor = colors[group - 1].tint
            marked += token
            end = range.upperBound
        }
        marked += AttributedString(line[end...])
        return marked
    }
}

struct SourcePreview: View {
    let lines: [String]
    let fileExtension: String
    let p: Palette
    @Binding var row: Int?

    var body: some View {
        if lines.isEmpty {
            Text("This file is empty.").foregroundStyle(p.muted.tint).padding(17)
        } else {
            let syntax = SourceSyntax(fileExtension: fileExtension)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(String(index + 1))
                                .foregroundStyle(p.muted.tint)
                                .frame(
                                    width: CGFloat(max(3, String(lines.count).count)) * 8, alignment: .trailing)
                            Text(syntax.highlight(lines[index], p: p))
                                .foregroundStyle(p.ink.tint)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                        .background(
                            index.isMultiple(of: 2)
                                ? p.customColors ? p.ink.tint.opacity(0.035) : p.bar.tint.opacity(0.22) : .clear
                        )
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 8)
            }
            .scrollPosition(id: $row, anchor: .top)
            .font(.system(size: 12, design: .monospaced))
        }
    }
}

struct JSONPreview: View {
    let root: JSONValue
    let p: Palette
    @Binding var expanded: Set<[String]>
    @Binding var position: [String]?

    private struct Node: Identifiable {
        let key: String?
        let value: JSONValue
        let id: [String]
        var depth: Int { id.count }
    }

    private func flatten() -> (nodes: [Node], truncated: Bool) {
        let limit = 5_000
        var nodes: [Node] = []
        var truncated = false
        func add(_ value: JSONValue, at path: [String], key: String?) {
            nodes.append(Node(key: key, value: value, id: path))
            guard expanded.contains(path) else { return }
            for child in value.children {
                guard nodes.count < limit else {
                    truncated = true
                    break
                }
                add(child.value, at: path + [child.key], key: child.key)
            }
        }
        add(root, at: [], key: nil)
        return (nodes, truncated)
    }

    var body: some View {
        let contents = flatten()
        VStack(alignment: .leading, spacing: 0) {
            if contents.truncated {
                Text("Only the first 5,000 expanded rows are shown.")
                    .font(.caption).foregroundStyle(p.muted.tint).padding(8)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(contents.nodes) { node in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if !node.value.children.isEmpty {
                                Button {
                                    if expanded.remove(node.id) == nil { expanded.insert(node.id) }
                                } label: {
                                    Image(
                                        systemName: expanded.contains(node.id)
                                            ? "chevron.down" : "chevron.right"
                                    )
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(p.key.tint)
                                    .frame(width: 14, height: 16)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    "\(expanded.contains(node.id) ? "Collapse" : "Expand") \(node.key ?? "root")"
                                )
                            } else {
                                Color.clear.frame(width: 14, height: 1).accessibilityHidden(true)
                            }
                            if let key = node.key {
                                Text("\(key):").foregroundStyle(p.ink.tint).textSelection(.enabled)
                            }
                            Text(node.value.display)
                                .foregroundStyle(node.value.kind == .string ? p.success.tint : p.branch.tint)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, CGFloat(min(node.depth, 12)) * 11)
                    }
                }
                .scrollTargetLayout()
                .padding(10)
            }
            .scrollPosition(id: $position, anchor: .top)
        }
        .font(.system(size: 12, design: .monospaced))
    }
}

struct CSVPreview: View {
    let sheet: CSVSheet
    let p: Palette
    @Binding var row: Int?

    var body: some View {
        if sheet.rows.isEmpty {
            Text("This file is empty.").foregroundStyle(p.muted.tint).padding(17)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if sheet.truncated {
                    Text("Preview limited to 5,000 rows and 100 columns.")
                        .font(.caption).foregroundStyle(p.muted.tint).padding(8)
                }
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(spacing: 0) {
                        ForEach(sheet.rows.indices, id: \.self) { index in
                            tableRow(index, values: sheet.rows[index])
                        }
                    }
                    .scrollTargetLayout()
                    .padding(9)
                }
                .scrollPosition(id: $row, anchor: .topLeading)
            }
        }
    }

    private func tableRow(_ index: Int, values: [String]) -> some View {
        let background = index.isMultiple(of: 2) ? p.bar : p.panel
        let content = p.foregrounds(on: background)
        return HStack(alignment: .top, spacing: 0) {
            Text(String(index + 1)).monospacedDigit().foregroundStyle(content.muted.tint)
                .padding(.vertical, 6).frame(width: 45)
            ForEach(0..<sheet.columns, id: \.self) { column in
                Text(values.indices.contains(column) ? values[column] : "")
                    .foregroundStyle(content.ink.tint)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                    .frame(width: 145, alignment: .leading)
                    .overlay(alignment: .leading) { p.edge.tint.frame(width: 1) }
            }
        }
        .font(.system(size: 12))
        .background(background.tint)
        .overlay(alignment: .bottom) { p.edge.tint.frame(height: 1) }
    }
}

private final class PreviewPDFLinks: NSObject, PDFViewDelegate {
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        // Keep all preview interactions inside the local document.
    }
}

@MainActor
final class PreviewPDFReader: PDFView {
    private var asset: UUID?
    private let linkDelegate = PreviewPDFLinks()

    init() {
        super.init(frame: .zero)
        autoScales = true
        displayMode = .singlePageContinuous
        delegate = linkDelegate
    }

    required init?(coder: NSCoder) { nil }

    func reset() {
        asset = nil
        document = nil
    }

    func show(_ data: Data, id: UUID, p: Palette) {
        backgroundColor = p.base.native
        guard asset != id else { return }
        let page = currentPage.flatMap { document?.index(for: $0) }
        asset = id
        document = PDFDocument(data: data)
        if let page, let document, document.pageCount > 0,
            let target = document.page(at: min(page, document.pageCount - 1))
        {
            go(to: target)
        }
    }

    override func perform(_ action: PDFAction) {
        if action is PDFActionGoTo { super.perform(action) }
    }
}

struct PDFPreview: NSViewRepresentable {
    let reader: PreviewPDFReader
    let data: Data
    let id: UUID
    let p: Palette

    final class Host: NSView {
        var surface: PDFPreview?

        override func layout() {
            super.layout()
            guard let surface, bounds.width > 0, bounds.height > 0 else { return }
            let reader = surface.reader
            if reader.superview !== self { addSubview(reader) }
            reader.frame = bounds
            reader.show(surface.data, id: surface.id, p: surface.p)
        }
    }

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ host: Host, context: Context) {
        host.surface = self
        host.needsLayout = true
    }
}

struct ImagePreview: View {
    let image: CGImage
    let p: Palette
    @Binding var zoom: Double

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Spacer()
                Button {
                    zoom = max(1, zoom - 0.25)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .disabled(zoom <= 1).help("Zoom out").accessibilityLabel("Zoom out")
                Button(zoom == 1 ? "Fit" : zoom.formatted(.percent)) { zoom = 1 }
                    .help("Fit to preview").accessibilityLabel("Fit to preview")
                Button {
                    zoom = min(4, zoom + 0.25)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .disabled(zoom >= 4).help("Zoom in").accessibilityLabel("Zoom in")
            }
            .buttonStyle(ActionButton(p: p.foregrounds(on: p.bar)))
            .font(.caption)
            .padding(7)
            GeometryReader { box in
                let fit = min(box.size.width / CGFloat(image.width), box.size.height / CGFloat(image.height))
                let width = CGFloat(image.width) * fit * zoom
                let height = CGFloat(image.height) * fit * zoom
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: width, height: height)
                        .frame(minWidth: box.size.width, minHeight: box.size.height)
                        .accessibilityLabel("Image preview")
                }
                .defaultScrollAnchor(.center)
            }
            .background(p.base.tint)
        }
    }
}
