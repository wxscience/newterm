import SwiftUI

enum SidebarTab: String, CaseIterable {
    case assistant = "Assistant"
    case files = "Files"
    case preview = "Preview"
    case git = "Git"
}

struct PreviewSidebar: View {
    @ObservedObject var preview: MarkdownPreview
    let renderer: MarkdownRenderer
    let choose: () -> Void
    private var p: Palette { renderer.p }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let file = preview.url {
                let header = p.foregrounds(on: p.bar)
                HStack(spacing: 8) {
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .help(file.path)
                    Spacer()
                    if preview.problem != nil {
                        Button {
                            preview.show(file)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.plain).accessibilityLabel("Reload file").help("Reload file")
                    } else if preview.document != nil || preview.asset != nil {
                        HStack(spacing: 5) {
                            Circle().fill(header.success.tint).frame(width: 6, height: 6)
                            Text("Live").font(.system(size: 12))
                        }.help("Updates when the file is saved")
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.padding(.horizontal, 17).frame(height: 36)
                    .foregroundStyle(header.muted.tint)
                    .background(p.customColors ? p.bar.tint : p.bar.tint.opacity(0.65))
                if let problem = preview.problem {
                    Text(problem).font(.system(size: 13)).foregroundStyle(p.warning.tint)
                        .fixedSize(horizontal: false, vertical: true).padding(16)
                }
                if let document = preview.document, !document.body.characters.isEmpty {
                    DocumentSurface(reader: preview.reader, document: document, renderer: renderer)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let asset = preview.asset {
                    surface(asset, file: file)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    if preview.document != nil {
                        Text("This file is empty.").foregroundStyle(p.muted.tint).padding(17)
                    }
                    Spacer()
                }
            } else {
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "doc.text").font(.system(size: 26)).foregroundStyle(p.key.tint)
                    Text("File preview").font(.system(size: 20, weight: .semibold))
                    Text(
                        "Open a file from Files or click its path in the terminal. Previews update when you save."
                    )
                    .font(.system(size: 14)).foregroundStyle(p.muted.tint)
                    .fixedSize(horizontal: false, vertical: true)
                    Button("Open file…  ⌘O", action: choose).buttonStyle(
                        ActionButton(p: p.foregrounds(on: p.bar)))
                }.padding(.horizontal, 21)
                Spacer()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private func surface(_ asset: PreviewAsset, file: URL) -> some View {
        switch asset.contents {
        case .source(let lines):
            SourcePreview(lines: lines, fileExtension: file.pathExtension.lowercased(), p: p, row: $preview.row)
        case .json(let root):
            JSONPreview(root: root, p: p, expanded: $preview.expandedJSON, position: $preview.jsonPosition)
        case .csv(let sheet):
            CSVPreview(sheet: sheet, p: p, row: $preview.row)
        case .image(let image):
            ImagePreview(image: image, p: p, zoom: $preview.zoom)
        case .pdf(let data):
            PDFPreview(reader: preview.pdfReader, data: data, id: asset.id, p: p)
        }
    }
}
