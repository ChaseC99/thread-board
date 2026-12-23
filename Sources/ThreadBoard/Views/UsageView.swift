import SwiftUI

struct UsageButton: View {
    @ObservedObject var d: Desk
    var leading = false
    @State private var hover = false
    @State private var pinned = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var window: UsageWindow? { d.usage.first(where: { $0.minutes == 10080 }) ?? d.usage.first }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let date = context.date
            Button {
                d.checkUsage()
                pinned.toggle()
            } label: {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.32), lineWidth: 2.2)
                    if let w = window, w.reset.map({ $0 > date }) ?? true {
                        Circle().trim(from: 0, to: CGFloat(w.remaining) / 100)
                            .stroke(Color.primary.opacity(0.84), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        if let elapsed = w.elapsed(date) {
                            Capsule().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 3.5, height: 7)
                                .overlay(Capsule().fill(Color.primary.opacity(0.72)).frame(width: 1.5, height: 6))
                                .offset(y: -10).rotationEffect(.degrees(-360 * elapsed))
                        }
                    }
                }.frame(width: 20, height: 20).padding(5).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Codex Usage")
                .accessibilityValue(window?.countdown(date) ?? "Unavailable")
                .onAppear { d.checkUsage() }
                .onChange(of: date) { if let reset = window?.reset, reset <= date { d.checkUsage() } }
                .onHover { over in
                    hover = over
                    if over { d.checkUsage() }
                }
                .overlay(alignment: leading ? .bottomLeading : .bottomTrailing) {
                    if hover || pinned {
                        UsageDetail(
                            window: window, date: date, full: pinned, busy: d.usageBusy, allowed: d.usageAllowed
                        )
                        .offset(y: -34)
                        .allowsHitTesting(pinned)
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hover || pinned)
                .background {
                    if pinned {
                        UsageDismissal {
                            pinned = false
                            hover = false
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    pinned = false
                    hover = false
                }
        }
    }
}

// Observe only this app while expanded. Let clicks outside continue to their target.
private struct UsageDismissal: NSViewRepresentable {
    let dismiss: () -> Void
    class Anchor: NSView {
        var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
            [weak anchor] event in
            guard let anchor else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    dismiss()
                    return nil
                }
            } else if event.window !== anchor.window
                || !anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
            {
                dismiss()
            }
            return event
        }
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.monitor = nil
    }
}

private struct UsageDetail: View {
    let window: UsageWindow?
    let date: Date
    let full: Bool
    let busy: Bool
    let allowed: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The percentage leads on expansion. Let the countdown slide clear before collapsing.
    private var panelAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let spring = Animation.spring(duration: 0.28, bounce: 0.22)
        return full ? spring : spring.delay(0.05)
    }

    private var countdownAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let spring = Animation.snappy(duration: 0.24)
        return full ? spring.delay(0.04) : spring
    }

    private var labelTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .asymmetric(
                insertion: .opacity.animation(.easeOut(duration: 0.08).delay(0.16)),
                removal: .opacity.animation(.easeOut(duration: 0.04))
            )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: full ? 11 : 10)
        let layout =
            full
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))
        VStack(alignment: .leading, spacing: 10) {
            if let window, window.reset.map({ $0 > date }) ?? true {
                let time = window.timeUntilReset(at: date)
                layout {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(window.remaining)%")
                            .font(.system(size: full ? 18 : 12, weight: full ? .semibold : .bold))
                            .monospacedDigit()
                        Text("remaining")
                            .font(.system(size: full ? 13 : 12, weight: .medium))
                            .padding(.leading, full ? 5 : 3)
                        if full {
                            Spacer(minLength: 4)
                            Text(window.limitLabel).opacity(0.7).transition(labelTransition)
                        }
                    }
                    .geometryGroup()
                    if full {
                        UsageBar(remaining: window.remaining).transition(labelTransition)
                    } else if time != nil {
                        Text("·").bold().opacity(0.46).padding(.horizontal, 6)
                            .accessibilityHidden(true).transition(labelTransition)
                    }
                    if let reset = window.reset, let time {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("Resets in \(time)")
                                .monospacedDigit().fontWeight(full ? .medium : .regular)
                                .opacity(full ? 1 : 0.72)
                                .geometryGroup()
                                .animation(countdownAnimation, value: full)
                            if full {
                                Spacer(minLength: 0)
                                Text(
                                    "\(reset, format: .dateTime.month(.abbreviated).day()), \(reset, format: .dateTime.hour().minute())"
                                )
                                .opacity(0.7).transition(labelTransition)
                            }
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            } else if window != nil {
                Text("Refreshing usage…")
            } else {
                Text(busy ? "Checking usage…" : "Usage unavailable")
            }
            if full && allowed == false {
                Text("Included usage is unavailable.").foregroundStyle(.orange).transition(labelTransition)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(nsColor: .labelColor))
        .padding(.horizontal, 12)
        .padding(.vertical, full ? 11 : 7)
        .frame(width: full ? 252 : nil, alignment: .leading)
        .fixedSize()
        .background(.regularMaterial, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .animation(panelAnimation, value: full)
    }
}

private struct UsageBar: View {
    let remaining: Int

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.11))
            Capsule().fill(.tint).frame(width: geometry.size.width * CGFloat(remaining) / 100)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
