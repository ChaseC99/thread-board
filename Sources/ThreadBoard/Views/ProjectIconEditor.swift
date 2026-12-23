import SwiftUI
import UniformTypeIdentifiers

extension View {
    func projectEditor(for project: ProjectShortcut, style: Binding<ProjectIconStyle>,
                       isPresented: Binding<Bool>, rename: @escaping (String) -> Void) -> some View {
        overlay {
            ProjectSecondaryClick { isPresented.wrappedValue = true }.accessibilityHidden(true)
        }
        .popover(isPresented: isPresented) {
            ProjectIconEditor(project: project, style: style, rename: rename)
        }
    }
}

struct ProjectIconEditor: View {
    let project: ProjectShortcut
    @Binding var style: ProjectIconStyle
    let rename: (String) -> Void
    @State private var name: String
    @State private var invalidImage = false
    @Environment(\.dismiss) private var dismiss

    init(project: ProjectShortcut, style: Binding<ProjectIconStyle>, rename: @escaping (String) -> Void) {
        self.project = project
        _style = style
        self.rename = rename
        _name = State(initialValue: project.name)
    }

    var body: some View {
        let preview = ProjectShortcut(name: name.isEmpty ? project.key : name, path: project.path)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button {
                    chooseImage(badge: false)
                } label: {
                    ProjectIcon(project: preview, style: style, size: 42)
                        .padding(6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-6)
                .accessibilityLabel("Change project icon")
                TextField("Project name", text: $name, prompt: Text(project.key))
                    .labelsHidden().font(.headline)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(finish)
                    .accessibilityLabel("Project display name")
                Button(action: finish) {
                    Image(systemName: "checkmark").font(.body.bold())
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                .accessibilityLabel("Done").help("Done")
            }
            Divider()
            BadgePicker(selected: style.badge) {
                style.overlay = $0
            } custom: {
                chooseImage(badge: true)
            }
        }
        .padding(16).frame(width: 336)
        .alert("Can’t read this image", isPresented: $invalidImage) { Button("OK") {} }
    }

    private func finish() {
        if name != project.name { rename(name) }
        dismiss()
    }

    private func chooseImage(badge: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = badge ? "Choose a badge image" : "Choose a project icon"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = ProjectArtwork.importImage(url, badge: badge) else { invalidImage = true; return }
        if badge { style.overlay = .thumbnail(data) } else { style.base = .thumbnail(data) }
    }
}

private struct BadgePicker: View {
    let selected: ProjectIconStyle.Overlay
    let select: (ProjectIconStyle.Overlay) -> Void
    let custom: () -> Void
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Badge").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Self.columns, spacing: 6) {
                ForEach(ProjectSymbol.allCases) { symbol in
                    BadgeChoice(title: symbol.rawValue, selected: selected == .symbol(symbol)) {
                        select(.symbol(symbol))
                    } label: {
                        ProjectBadge(overlay: .symbol(symbol), size: 24)
                    }
                }
                BadgeChoice(title: "None", selected: selected == .none) {
                    select(.none)
                } label: {
                    Image(systemName: "circle.slash").font(.title2)
                }
                BadgeChoice(title: "Custom", selected: isCustom, action: custom) {
                    Image(systemName: "plus.circle").font(.title2)
                }
            }
        }
    }

    private var isCustom: Bool {
        if case .thumbnail = selected { return true }
        return false
    }
}

private struct BadgeChoice<Label: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        Button(action: action) {
            VStack(spacing: 4) {
                label().frame(width: 24, height: 24)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.accentColor.opacity(selected ? 0.16 : 0), in: shape)
            .overlay(shape.strokeBorder(Color.accentColor.opacity(selected ? 0.85 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Leave primary clicks and keyboard activation with the SwiftUI button.
private struct ProjectSecondaryClick: NSViewRepresentable {
    let edit: () -> Void

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.edit = edit }

    final class Target: NSView {
        var edit: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown ||
                  (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) { edit?() }
        override func mouseDown(with event: NSEvent) { edit?() }
    }
}
