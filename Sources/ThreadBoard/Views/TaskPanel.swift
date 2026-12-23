import SwiftUI

final class TaskPanel: NSPanel {
    let desk: Desk
    weak var anchor: NSStatusBarButton?
    var monitor: Any?
    var local: Any?
    var height: CGFloat = 360
    override var canBecomeKey: Bool { true }

    init(desk: Desk) {
        self.desk = desk
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 360), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .popUpMenu
        collectionBehavior = [.transient, .canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        let host = NSHostingController(
            rootView: MenuBarView(
                d: desk,
                resize: { [weak self] h in
                    guard let self else { return }
                    self.height = h
                    if self.isVisible { self.position() }
                }, close: { [weak self] in self?.dismiss() }))
        host.sizingOptions = []
        contentViewController = host
        NotificationCenter.default.addObserver(
            self, selector: #selector(dismiss), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(dismiss), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    static func bounds(_ visible: NSRect, _ button: NSRect, _ preferred: CGFloat) -> NSRect {
        let space = visible.insetBy(dx: 6, dy: 5)
        let top = min(space.maxY, button.minY - 4)
        let width = min(304, space.width)
        let h = min(preferred, 484, max(0, top - space.minY))
        return NSRect(
            x: min(space.maxX - width, max(space.minX, button.midX - width / 2)), y: top - h, width: width, height: h)
    }

    func position() {
        guard let b = anchor, let w = b.window, let screen = w.screen else { return }
        let f = Self.bounds(screen.visibleFrame, w.convertToScreen(b.convert(b.bounds, to: nil)), height)
        if frame != f { setFrame(f, display: true) }
    }

    func present(_ b: NSStatusBarButton) {
        desk.menuVisible = true
        desk.refreshIfNeeded()
        anchor = b
        position()
        makeKeyAndOrderFront(nil)
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.dismiss() }
        local = NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown)) { [weak self] e in
            if e.type == .keyDown {
                if e.keyCode == 53 {
                    self?.dismiss()
                    return nil
                }
            } else if e.window != self && e.window != self?.anchor?.window && e.window?.level != .popUpMenu {
                self?.dismiss()
            }
            return e
        }
    }

    @objc func dismiss() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        if let l = local {
            NSEvent.removeMonitor(l)
            local = nil
        }
        desk.menuVisible = false
        orderOut(nil)
    }
}
