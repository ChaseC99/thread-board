import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject var d: Desk
    @State private var flip = Set<String>()
    @State private var hover: String?
    @State private var anchor: String?
    @State private var showOlder = false
    @State private var atBottom = true
    @State private var carousel = Carousel()

    func expanded(_ id: String) -> Bool { d.data.expand != flip.contains(id) }

    func destination(_ name: String, _ symbol: String, _ key: String) -> some View {
        let active = key == "loose" || key == "done" || d.data.groups.contains(where: { $0.id == key })
        return Button {
            d.selected = key
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(
                    d.selected == key ? Color.accentColor : Color.secondary)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 31).background(
                d.selected == key ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8)
            ).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(d.selected == key ? .isSelected : [])
            .onDrop(
                of: active ? [UTType.plainText] : [],
                delegate: TaskDrop { ids in
                    if key == "done" { d.archive(ids) } else { d.move(ids, key == "loose" ? nil : key) }
                })
    }

    @ViewBuilder func groupActions(_ g: Folder) -> some View {
        Button("Rename Group…") {
            if let n = d.edit("Rename Group", g.name), let i = d.data.groups.firstIndex(of: g) {
                d.data.groups[i].name = n
            }
        }
        Button("Ungroup Tasks and Remove Group") {
            d.move(Set(d.data.membership.filter { $0.value == g.id }.keys), nil)
            d.data.groups.removeAll { $0.id == g.id }
            d.selected = "all"
        }
    }
    var sidebar: some View {
        VStack(spacing: 4) {
            ScrollView {
                VStack(spacing: 2) {
                    destination("All Tasks", "tray.full", "all")
                    destination("Ungrouped", "square.dashed", "loose")
                    destination("Archive", "archivebox", "done")
                    HStack {
                        Text("Groups").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            d.group([])
                        } label: {
                            Image(systemName: "plus").fontWeight(.medium).frame(width: 24, height: 24).contentShape(
                                Rectangle())
                        }.buttonStyle(.plain).help("New Group").accessibilityLabel("New Group")
                    }.padding(.leading, 10).padding(.trailing, 4).padding(.top, 15)
                    ForEach(d.data.groups) { g in
                        destination(g.name, "folder", g.id).contextMenu { groupActions(g) }
                    }
                }
            }
        }.padding(9).frame(width: 192).background(.regularMaterial)
    }

    func activate(_ e: Entry, small: Bool) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.shift), let a = anchor {
            let ids = d.blocks(newestLast: small).filter { showOlder || d.selected == "done" || !$0.archived }.flatMap {
                b in b.group == nil || expanded(b.id) ? b.items.map(\.id) : []
            }
            if let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: e.id) {
                d.selection = Set(ids[min(i, j)...max(i, j)])
                return
            }
        }
        if mods.contains(.command) || mods.contains(.shift) {
            if !d.selection.insert(e.id).inserted { d.selection.remove(e.id) }
            anchor = e.id
        } else {
            d.selection = []
            anchor = nil
            d.open(e)
        }
    }

    @ViewBuilder func actions(_ e: Entry, archived: Bool) -> some View {
        if d.selection.count > 1 && d.selection.contains(e.id) {
            Button("Group Selection…") { d.group(d.selection) }
            Menu("Move Selected To") {
                Button("Ungrouped") { d.move(d.selection, nil) }
                ForEach(d.data.groups) { g in Button(g.name) { d.move(d.selection, g.id) } }
            }
            if archived {
                Button("Restore Selected") { d.restore(d.selection) }
            } else {
                Button("Archive Selected") { d.archive(d.archivableSelection) }
            }
        } else {
            Actions(d: d, e: e, archived: archived)
        }
    }

    func row(_ e: Entry, _ small: Bool, _ b: TaskBlock) -> some View {
        let phase = d.phase(e)
        return HStack(spacing: 0) {
            Button {
                activate(e, small: small)
            } label: {
                HStack(spacing: small ? 7 : 11) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.title(e)).font(.body.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        if let project = d.project(e) {
                            Text(project).font(small ? .caption : .callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                    if !small { Text(phase.label).foregroundStyle(.secondary).font(.callout).lineLimit(1).fixedSize() }
                    Badge(phase: phase, check: d.checkmark(e)).padding(.trailing, 10)
                }.padding(.leading, (b.group != nil ? 16 : 0) + (small ? 6 : 10)).padding(.vertical, small ? 6 : 9)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .modifier(
                    ChatRowHighlight(
                        current: d.isCurrent(e), hovered: hover == e.id, selected: d.selection.contains(e.id))
                )
                .help(d.title(e) + " · " + phase.label + "\n" + e.path + "\nClick to open · ⌘-click to select")
        }
        .onHover { if $0 { hover = e.id } else if hover == e.id { hover = nil } }
        .contentShape(Rectangle()).contextMenu { actions(e, archived: b.archived) }
        .onDrag { TaskDrop.provider(d.selection.contains(e.id) ? d.selection : [e.id], archived: b.archived, desk: d) }
    }

    func groupCard(_ b: TaskBlock, _ g: Folder, _ small: Bool) -> some View {
        VStack(spacing: 0) {
            Button {
                if !flip.insert(b.id).inserted { flip.remove(b.id) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded(b.id) ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(
                        width: 10)
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(g.name).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 0)
                    if !expanded(b.id) { Badge(phase: d.summary(b), check: d.checkmark(b)) }
                    Text("\(b.items.count)").font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal, 6)
                        .padding(.vertical, 2).background(.primary.opacity(0.08), in: Capsule())
                }.padding(.horizontal, 10).frame(height: small ? 32 : 36).background(Color.primary.opacity(0.035))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).contextMenu { groupActions(g) }
            if expanded(b.id) {
                ForEach(b.items) { e in
                    if e.id != b.items.first?.id { Divider().padding(.leading, small ? 22 : 26) }
                    row(e, small, b)
                }
            }
        }.background(Color.primary.opacity(0.018)).clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary.opacity(0.10)))
            .padding(.vertical, 5).onDrop(
                of: b.archived ? [] : [TaskDrop.current], delegate: TaskDrop { d.move($0, g.id) })
    }

    @ViewBuilder func taskBlock(_ b: TaskBlock, _ small: Bool) -> some View {
        if let g = b.group { groupCard(b, g, small) } else if let e = b.items.first { row(e, small, b) }
    }

    func tasks(_ small: Bool) -> some View {
        let blocks = d.blocks(newestLast: small)
        let current = d.selected == "done" ? blocks : blocks.filter { !$0.archived }
        let aged = blocks.filter(\.archived)
        let olderCount = aged.reduce(0) { $0 + $1.items.count }
        let canRestore =
            d.selected != "done" && showOlder
            && aged.contains { block in block.items.contains { d.canDragBack($0.id, at: d.now) } }
        let inset: CGFloat = small ? 6 : 12
        let showHistory = d.selected != "done" && !blocks.isEmpty
        let history = OlderSection(
            count: olderCount, expanded: $showOlder, compact: false, inset: inset, aboveRecent: small,
            archive: d.archive
        ) {
            ForEach(aged) { b in taskBlock(b, small) }
        }
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                TaskScrollView(newestLast: small) {
                    if small && showHistory {
                        history.overlay {
                            if !showOlder && d.boardVisible {
                                // The collapsed header flexes to fill unused space.
                                // Its overlay never pushes a recent row offscreen.
                                BoardExtras(d: d, carousel: $carousel).padding(.bottom, 40)
                            }
                        }
                    }
                    RecentSection(
                        enabled: canRestore, empty: current.isEmpty, compact: false, inset: inset,
                        restore: { d.dragBack($0) }
                    ) {
                        LazyVStack(spacing: 1) {
                            ForEach(current) { b in taskBlock(b, small) }
                        }
                        .padding(.horizontal, inset)
                        .padding(.top, small && showHistory ? 0 : 6)
                        .padding(.bottom, !small && showHistory ? 0 : 6)
                    }
                    .id(BoardAnchor.recent)
                    .onGeometryChange(for: Bool.self) { recent in
                        guard small, let viewport = recent.bounds(of: .scrollView) else { return true }
                        return recent.size.height <= viewport.maxY + 1
                    } action: {
                        atBottom = $0
                    }
                    if !small && showHistory { history }
                }
                .id(small)
                .onChange(of: showOlder) {
                    // Leave the bottom anchor alone unless the user scrolled up to reach Older.
                    if small && showOlder && showHistory && !atBottom && d.query.isEmpty {
                        proxy.scrollTo(BoardAnchor.older, anchor: UnitPoint(x: 0.5, y: 0.25))
                    }
                }
                .onChange(of: current.last?.items.last?.lastPromptAt) { previous, latest in
                    guard small, showHistory, !showOlder, d.query.isEmpty,
                        (latest ?? 0) > (previous ?? 0)
                    else { return }
                    proxy.scrollTo(BoardAnchor.recent, anchor: .bottom)
                }
            }.id(d.selected)
                .overlay {
                    if blocks.isEmpty {
                        VStack(spacing: 0) {
                            if small && d.boardVisible && !showOlder && d.selected != "done" && d.query.isEmpty {
                                BoardExtras(d: d, carousel: $carousel)
                            }
                            ContentUnavailableView(d.query.isEmpty ? "No tasks" : "No matches", systemImage: "tray")
                                .frame(maxHeight: small && !showOlder && d.selected != "done" ? 145 : .infinity)
                        }
                    }
                }
            Divider()
            HStack(spacing: 5) {
                if small { UsageButton(d: d, leading: true) } else { SettingsButton(d: d) }
                if !d.online { Text("History unavailable").lineLimit(1) }
                Spacer(minLength: 2)
                if d.trusted < 5 { Button("Hooks") { d.selected = "settings" }.buttonStyle(.link) }
                if !small { Text("\(blocks.reduce(0){$0+$1.items.count}) tasks").lineLimit(1) }
                if small { NewGroupButton(d: d).foregroundStyle(.primary) } else { UsageButton(d: d) }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 5).zIndex(1)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let small = geo.size.width < 650
            HStack(spacing: 0) {
                if !small {
                    sidebar
                    Divider()
                }
                VStack(spacing: 0) {
                    TaskHeader(d: d, small: small)
                    Divider()
                    if !d.error.isEmpty {
                        HStack {
                            Text(d.error)
                            Spacer()
                            Button("Dismiss") { d.error = "" }
                        }.padding(9)
                    }
                    if d.selected == "settings" {
                        SettingsView(narrow: geo.size.width < 480, d: d)
                    } else {
                        tasks(small)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(minWidth: 280, minHeight: 320)
            .onChange(of: d.selected) {
                d.selection = []
                anchor = nil
                d.query = ""
                showOlder = false
            }
            .onChange(of: d.query) {
                d.selection = []
                anchor = nil
                showOlder = !d.query.isEmpty
            }
            .onChange(of: showOlder) {
                d.selection = []
                anchor = nil
            }
    }
}
