import SwiftUI

private struct BarSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16))
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }
}

struct SettingsButton: View {
    let d: Desk

    var body: some View {
        Button {
            d.selected = "settings"
        } label: {
            BarSymbol(name: "gearshape")
        }
        .buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
    }
}

struct NewGroupButton: View {
    let d: Desk

    var body: some View {
        Button {
            d.group(d.selection)
        } label: {
            BarSymbol(name: "folder.badge.plus")
        }
        .buttonStyle(.plain)
        .help(d.selection.isEmpty ? "New Group" : "Group selection (⌘G)")
        .accessibilityLabel(d.selection.isEmpty ? "New Group" : "Group selection")
    }
}

private struct ProjectSuggestions: View {
    private static let rowHeight: CGFloat = 36
    let d: Desk
    let projects: [ProjectShortcut]
    let highlighted: String?
    let select: (ProjectShortcut) -> Void
    @State private var hovered: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        VStack(alignment: .leading, spacing: 4) {
            Text("Projects").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.top, 4)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(projects, id: \.key) { project in
                        let active = highlighted == project.key
                        Button { select(project) } label: {
                            HStack(spacing: 8) {
                                ProjectIcon(project: project, style: d.data[iconFor: project], size: 20)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(project.name).font(.callout.weight(.medium))
                                    if project.name != project.key {
                                        Text(project.key).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .lineLimit(1).truncationMode(.middle)
                                if active {
                                    Spacer(minLength: 0)
                                    Image(systemName: "return").font(.caption).accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 7)
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.rowHeight)
                            .background(
                                Color.accentColor.opacity(active ? 0.28 : (hovered == project.key ? 0.16 : 0)),
                                in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .onHover { inside in
                            if inside { hovered = project.key }
                            else if hovered == project.key { hovered = nil }
                        }
                        .help("Filter by project \(project.name)")
                    }
                }
            }
            .frame(height: CGFloat(min(projects.count, 5)) * Self.rowHeight)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(5)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

private struct ProjectFilter: View {
    let name: String
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Image(systemName: "xmark").font(.caption2.bold())
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 6).frame(height: 21)
            .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
        }
        .help("Remove project filter \(name)")
        .accessibilityLabel("Remove project filter \(name)")
        .padding(.horizontal, 3)
    }
}

