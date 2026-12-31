import SwiftUI

@MainActor
struct TerminalTabs: View {
    let tabs: [SessionTab]
    let selected: UUID
    let p: Palette
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let add: () -> Void
    let split: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let controls = p.foregrounds(on: p.base)
        HStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(tabs) { tab in
                            TerminalTabItem(tab: tab, selected: selected == tab.id, p: p) {
                                select(tab.id)
                            } close: {
                                close(tab.id)
                            }
                            .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 3)
                }
                .scrollIndicators(.hidden)
                .onChange(of: selected, initial: true) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        scroller.scrollTo(selected)
                    }
                }
            }
            p.edge.tint.frame(width: 1, height: 17).accessibilityHidden(true)
            HStack(spacing: 3) {
                TerminalTabControl(symbol: "plus", title: "New terminal tab", p: controls, action: add)
                TerminalTabControl(
                    symbol: "rectangle.split.2x1",
                    title: tabs.first(where: { $0.id == selected })?.panes.count == 2
                        ? "Switch pane" : "Split terminal", p: controls, action: split)
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 36)
        .background(p.base.tint)
        .overlay(alignment: .bottom) { p.edge.tint.frame(height: 1).allowsHitTesting(false) }
    }
}

@MainActor
private struct TerminalTabItem: View {
    @ObservedObject var tab: SessionTab
    let selected: Bool
    let p: Palette
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        let content = p.foregrounds(on: selected ? p.bar : p.base)
        HStack(spacing: 1) {
            Button(action: select) {
                TerminalTabTitle(
                    shell: tab.active.shell, split: tab.panes.count > 1, selected: selected, p: content)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            TerminalTabControl(symbol: "xmark", title: "Close terminal tab", p: content, action: close)
                .padding(.trailing, 3)
        }
        .frame(height: 32)
        .background(alignment: .bottom) {
            if selected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(p.bar.tint)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(p.edge.tint) }
            }
        }
        .overlay(alignment: .bottom) {
            if selected {
                content.key.tint.frame(height: 2).padding(.horizontal, 5).padding(.bottom, 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

@MainActor
private struct TerminalTabTitle: View {
    @ObservedObject var shell: Shell
    let split: Bool
    let selected: Bool
    let p: Palette

    private var name: String {
        let component = (shell.directory as NSString).lastPathComponent
        return component.isEmpty ? "Terminal" : component
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: split ? "rectangle.split.2x1" : "terminal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? p.key.tint : p.muted.tint)
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(selected ? p.ink.tint : p.muted.tint)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(minWidth: 89, maxWidth: 174, minHeight: 32, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Rectangle())
        .accessibilityLabel(split ? "\(name), split terminal" : name)
        .help(shell.directory)
    }
}

private struct TerminalTabControl: View {
    let symbol: String
    let title: String
    let p: Palette
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? p.key.tint : p.muted.tint)
                .frame(width: 24, height: 24)
                .background(hovered ? p.edge.tint.opacity(0.62) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

struct DualPane<Left: View, Right: View>: View {
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    var body: some View {
        HSplitView {
            left().frame(minWidth: 200, idealWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            right().frame(minWidth: 200, idealWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
