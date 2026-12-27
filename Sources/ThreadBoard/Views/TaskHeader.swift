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
    let visibleRows: Int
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
            .frame(height: CGFloat(min(projects.count, visibleRows)) * Self.rowHeight)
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

private struct SearchScope: Identifiable {
    let id: String
    let name: String
    let symbol: String

    static let lists = [
        SearchScope(id: "all", name: "All Tasks", symbol: "tray.full"),
        SearchScope(id: "loose", name: "Ungrouped", symbol: "square.dashed"),
        SearchScope(id: "done", name: "Archive", symbol: "archivebox")
    ]
}

private struct ScopePicker: View {
    let scopes: [SearchScope]
    let selected: String
    let highlighted: String?
    let select: (SearchScope) -> Void
    @State private var hovered: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        let firstGroup = scopes.dropFirst(SearchScope.lists.count).first?.id
        VStack(alignment: .leading, spacing: 4) {
            Text("Search in").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.top, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(scopes) { scope in
                            VStack(alignment: .leading, spacing: 0) {
                                if scope.id == firstGroup {
                                    Divider().padding(.horizontal, 6)
                                    Text("Groups").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 7).frame(height: 23)
                                }
                                Button { select(scope) } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: scope.symbol).foregroundStyle(.secondary).frame(width: 17)
                                        Text(scope.name).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if selected == scope.id {
                                            Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(.tint)
                                        }
                                    }
                                    .padding(.horizontal, 7).frame(height: 30)
                                    .background(
                                        Color.accentColor.opacity(highlighted == scope.id ? 0.28 : (hovered == scope.id ? 0.16 : 0)),
                                        in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == scope.id ? .isSelected : [])
                                .onHover { inside in
                                    if inside { hovered = scope.id }
                                    else if hovered == scope.id { hovered = nil }
                                }
                            }
                        }
                    }
                }
                .frame(height: CGFloat(min(scopes.count, 6)) * 30 + (firstGroup == nil ? 0 : 24))
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: highlighted, initial: true) { proxy.scrollTo(highlighted ?? selected) }
            }
        }
        .padding(5)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

struct TaskSearch: View {
    @Bindable var d: Desk
    let small: Bool
    let suggestions: [ProjectShortcut]
    @State private var opened = false
    @State private var showingScopes = false
    @State private var suggestionsDismissed = false
    @State private var highlighted: String?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPresented: Bool { opened || !d.search.isEmpty || (small && d.selected != "all") }
    var canDismissOnOutsideClick: Bool { d.search.isEmpty && d.selected == "all" }

    private var scopes: [SearchScope] {
        SearchScope.lists + d.data.groups.map { SearchScope(id: $0.id, name: $0.name, symbol: "folder") }
    }

    private static let travelDuration = 0.19
    private static let fadeOutDuration = 0.05

    // The text and chevron appear at their final positions. Keep them out of the
    // magnifier's path on the way in and fade them first on the way back.
    private var fieldAnimation: Animation? {
        guard !reduceMotion else { return nil }
        if !small { return .easeInOut(duration: 0.16) }
        return .easeInOut(duration: Self.travelDuration).delay(isPresented ? 0 : Self.fadeOutDuration)
    }

