import SwiftUI

private struct RunningSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A row can return to Running without getting a new identity.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / 1.3
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? 0 : 360 * turns.truncatingRemainder(dividingBy: 1)))
        }
        .frame(width: 12, height: 12)
    }
}

struct Badge: View {
    let phase: Phase
    var check: Checkmark = .hidden
    private var label: String {
        guard phase == .finished else { return phase.label }
        switch check {
        case .opened: return "Finished, opened"
        case .unopened: return "Finished, unopened"
        case .hidden: return phase.label
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .running: RunningSpinner()
            case .input, .attention:
                Image(systemName: "hand.raised")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.blue)
            case .finished:
                if check != .hidden {
                    Image(systemName: "checkmark").fontWeight(.bold)
                        .foregroundStyle(check == .opened ? Color.secondary : Color.green)
                } else {
                    Color.clear
                }
            case .stopped: Image(systemName: "stop.circle").foregroundStyle(.secondary)
            case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            case .untracked: EmptyView()
            }
        }.frame(width: 18, height: 18).accessibilityLabel(label).help(
            phase == .attention ? "Open the chat to review a possible approval request." : label)
    }
}

struct Actions: View {
    let d: Desk
    let e: Entry
    let archived: Bool
    var compact = false

    var body: some View {
        let multiple = !compact && d.selection.count > 1 && d.selection.contains(e.id)
        let ids = multiple ? d.selection : [e.id]
        if multiple {
            Button("Group Selection…") { d.group(ids) }
        } else {
            if archived {
                Button("Restore", systemImage: "arrow.uturn.backward") { d.restore(ids) }
            } else {
                Button("Archive", systemImage: "archivebox") { d.archive(ids) }
            }
            Button("Open in \(e.app.rawValue)", systemImage: "arrow.up.right") { d.open(e) }
            Button("Copy Chat Link", systemImage: "link") { d.copy(e) }
        }
        if !compact {
            if !multiple {
                Divider()
                Button("Rename Locally…") { d.alias(e) }
            }
            Menu(multiple ? "Move Selected To" : "Move to") {
                Button("Ungrouped") { d.data.move(ids, to: nil) }
                ForEach(d.data.groups) { g in Button(g.name) { d.data.move(ids, to: g.id) } }
                if !multiple { Button("New Group…") { d.group(ids) } }
            }
            if multiple {
                if archived { Button("Restore Selected") { d.restore(ids) } }
                else { Button("Archive Selected") { d.archive(d.archivableSelection) } }
            }
        }
    }
}

struct TaskScrollView<Content: View>: View {
    var newestLast = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                // Older fills the spare space on the history side of the list.
                VStack(spacing: 0) { content() }
                    .frame(minHeight: viewport.size.height, alignment: newestLast ? .bottom : .top)
            }
            .defaultScrollAnchor(newestLast ? .bottom : nil)
        }
    }
}

struct DropOutline: View {
    let targeted: Bool
    let compact: Bool
    let inset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: compact ? 7 : 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.38), lineWidth: 1.5)
            .padding(.horizontal, inset / 2).padding(.vertical, 1)
            .opacity(targeted ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targeted)
            .allowsHitTesting(false)
    }
}

struct RecentSection<Content: View>: View {
    let enabled: Bool
    let empty: Bool
    let compact: Bool
    var inset: CGFloat = 0
    let restore: (Set<String>) -> Void
    @ViewBuilder let content: () -> Content
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            if empty && enabled {
                Label("Drop here to restore", systemImage: "arrow.uturn.backward")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(height: compact ? 28 : 40)
            } else {
                content()
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .overlay { DropOutline(targeted: targeted, compact: compact, inset: inset) }
        .onDrop(of: enabled ? [TaskDrop.restorable] : [], delegate: TaskDrop(targeted: $targeted, perform: restore))
    }
}

enum BoardAnchor { case older, recent }

struct OlderSection<Content: View>: View {
    let count: Int
    @Binding var expanded: Bool
    let compact: Bool
    var inset: CGFloat = 0
    var aboveRecent = false
    let archive: (Set<String>) -> Void
    @ViewBuilder let content: () -> Content
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spacing: CGFloat { compact ? 0 : 1 }
    @ViewBuilder private var rows: some View {
        if expanded && count > 0 { LazyVStack(spacing: spacing) { content() } }
    }

