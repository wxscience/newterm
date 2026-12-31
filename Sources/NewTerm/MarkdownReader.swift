import SwiftUI

/// Each pane owns one scroll view, even when the Codex tab is in front.
@MainActor
final class MarkdownReader: NSScrollView {
    private let bodyView = NSTextView(frame: .zero)
    private var blocks: [Passage] = []
    private var lastStyle = ""
    private var file: URL?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 400))
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        bodyView.isEditable = false
        bodyView.isSelectable = true
        bodyView.drawsBackground = false
        bodyView.isVerticallyResizable = true
        bodyView.isHorizontallyResizable = false
        bodyView.autoresizingMask = [.width]
        bodyView.textContainerInset = NSSize(width: 17, height: 18)
        bodyView.textContainer?.widthTracksTextView = true
        bodyView.textContainer?.lineFragmentPadding = 0
        bodyView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        bodyView.setFrameSize(contentSize)
        documentView = bodyView
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    required init?(coder: NSCoder) { nil }

    private func y(_ block: Passage) -> CGFloat {
        guard let layout = bodyView.layoutManager else { return 0 }
        let glyph = layout.glyphIndexForCharacter(at: block.start)
        return bodyView.textContainerOrigin.y
            + layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    var topBlock: Int? {
        guard !blocks.isEmpty else { return nil }
        let top = contentView.bounds.minY
        var low = 0
        var high = blocks.count
        while low + 1 < high {
            let i = (low + high) / 2
            if y(blocks[i]) <= top { low = i } else { high = i }
        }
        return low
    }

    func show(_ document: MarkdownDocument, using renderer: MarkdownRenderer) {
        let style = "\(document.id)-\(renderer.p.visualID)-\(renderer.family)-\(renderer.size)"
        guard style != lastStyle else { return }
        let anchor = file == document.url && contentView.bounds.minY > 0 ? topBlock : nil
        let offset = anchor.map { contentView.bounds.minY - y(blocks[$0]) } ?? 0
        let (text, next) = renderer.render(document.body)
        let restore = anchor.flatMap { Passage.restore($0, from: blocks, in: next) }
        blocks = next
        file = document.url
        lastStyle = style
        bodyView.linkTextAttributes = [
            .foregroundColor: renderer.p.key.native,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        bodyView.selectedTextAttributes = [
            .backgroundColor: renderer.p.beam.native,
            .foregroundColor: renderer.p.ink.native,
        ]
        bodyView.textStorage?.setAttributedString(text)
        if let layout = bodyView.layoutManager, let container = bodyView.textContainer {
            layout.ensureLayout(for: container)
            let height = ceil(layout.usedRect(for: container).maxY + 2 * bodyView.textContainerInset.height)
            bodyView.setFrameSize(NSSize(width: contentSize.width, height: max(height, contentSize.height)))
        }
        let position = restore.map { y(next[$0]) + offset } ?? 0
        contentView.scroll(
            to: CGPoint(x: 0, y: max(0, min(position, bodyView.frame.height - contentSize.height))))
        reflectScrolledClipView(contentView)
    }
}

struct DocumentSurface: NSViewRepresentable {
    let reader: MarkdownReader
    let document: MarkdownDocument
    let renderer: MarkdownRenderer

    // SwiftUI temporarily gives its hosted NSView a zero width when switching
    // tabs. Keep the reader at its last real size until layout can place it.
    final class Host: NSView {
        var surface: DocumentSurface?
        override func layout() {
            super.layout()
            guard let surface, bounds.width > 0, bounds.height > 0 else { return }
            let reader = surface.reader
            if reader.superview !== self { addSubview(reader) }
            reader.frame = bounds
            reader.layoutSubtreeIfNeeded()
            reader.show(surface.document, using: surface.renderer)
        }
    }
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) {
        view.surface = self
        view.needsLayout = true
    }
}