    private var contentTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .asymmetric(
                insertion: .opacity.animation(.easeOut(duration: small ? 0.07 : 0.09).delay(small ? Self.travelDuration : 0.15)),
                removal: .opacity.animation(.easeOut(duration: Self.fadeOutDuration))
            )
    }

    private func open() {
        suggestionsDismissed = false
        showingScopes = false
        if isPresented { focused = true }
        opened = true
    }

    private func close() {
        focused = false
        showingScopes = false
        d.search = BoardSearch()
        if small { d.selected = "all" }
        opened = false
    }

    private func clickedOutside() {
        if canDismissOnOutsideClick { close() }
        else { showingScopes = false }
    }

    private func selectScope(_ scope: SearchScope) {
        d.selectSearchScope(scope.id)
        opened = true
        showingScopes = false
        suggestionsDismissed = true
        focused = true
    }

    private var showingSuggestions: Bool {
        focused && !showingScopes && !suggestionsDismissed && !suggestions.isEmpty
    }

    private func navigate(_ press: KeyPress) -> KeyPress.Result {
        guard showingScopes || showingSuggestions,
              press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else {
            return .ignored
        }
        let keys = showingScopes ? scopes.map(\.id) : suggestions.map(\.key)
        let down = press.key == .downArrow
        let current = keys.firstIndex { $0 == highlighted } ?? (down ? -1 : 0)
        highlighted = keys[(current + (down ? 1 : -1) + keys.count) % keys.count]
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
        if showingScopes {
            if let scope = scopes.first(where: { $0.id == highlighted }) { selectScope(scope) }
            else { showingScopes = false }
        } else if showingSuggestions, let highlighted, let project = suggestions.first(where: { $0.key == highlighted }) {
            select(project)
        } else {
            suggestionsDismissed = true
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if small && !isPresented {
                HStack(spacing: 5) {
                    UsageButtons(d: d, leading: true)
                    BoardStatus(d: d)
                }
                .frame(height: 32)
                .transition(contentTransition)
            }
            // Keep the same field and leading button mounted as the trailing edge stays put.
            VStack(spacing: 5) {
                if small && showingSuggestions { projectSuggestions }
                field.frame(height: small ? 32 : 27)
            }
            .font(.body).foregroundStyle(.primary)
        }
        .background {
            Button("Find", action: open).keyboardShortcut("f").hidden()
        }
        .onChange(of: d.search) {
            highlighted = nil
            showingScopes = false
            suggestionsDismissed = false
        }
        .onChange(of: showingScopes) { highlighted = nil }
        .onChange(of: focused) { if focused { opened = true } }
        .onChange(of: showingSuggestions) {
            if !showingSuggestions { highlighted = nil }
        }
        .animation(fieldAnimation, value: isPresented)
    }

    private var projectSuggestions: some View {
        ScrollViewReader { proxy in
            ProjectSuggestions(
                d: d, projects: suggestions, visibleRows: small ? 3 : 5, highlighted: highlighted, select: select
            )
            .onChange(of: highlighted) {
                if let key = highlighted ?? suggestions.first?.key { proxy.scrollTo(key) }
            }
        }
        .background { OverlayDismissal { suggestionsDismissed = true } }
    }

    private var field: some View {
        HStack(spacing: 2) {
            if small {
                let name = scopes.first { $0.id == d.selected }?.name ?? "All Tasks"
                Button {
                    guard isPresented else { open(); return }
                    suggestionsDismissed = true
                    showingScopes.toggle()
                    focused = true
                } label: {
                    HStack(spacing: 0) {
                        if d.selected == "all" {
                            BarSymbol(name: "magnifyingglass")
                                .scaleEffect(isPresented ? 0.82 : 1)
                                .opacity(isPresented ? 0.6 : 1)
                        } else {
                            Text(name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                                .padding(.leading, 5).padding(.trailing, 3)
                        }
                        if isPresented {
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                                .rotationEffect(.degrees(showingScopes ? 180 : 0))
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: showingScopes)
                                .padding(.trailing, 5)
                                .transition(contentTransition)
                        }
                    }
                    .frame(height: 21)
                    .background(Color.accentColor.opacity(d.selected == "all" ? 0 : 0.18), in: RoundedRectangle(cornerRadius: 5))
                    .padding(.leading, isPresented ? 3 : 0).frame(height: 26).contentShape(Rectangle())
                }
                .help(isPresented ? "Search in \(name)" : "Search (⌘F)")
                .accessibilityLabel(isPresented ? "Search in" : "Search tasks")
                .accessibilityValue(isPresented ? (showingScopes ? "\(name), expanded" : "\(name), collapsed") : "")
            } else if d.search.project == nil {
                Button(action: isPresented ? close : open) {
                    BarSymbol(name: "magnifyingglass")
                        .foregroundStyle(isPresented ? Color.secondary : Color.primary)
                }
                .help(isPresented ? "Close search (Esc)" : "Search (⌘F)")
                .accessibilityLabel(isPresented ? "Close search" : "Search tasks")
            }

            if isPresented {
                if let key = d.search.project {
                    ProjectFilter(name: d.data.projects[key] ?? key, remove: removeProject)
                        .layoutPriority(small ? 0 : 1)
                }
                HStack(spacing: 2) {
                    TextField("Search", text: $d.search.text)
                        .textFieldStyle(.plain)
                        .frame(minWidth: 44)
                        .focused($focused)
                        .task {
                            await Task.yield()
                            if !Task.isCancelled { focused = true }
                        }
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
                    let clearsText = small && !d.search.text.isEmpty
                    Button {
                        if clearsText {
                            d.search.text = ""
                            focused = true
                        } else {
                            close()
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: small ? 13 : 16))
                            .foregroundStyle(.secondary)
                            .frame(width: small ? 22 : 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help(clearsText ? "Clear text" : "Close search (Esc)")
                    .accessibilityLabel(clearsText ? "Clear text" : "Close search")
                }
                .transition(contentTransition)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: isPresented ? (small ? .infinity : (d.search.project == nil ? 216 : 292)) : nil, alignment: .leading)
        .frame(height: 27)
        .background(Color.primary.opacity(isPresented ? 0.055 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.accentColor : .clear))
        .background {
            if isPresented && !showingScopes && canDismissOnOutsideClick {
                OverlayDismissal(mode: .search, dismiss: clickedOutside)
            }
        }
        .overlay(alignment: small ? .bottomLeading : .topLeading) {
            if showingScopes {
                ScopePicker(scopes: scopes, selected: d.selected, highlighted: highlighted, select: selectScope)
                    // Treat the picker and the field below it as one click area.
                    .padding(.bottom, 32)
                    .background {
                        OverlayDismissal(mode: .search, onEscape: { showingScopes = false }, dismiss: clickedOutside)
                    }
            } else if !small && showingSuggestions {
                projectSuggestions.offset(y: 32)
            }
        }
    }
}

struct TaskHeader: View {
    let d: Desk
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

    var body: some View {
        HStack(spacing: 8) {
            if small && d.selected != "settings" {
                SettingsButton(d: d)
            } else {
                Text(title).font(small ? .headline : .title3.bold()).lineLimit(1)
            }
            if d.selected == "settings" {
                Spacer(minLength: 0)
                Button("Done") { d.selected = previousList }
            } else {
                if !small { TaskSearch(d: d, small: false, suggestions: suggestions).id(d.selected) }
                Spacer(minLength: 0)
                if !d.selection.isEmpty {
                    Text("\(d.selection.count) selected").font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                NewGroupButton(d: d)
                    .foregroundStyle(small && d.selection.isEmpty ? Color.secondary : Color.primary)
            }
        }
        .padding(.horizontal, small ? 10 : 16).padding(.vertical, small ? 8 : 11)
        .onChange(of: d.selected) { old, new in
            if new == "settings" { previousList = old }
        }
    }
}