    var body: some View {
        let direction = aboveRecent ? "chevron.up" : "chevron.down"
        // Keep the button out of the lazy stack's first estimate of the row heights.
        VStack(spacing: spacing) {
            if aboveRecent { rows }
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: targeted ? "archivebox.fill" : (expanded ? direction : "chevron.right"))
                        .font(.caption.bold()).frame(width: 12).accessibilityHidden(true)
                    Text("Older").fontWeight(.semibold)
                    Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                    Capsule().fill(Color.secondary.opacity(targeted ? 0.65 : 0.20)).frame(height: targeted ? 2 : 1)
                }.font(.callout).foregroundStyle(targeted ? Color.primary : Color.secondary)
                    .padding(.horizontal, 9).frame(height: compact ? 28 : 34).contentShape(Rectangle())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targeted)
            }.buttonStyle(.plain)
                .help(
                    aboveRecent
                        ? "Archived threads and chats inactive for an hour. Drop here or above to archive."
                        : "Archived threads and chats inactive for an hour. Drop here or below to archive."
                )
                .accessibilityHint(
                    aboveRecent ? "Drop here or above to archive threads." : "Drop here or below to archive threads."
                )
                .id(BoardAnchor.older)
            if !aboveRecent { rows }
        }
        .padding(.horizontal, inset).padding(aboveRecent ? .top : .bottom, compact ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: aboveRecent ? .bottom : .top)
        .contentShape(Rectangle())
        .overlay { DropOutline(targeted: targeted, compact: compact, inset: inset) }
        .onDrop(of: [TaskDrop.current], delegate: TaskDrop(targeted: $targeted, perform: archive))
    }
}

struct ChatLabel: View {
    enum Layout {
        case board(project: String?, font: Font)
        case menu(weight: Font.Weight)
    }

    let title: String
    let app: ChatApp
    let archived: Bool
    let layout: Layout

    var body: some View {
        let heading = Text(title).font(.callout)
            .foregroundStyle(Color.primary.opacity(archived ? 0.78 : 1)).lineLimit(1)
        let appName = Text(app.rawValue).fixedSize()
        switch layout {
        case .board(let project, let font):
            VStack(alignment: .leading, spacing: 2) {
                heading.fontWeight(.medium)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let project, !project.isEmpty {
                        Text(project).lineLimit(1)
                        Text("·").accessibilityHidden(true)
                    }
                    appName
                }
                .font(font).foregroundStyle(.secondary)
            }
        case .menu(let weight):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                heading.fontWeight(weight)
                appName.font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct ChatRowHighlight: ViewModifier {
    let current: Bool
    let hovered: Bool
    let selected: Bool
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fill: Color {
        if selected { return .accentColor.opacity(hovered ? 0.26 : 0.21) }
        if current { return .primary.opacity(hovered ? 0.17 : 0.13) }
        return compact ? .accentColor.opacity(hovered ? 0.14 : 0) : .primary.opacity(hovered ? 0.07 : 0)
    }

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: compact ? 7 : 8)
                    .fill(fill)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            }
            .accessibilityValue(current ? Text("Current chat") : Text(""))
    }
}

// Let clicks outside continue to their target.
struct OverlayDismissal: NSViewRepresentable {
    enum Mode { case popover, search }
    var mode: Mode = .popover
    var onEscape: (() -> Void)?
    let dismiss: () -> Void
    final class Anchor: NSView {
        var monitor: Any?
        var outsideMonitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func isOutside(_ point: NSPoint, in window: NSWindow?) -> Bool {
            window !== self.window || !bounds.contains(convert(point, from: nil))
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        var clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if mode == .search {
            anchor.outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { _ in dismiss() }
            // Let the clicked control finish its action before dismissing search.
            clicks = [.leftMouseUp, .rightMouseDown, .otherMouseDown]
        }
        anchor.monitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) {
            [weak anchor] event in
            guard let anchor else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53, event.window === anchor.window {
                    (onEscape ?? dismiss)()
                    return nil
                }
            } else if anchor.isOutside(event.locationInWindow, in: event.window) {
                if event.type == .leftMouseUp {
                    DispatchQueue.main.async { [weak anchor] in
                        if anchor?.monitor != nil { dismiss() }
                    }
                } else {
                    dismiss()
                }
            }
            return event
        }
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        if let monitor = view.outsideMonitor { NSEvent.removeMonitor(monitor) }
        view.monitor = nil
        view.outsideMonitor = nil
    }
}
