import SwiftUI

struct ChatRowButton<Label: View>: View {
    let d: Desk
    let entry: Entry
    let archived: Bool
    var compact = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    private var statusWidth: CGFloat { compact ? 32 : 38 }

    private func rowLabel(hideBadge: Bool = false) -> some View {
        label()
            .padding(.trailing, statusWidth)
            .overlay(alignment: .trailing) {
                if !hideBadge {
                    Badge(phase: d.phase(entry), check: d.checkmark(entry))
                        .frame(width: statusWidth)
                }
            }
            .contentShape(Rectangle())
    }

    var body: some View {
        let selected = !compact && d.selection.contains(entry.id)
        Button(action: action) { rowLabel(hideBadge: hovered) }
            .buttonStyle(.plain)
            .modifier(ChatRowHighlight(current: d.isCurrent(entry), hovered: hovered, selected: selected, compact: compact))
            .overlay {
                ChatDragSource(click: action) { size, scale in
                    let ids = selected ? d.selection : [entry.id]
                    let payload = TaskDrop.pasteboardItem(ids, archived: archived, desk: d)
                    let item = NSDraggingItem(pasteboardWriter: payload)
                    let preview = rowLabel()
                        .frame(width: size.width, height: size.height)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .environment(\.colorScheme, colorScheme)
                    let renderer = ImageRenderer(content: preview)
                    renderer.scale = scale
                    item.setDraggingFrame(CGRect(origin: .zero, size: size), contents: renderer.nsImage)
                    return item
                }
                .accessibilityHidden(true)
            }
            // Keep the row action above the drag source so its click never opens the chat.
            .overlay(alignment: .trailing) {
                if hovered {
                    ThreadActionButton(archived: archived, compact: compact) {
                        if archived { d.restore([entry.id]) }
                        else { d.archive([entry.id]) }
                    }
                    .frame(width: statusWidth)
                }
            }
            .onHover { hovered = $0 }
            .contextMenu { Actions(d: d, e: entry, archived: archived, compact: compact) }
    }
}

private struct ThreadActionButton: View {
    let archived: Bool
    let compact: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size: CGFloat = compact ? 20 : 24
        let shape = RoundedRectangle(cornerRadius: 5)
        Button(action: action) {
            Label(
                archived ? "Restore thread" : "Archive thread",
                systemImage: archived ? "arrow.uturn.backward" : "archivebox"
            )
                .labelStyle(.iconOnly)
                .font(.callout.weight(.medium))
                .frame(width: size, height: size)
                .background(.primary.opacity(hovered ? 0.12 : 0), in: shape)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(archived ? "Restore thread" : "Archive thread (⌘Z to undo)")
    }
}

// Handle the primary press in one place so a button press can't swallow the drag.
// The SwiftUI button still owns keyboard activation, accessibility and the context menu.
private struct ChatDragSource: NSViewRepresentable {
    let click: () -> Void
    let makeItem: (CGSize, CGFloat) -> NSDraggingItem

    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) { view.row = self }

    final class Source: NSView, NSDraggingSource {
        var row: ChatDragSource?
        private var press: NSPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown || event.modifierFlags.contains(.control) { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            press = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press, let row else { return }
            let point = event.locationInWindow
            guard hypot(point.x - press.x, point.y - press.y) >= 3 else { return }
            self.press = nil
            let item = row.makeItem(bounds.size, window?.backingScaleFactor ?? 1)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            guard press != nil else { return }
            press = nil
            if visibleRect.contains(convert(event.locationInWindow, from: nil)) { row?.click() }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
            -> NSDragOperation
        {
            context == .withinApplication ? .move : .copy
        }
    }
}
