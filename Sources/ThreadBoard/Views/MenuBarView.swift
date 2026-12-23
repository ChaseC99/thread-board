import SwiftUI

private struct MenuBlocks: View {
    @ObservedObject var d: Desk
    let blocks: [TaskBlock]
    @Binding var flipped: Set<String>
    let close: () -> Void
    @State private var hover: String?

    func expanded(_ id: String) -> Bool { d.data.expand != flipped.contains(id) }

    var body: some View {
        ForEach(blocks) { b in
            VStack(spacing: 0) {
                if let g = b.group {
                    Button {
                        if !flipped.insert(b.id).inserted { flipped.remove(b.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: expanded(b.id) ? "chevron.down" : "chevron.right").font(.caption.bold())
                                .foregroundStyle(.secondary).frame(width: 13)
                            Text(g.name).bold()
                            Spacer()
                            if !expanded(b.id) { Badge(phase: d.summary(b), check: d.checkmark(b)) }
                            Text("(\(b.items.count))").foregroundStyle(.secondary)
                        }.padding(.horizontal, 7).frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if b.group == nil || expanded(b.id) {
                    ForEach(b.items) { e in
                        Button {
                            close()
                            d.open(e)
                        } label: {
                            HStack {
                                ChatTitle(
                                    title: d.title(e), archived: b.archived,
                                    weight: b.group == nil ? .semibold : .regular)
                                Spacer(minLength: 4)
                                Badge(phase: d.phase(e), check: d.checkmark(e))
                            }.padding(.leading, b.group == nil ? 10 : 26).padding(.trailing, 7).frame(height: 26)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .modifier(ChatRowHighlight(current: d.isCurrent(e), hovered: hover == e.id, compact: true))
                            .onHover { hover = $0 ? e.id : nil }
                            .help([d.title(e), d.project(e)].compactMap { $0 }.joined(separator: " · "))
                            .onDrag { TaskDrop.provider([e.id], archived: b.archived, desk: d) }
                            .contextMenu { Actions(d: d, e: e, archived: b.archived, compact: true) }
                    }
                }
                if b.id != blocks.last?.id { Divider().frame(height: 7) }
            }
        }
    }
}

struct MenuBarView: View {
    @State private var showOlder = false
    @ObservedObject var d: Desk
    @State var flipped = Set<String>()
    let resize: (CGFloat) -> Void
    let close: () -> Void

    func expanded(_ id: String) -> Bool { d.data.expand != flipped.contains(id) }

    var body: some View {
        let blocks = d.blocks(menu: true)
        let current = blocks.filter { !$0.archived }
        let older = blocks.filter(\.archived)
        let olderCount = older.reduce(0) { $0 + $1.items.count }
        let canRestore =
            showOlder && older.contains { block in block.items.contains { d.canDragBack($0.id, at: d.now) } }
        let visible = showOlder ? blocks : current
        let count = visible.reduce(0) { $0 + ($1.group == nil ? 1 : 1 + (expanded($1.id) ? $1.items.count : 0)) }
        let dividers = max(0, current.count - 1) + (showOlder ? max(0, older.count - 1) : 0)
        let ideal =
            CGFloat(blocks.isEmpty ? 26 : count * 26 + dividers * 7 + 28) + (d.online ? 50 : 73)
            + (current.isEmpty && canRestore ? 28 : 0)
        VStack(spacing: 4) {
            if !d.online {
                Text("History unavailable · showing saved tasks").font(.caption).foregroundStyle(.secondary)
            }
            if blocks.isEmpty {
                Text("No open tasks").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                TaskScrollView {
                    RecentSection(
                        enabled: canRestore, empty: current.isEmpty, compact: true, restore: { d.dragBack($0) }
                    ) {
                        MenuBlocks(d: d, blocks: current, flipped: $flipped, close: close)
                    }
                    OlderSection(count: olderCount, expanded: $showOlder, compact: true, archive: d.archive) {
                        MenuBlocks(d: d, blocks: older, flipped: $flipped, close: close)
                    }
                }.lineLimit(1).scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            Button {
                close()
                d.openWindow?()
            } label: {
                HStack {
                    Label("Open Thread Board", systemImage: "macwindow")
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 24).contentShape(
                    Rectangle())
            }.buttonStyle(.plain)
        }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.13)))
            .onChange(of: ideal, initial: true) { DispatchQueue.main.async { resize(ideal) } }
    }
}
