import SwiftUI

struct ProjectDockLayout {
    static let columns = 3
    private(set) var rows: Int
    private(set) var compact = false
    // Extend each button into the existing gap above its artwork.
    var topInset: CGFloat { compact ? 6 : 10 }
    var rowSpacing: CGFloat { (compact ? 8 : 14) - topInset }
    var iconSize: CGFloat { compact ? 30 : 42 }
    var labelSpacing: CGFloat { compact ? 6 : 8 }
    var rowHeight: CGFloat { topInset + iconSize + labelSpacing + (compact ? 28 : 30) }
    var capacity: Int { rows * Self.columns }
    var height: CGFloat {
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowSpacing - topInset
    }

    init(availableHeight: CGFloat, count: Int) {
        rows = (count + Self.columns - 1) / Self.columns
        while rows > 0 && height > availableHeight {
            if compact { rows -= 1 }
            compact.toggle()
        }
    }
}

struct ProjectDock: View {
    @Bindable var d: Desk
    let projects: [ProjectShortcut]
    let layout: ProjectDockLayout
    @State private var more = false
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: ProjectDockLayout.columns)

    var body: some View {
        let paged = projects.count + 1 > layout.capacity
        let visible = projects.dropFirst(paged && more ? layout.capacity : 0).prefix(layout.capacity)
        LazyVGrid(columns: Self.columns, spacing: layout.rowSpacing) {
            ForEach(visible) { project in
                ProjectTile(project: project, style: $d.data[iconFor: project], layout: layout) {
                    d.newChat(in: project)
                } rename: { name in
                    d.data.renameProject(project, to: name)
                }
            }
            if !paged || more {
                DockButton(name: "New chat", layout: layout, open: { d.newChat() }) {
                    let shape = RoundedRectangle(cornerRadius: layout.iconSize * 0.235, style: .continuous)
                    Image(systemName: "plus")
                        .font(.system(size: layout.iconSize * 0.49, weight: .medium))
                        .frame(width: layout.iconSize, height: layout.iconSize)
                        .background(.primary.opacity(0.08), in: shape)
                        .overlay(shape.strokeBorder(.primary.opacity(0.15)))
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("New Codex chat without a project")
            }
        }
        .overlay(alignment: .trailing) {
            if paged {
                Button {
                    more.toggle()
                } label: {
                    Image(systemName: more ? "chevron.left" : "chevron.right")
                        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: layout.rowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 14)
                .help(more ? "Show newest projects" : "Show more projects")
                .accessibilityLabel(more ? "Show newest projects" : "Show more projects")
            }
        }
        .onChange(of: paged) { more = false }
        .onChange(of: projects.first?.id) { more = false }
    }
}

private struct DockButton<Icon: View>: View {
    let name: String
    let layout: ProjectDockLayout
    let open: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: layout.labelSpacing) {
                icon()
                Text(name)
                    .font(.system(size: layout.compact ? 11 : 11.5, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: true)
                    .minimumScaleFactor(0.92)
            }
            .padding(.horizontal, 4)
            .padding(.top, layout.topInset)
            .frame(maxWidth: .infinity).frame(height: layout.rowHeight, alignment: .top)
            .background(.primary.opacity(hovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct ProjectTile: View {
    let project: ProjectShortcut
    @Binding var style: ProjectIconStyle
    let layout: ProjectDockLayout
    let open: () -> Void
    let rename: (String) -> Void
    @State private var editing = false

    var body: some View {
        DockButton(name: project.name, layout: layout, open: open) {
            ProjectIcon(project: project, style: style, size: layout.iconSize)
        }
        .projectEditor(for: project, style: $style, isPresented: $editing, rename: rename)
        .accessibilityLabel("New Codex chat in \(project.name)")
        .accessibilityAction(named: "Edit Project") { editing = true }
    }
}

struct ProjectIcon: View {
    let project: ProjectShortcut
    let style: ProjectIconStyle
    let size: CGFloat

    private var placeholder: Color {
        let colors: [Color] = [.purple, .indigo, .brown, .teal, .red, .cyan, .mint, .pink, .orange, .blue]
        let index = project.key.utf8.reduce(0) { ($0 * 31 + Int($1)) % colors.count }
        return colors[index]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
        ZStack {
            if let icon = style.iconData.flatMap(ProjectArtwork.decode) {
                Image(decorative: icon, scale: 1).resizable().interpolation(.high).scaledToFit()
            } else {
                shape.fill(placeholder.gradient)
                Text(project.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.56, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size).clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.12), radius: 1.2, y: 1)
        .overlay(alignment: .bottomTrailing) {
            let badgeSize = (size * 0.48).rounded()
            ProjectBadge(overlay: style.badge, size: badgeSize)
                .offset(x: badgeSize * 0.22, y: badgeSize * 0.18)
        }
        .accessibilityHidden(true)
    }
}

struct ProjectBadge: View {
    let overlay: ProjectIconStyle.Overlay
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    private var symbol: ProjectSymbol? {
        if case .symbol(let mark) = overlay { return mark }
        return nil
    }

    var body: some View {
        let image: CGImage? = if case .thumbnail(let data) = overlay { ProjectArtwork.decode(data) } else { nil }
        if symbol != nil || image != nil {
            ZStack {
                Circle().fill(scheme == .dark ? Color(white: 0.96) : Color(white: 0.12))
                if let symbol {
                    if symbol == .android {
                        AndroidMark(ink: scheme == .dark ? .black : .white)
                    } else {
                        (scheme == .dark ? Color.black : Color.white)
                            .frame(width: size * 0.72, height: size * 0.66)
                            .mask {
                                Image(systemName: symbol.systemName)
                                    .resizable().scaledToFit().fontWeight(symbol == .api ? .heavy : .semibold)
                                    .symbolRenderingMode(.monochrome)
                            }
                            .offset(y: symbol == .apple ? -size * 0.025 : 0)
                    }
                } else if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().saturation(0)
                }
            }
            .frame(width: size, height: size).clipShape(Circle())
            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(-1.4))
        }
    }
}

private extension ProjectSymbol {
    var systemName: String {
        switch self {
        case .android: "android"
        case .apple: "apple.logo"
        case .web: "globe"
        case .ai: "sparkles"
        case .api: "chevron.left.forwardslash.chevron.right"
        case .data: "cylinder.split.1x2.fill"
        case .server: "server.rack"
        case .design: "paintbrush.fill"
        case .terminal: "terminal.fill"
        case .desktop: "desktopcomputer"
        }
    }
}

private struct AndroidMark: View {
    let ink: Color

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 32, y: size.height / 32)
            var head = Path()
            head.move(to: CGPoint(x: 4, y: 23))
            head.addCurve(to: CGPoint(x: 28, y: 23), control1: CGPoint(x: 5, y: 8), control2: CGPoint(x: 27, y: 8))
            head.closeSubpath()
            var antennae = Path()
            for x in [11.0, 21.0] {
                head.addEllipse(in: CGRect(x: x - 1.2, y: 16.7, width: 2.4, height: 2.4))
                antennae.move(to: CGPoint(x: x < 16 ? 8 : 24, y: 8.5))
                antennae.addLine(to: CGPoint(x: x, y: 13.5))
            }
            context.fill(head, with: .color(ink), style: FillStyle(eoFill: true))
            context.stroke(antennae, with: .color(ink), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
        }
    }
}
