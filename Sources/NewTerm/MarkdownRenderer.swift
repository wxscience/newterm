import AppKit

struct Passage {
    let start: Int
    let text: String

    /// Prefer the same text, then the closest block that survived the edit.
    static func restore(_ index: Int, from old: [Passage], in new: [Passage]) -> Int? {
        guard !new.isEmpty, old.indices.contains(index) else { return nil }
        var matches = [String: [Int]]()
        for (i, block) in new.enumerated() { matches[block.text, default: []].append(i) }
        for distance in 0..<old.count {
            for i in [index + distance, index - distance] where old.indices.contains(i) {
                if let candidates = matches[old[i].text] {
                    return candidates.min { abs($0 - i) < abs($1 - i) }
                }
            }
        }
        return min(index, new.count - 1)
    }
}

/// Only copy text and supported formatting from Foundation's Markdown parser.
/// No browser, embedded scripts, image requests, or arbitrary URL handlers.
@MainActor
struct MarkdownRenderer {
    let p: Palette
    let family: String
    let size: Double

    private func insetBlock() -> NSTextTableBlock {
        let table = NSTextTable()
        table.numberOfColumns = 1
        table.setContentWidth(100, type: .percentage)
        return NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
    }

    func render(_ input: AttributedString) -> (NSAttributedString, [Passage]) {
        let text = NSMutableAttributedString()
        var blocks: [Passage] = []
        var tables: [Int: NSTextTable] = [:]
        var lastTable: Int?
        var listItems = Set<Int>()
        let mono = Fonts.mono(family, size: size - 1)

        for (intent, range) in input.runs[\.presentationIntent] {
            let section = input[range]
            let parts = intent?.components ?? []
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacing = 11
            var color = p.ink
            var background = p.panel
            var font = NSFont.systemFont(ofSize: size)
            var marker = ""
            var code = false
            var header = false
            var row = 0
            var col = 0
            var depth = 0
            var tableID: Int?
            for (i, part) in parts.enumerated() {
                switch part.kind {
                case .header(let level):
                    font = .systemFont(
                        ofSize: size + [11, 6, 3, 1, 0, 0][min(5, max(0, level - 1))], weight: .bold)
                    if level == 2 { color = p.key }
                    paragraph.paragraphSpacingBefore = text.length == 0 ? 0 : 10
                    paragraph.paragraphSpacing = 7
                case .listItem(let number):
                    if depth == 0 && listItems.insert(part.identity).inserted {
                        let ordered = parts.dropFirst(i + 1).first?.kind == .orderedList
                        marker = ordered ? "\(number)." : "•"
                    }
                    depth += 1
                    paragraph.headIndent = CGFloat(depth) * size * 1.45
                    paragraph.firstLineHeadIndent = paragraph.headIndent - (marker.isEmpty ? 0 : size * 1.45)
                    paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                    paragraph.paragraphSpacing = 6
                case .blockQuote:
                    let block = insetBlock()
                    block.setWidth(10, type: .absolute, for: .padding)
                    block.setWidth(3, type: .absolute, for: .border, edge: .minX)
                    block.setBorderColor(p.accent.native)
                    background = p.bar
                    block.backgroundColor = p.bar.native
                    paragraph.textBlocks.insert(block, at: 0)
                    paragraph.paragraphSpacing = 0
                case .codeBlock:
                    code = true
                    font = mono
                    color = p.success
                    let block = insetBlock()
                    background = p.base
                    block.backgroundColor = p.base.native
                    block.setWidth(11, type: .absolute, for: .padding)
                    block.setWidth(1, type: .absolute, for: .border)
                    block.setBorderColor(p.edge.native)
                    paragraph.textBlocks.append(block)
                    paragraph.paragraphSpacing = 0
                case .tableCell(let column):
                    col = column
                case .tableHeaderRow:
                    header = true
                    font = .systemFont(ofSize: size - 1, weight: .semibold)
                case .tableRow(let number):
                    row = number
                    font = .systemFont(ofSize: size - 1)
                case .table(let columns):
                    guard columns.indices.contains(col) else { continue }
                    tableID = part.identity
                    let table = tables[part.identity] ?? NSTextTable()
                    table.numberOfColumns = columns.count
                    table.collapsesBorders = true
                    table.setContentWidth(100, type: .percentage)
                    tables[part.identity] = table
                    let cell = NSTextTableBlock(
                        table: table, startingRow: row, rowSpan: 1,
                        startingColumn: col, columnSpan: 1)
                    cell.setWidth(6, type: .absolute, for: .padding)
                    cell.setWidth(1, type: .absolute, for: .border)
                    cell.setBorderColor(p.edge.native)
                    if header {
                        background = p.bar
                        cell.backgroundColor = p.bar.native
                    }
                    paragraph.textBlocks.insert(cell, at: 0)
                    paragraph.paragraphSpacing = 0
                    switch columns[col].alignment {
                    case .center: paragraph.alignment = .center
                    case .right: paragraph.alignment = .right
                    default: break
                    }
                case .thematicBreak:
                    color = p.edge
                    paragraph.alignment = .center
                default: break
                }
            }
            if let previous = lastTable, previous != tableID {
                text.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 7)]))
            }
            lastTable = paragraph.textBlocks.isEmpty ? nil : (tableID ?? -1)
            let start = text.length
            if !marker.isEmpty {
                text.append(
                    NSAttributedString(
                        string: marker + "\t",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                            .foregroundColor: p.accent.native,
                        ]))
            }
            if p.customColors { color = color.readable(on: background, ratio: 7) }
            for run in section.runs {
                let style = run.inlinePresentationIntent ?? []
                var face = style.contains(.code) ? mono : font
                if style.contains(.stronglyEmphasized) {
                    face = NSFontManager.shared.convert(face, toHaveTrait: .boldFontMask)
                }
                var attrs: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: color.native]
                if style.contains(.code) {
                    attrs[.foregroundColor] = p.foregrounds(on: p.bar).branch.native
                    attrs[.backgroundColor] = p.bar.native
                }
                if style.contains(.emphasized) { attrs[.obliqueness] = 0.19 }
                if style.contains(.strikethrough) {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                if let link = run.link, ["https", "http"].contains(link.scheme?.lowercased() ?? ""),
                    link.host != nil
                {
                    attrs[.link] = link
                }
                let string = String(section[run.range].characters)
                text.append(NSAttributedString(string: string, attributes: attrs))
            }
            if code && text.length > start && text.mutableString.character(at: text.length - 1) == 10 {
                text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
            }
            text.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            text.addAttribute(
                .paragraphStyle, value: paragraph, range: NSRange(location: start, length: text.length - start))
            blocks.append(Passage(start: start, text: String(section.characters)))
        }
        return (text, blocks)
    }
}