private struct TaskSearch: View {
    @Bindable var d: Desk
    let small: Bool
    let suggestions: [ProjectShortcut]
    @State private var isPresented = false
    @State private var suggestionsDismissed = false
    @State private var highlighted: String?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Reveal the field contents once there's room for the close button.
    private var contentTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .asymmetric(
                insertion: .opacity.animation(.easeOut(duration: 0.09).delay(0.15)),
                removal: .opacity.animation(.easeOut(duration: 0.05))
            )
    }

    private func close() {
        focused = false
        d.search = BoardSearch()
        isPresented = false
    }

    private var showingSuggestions: Bool {
        focused && !suggestionsDismissed && !suggestions.isEmpty
    }

    private func navigate(_ press: KeyPress) -> KeyPress.Result {
        guard showingSuggestions, press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else {
            return .ignored
        }
        let down = press.key == .downArrow
        let current = suggestions.firstIndex { $0.key == highlighted } ?? (down ? -1 : 0)
        let next = (current + (down ? 1 : -1) + suggestions.count) % suggestions.count
        highlighted = suggestions[next].key
        return .handled
    }

    private func select(_ project: ProjectShortcut) {
        d.search = BoardSearch(project: project.key)
        focused = true
    }

    private func removeProject() {
        d.search.project = nil
        focused = true
    }

    private func submit() {
        if showingSuggestions, let highlighted, let project = suggestions.first(where: { $0.key == highlighted }) {
            select(project)
        } else {
            suggestionsDismissed = true
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            if isPresented, let key = d.search.project {
                ProjectFilter(name: d.data.projects[key] ?? key, remove: removeProject)
                    .layoutPriority(1)
            } else {
                Button {
                    if isPresented { close() } else { isPresented = true }
                } label: {
                    BarSymbol(name: "magnifyingglass")
                        .foregroundStyle(isPresented ? Color.secondary : Color.primary)
                }
                .help(isPresented ? "Close search (Esc)" : "Search (⌘F)")
                .accessibilityLabel(isPresented ? "Close search" : "Search tasks")
            }

            if isPresented {
                HStack(spacing: 2) {
                    TextField("Search", text: $d.search.text)
                        .textFieldStyle(.plain)
                        .frame(minWidth: 44)
                        .focused($focused)
                        .task { focused = true }
                        .onKeyPress(keys: [.upArrow, .downArrow], action: navigate)
                        // The Mac Delete key sends DEL (0x7f), while SwiftUI's .delete is backspace (0x08).
                        .onKeyPress(keys: ["\u{7f}", .delete, .deleteForward], phases: .down) { press in
                            guard d.search.project != nil, d.search.text.isEmpty,
                                press.modifiers.isDisjoint(with: [.command, .control, .option, .shift])
                            else { return .ignored }
                            removeProject()
                            return .handled
                        }
                        .onSubmit(submit)
                        .onExitCommand(perform: close)
                    Button(action: close) {
                        BarSymbol(name: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .help("Close search (Esc)")
                    .accessibilityLabel("Close search")
                }
                .transition(contentTransition)
            }
        }
        .buttonStyle(.plain)
        .background {
            Button("Find") {
                suggestionsDismissed = false
                if isPresented { focused = true } else { isPresented = true }
            }
            .keyboardShortcut("f").hidden()
        }
        .onChange(of: d.search) {
            highlighted = nil
            suggestionsDismissed = false
        }
        .onChange(of: showingSuggestions) {
            if !showingSuggestions { highlighted = nil }
        }
        .frame(maxWidth: !small && isPresented ? (d.search.project == nil ? 216 : 292) : nil)
        .frame(height: 27)
        .background(Color.primary.opacity(isPresented ? 0.055 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.accentColor : .clear))
        .overlay(alignment: .topLeading) {
            if showingSuggestions {
                ScrollViewReader { proxy in
                    ProjectSuggestions(d: d, projects: suggestions, highlighted: highlighted, select: select)
                        .onChange(of: highlighted) {
                            if let key = highlighted ?? suggestions.first?.key { proxy.scrollTo(key) }
                        }
                }
                .background { OverlayDismissal { suggestionsDismissed = true } }
                .offset(y: 32)
            }
        }
        .frame(maxWidth: small ? .infinity : nil, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16).delay(isPresented ? 0 : 0.05), value: isPresented)
    }
}

struct TaskHeader: View {
    @Bindable var d: Desk
    let small: Bool
    let suggestions: [ProjectShortcut]
    @State private var previousList = "all"

    private var title: String {
        switch d.selected {
        case "all": "All Tasks"
        case "loose": "Ungrouped"
        case "done": "Archive"
        case "settings": "Settings"
        default: d.data.groups.first { $0.id == d.selected }?.name ?? "Tasks"
        }
    }

    private var filter: some View {
        let active = d.selected != "all"
        return Menu {
            Picker("Filter Tasks", selection: $d.selected) {
                Label("All Tasks", systemImage: "tray.full").tag("all")
                Label("Ungrouped", systemImage: "square.dashed").tag("loose")
                Label("Archive", systemImage: "archivebox").tag("done")
                if !d.data.groups.isEmpty {
                    Divider()
                    ForEach(d.data.groups) { group in
                        Label(group.name, systemImage: "folder").tag(group.id)
                    }
                }
            }
            .pickerStyle(.inline).labelsHidden()
            Button("New Group…", systemImage: "plus") { d.group([]) }
        } label: {
            BarSymbol(name: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Filter tasks (\(title))")
        .accessibilityLabel("Filter tasks")
        .accessibilityValue(title)
    }

    var body: some View {
        HStack(spacing: 8) {
            if small && d.selected != "settings" {
                filter
            } else {
                Text(title).font(small ? .headline : .title3.bold()).lineLimit(1)
            }
            if d.selected == "settings" {
                Spacer(minLength: 0)
                Button("Done") { d.selected = previousList }
            } else {
                TaskSearch(d: d, small: small, suggestions: suggestions).id(d.selected)
                if !small { Spacer(minLength: 0) }
                if !d.selection.isEmpty {
                    Text("\(d.selection.count) selected").font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                if small { SettingsButton(d: d) } else { NewGroupButton(d: d) }
            }
        }
        .padding(.horizontal, small ? 10 : 16).padding(.vertical, small ? 8 : 11)
        .onChange(of: d.selected) { old, new in
            if new == "settings" { previousList = old }
        }
    }
}
