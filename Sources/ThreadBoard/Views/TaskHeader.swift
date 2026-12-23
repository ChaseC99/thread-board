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
    @ObservedObject var d: Desk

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
    @ObservedObject var d: Desk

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

private struct TaskSearch: View {
    @Binding var query: String
    let small: Bool
    @State private var isPresented = false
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
        query = ""
        isPresented = false
    }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                if isPresented { close() } else { isPresented = true }
            } label: {
                BarSymbol(name: "magnifyingglass")
                    .foregroundStyle(isPresented ? Color.secondary : Color.primary)
            }
            .help(isPresented ? "Close search (Esc)" : "Search (⌘F)")
            .accessibilityLabel(isPresented ? "Close search" : "Search tasks")
            .background {
                Button("Find") {
                    if isPresented { focused = true } else { isPresented = true }
                }
                .keyboardShortcut("f").hidden()
            }

            if isPresented {
                HStack(spacing: 2) {
                    TextField("Search", text: $query)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .task { focused = true }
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
        .frame(maxWidth: !small && isPresented ? 216 : nil)
        .frame(height: 27)
        .background(Color.primary.opacity(isPresented ? 0.055 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.accentColor : .clear))
        .frame(maxWidth: small ? .infinity : nil, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16).delay(isPresented ? 0 : 0.05), value: isPresented)
    }
}

struct TaskHeader: View {
    @ObservedObject var d: Desk
    let small: Bool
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
                TaskSearch(query: $d.query, small: small).id(d.selected)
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
