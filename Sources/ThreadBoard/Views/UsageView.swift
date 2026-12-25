import SwiftUI

struct UsageButtons: View {
    let d: Desk
    var leading = false
    @State private var hover: UsageSource?
    @State private var pinned: UsageSource?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func refresh(_ source: UsageSource) {
        switch source {
        case .codex: d.checkUsage()
        case .claude: d.checkClaudeUsage()
        }
    }

    private func dismiss() {
        pinned = nil
        hover = nil
    }

    var body: some View {
        let showCodex = d.data[showsUsage: .codex]
        let showClaude = d.data[showsUsage: .claude]
        if showCodex || showClaude {
            TimelineView(.everyMinute) { context in
                let date = context.date
                let fiveHour = d.claudeUsage?.fiveHour.flatMap { w in
                    w.reset.map { $0 <= date } == true ? nil : w
                }
                let codexProgress = UsageProgress(window: d.usage, fiveHour: nil, date: date)
                let claudeProgress = UsageProgress(
                    window: d.claudeUsage?.weekly, fiveHour: fiveHour,
                    weeklyShare: d.claudeUsage?.weeklyShare, date: date)
                HStack(spacing: 5) {
                    if showCodex {
                        button(.codex, window: d.usage, fiveHour: nil, progress: codexProgress, date: date)
                            .onChange(of: d.boardVisible && d.online, initial: true) { d.checkUsage() }
                            .onChange(of: date) {
                                if let reset = d.usage?.reset, reset <= date { d.checkUsage() }
                            }
                    }
                    if showClaude {
                        button(.claude, window: d.claudeUsage?.weekly, fiveHour: fiveHour, progress: claudeProgress, date: date)
                            .onChange(of: d.boardVisible, initial: true) { d.checkClaudeUsage() }
                            .onChange(of: date) { d.checkClaudeUsage() }
                    }
                }
                .fixedSize()
                .overlay(alignment: leading ? .bottomLeading : .bottomTrailing) {
                    if let selected = pinned ?? hover, d.data[showsUsage: selected] {
                        let claude = selected == .claude
                        UsageDetail(
                            source: selected, window: claude ? d.claudeUsage?.weekly : d.usage,
                            progress: claude ? claudeProgress : codexProgress,
                            fiveHour: claude ? fiveHour : nil, date: date, full: pinned != nil,
                            busy: claude ? d.claudeUsageBusy : d.usageBusy, allowed: claude ? nil : d.usageAllowed
                        )
                        .offset(y: -36)
                        .allowsHitTesting(pinned != nil)
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pinned != nil || hover != nil)
                .background {
                    if pinned != nil { UsageDismissal(dismiss: dismiss) }
                }
            }
            .onChange(of: d.boardVisible) { if !d.boardVisible { dismiss() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                dismiss()
            }
        }
    }

    private func button(_ source: UsageSource, window: UsageWindow?, fiveHour: UsageWindow?,
                        progress: UsageProgress, date: Date) -> some View {
        let summary = window?.countdown(date) ?? "Usage unavailable"
        return Button {
            if pinned == source { dismiss() }
            else { pinned = source; refresh(source) }
        } label: {
            HStack(spacing: 4) {
                UsageRing(source: source, progress: progress)
                if let fiveHour, fiveHour.remaining == 0, let time = fiveHour.timeUntilReset(at: date) {
                    Text("5h resets in \(time)").foregroundStyle(UsageSource.orangeText(scheme))
                        .font(.caption).monospacedDigit()
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(source.rawValue) Usage")
        .accessibilityValue(fiveHour.map { "Weekly: \(summary). 5-hour: \($0.countdown(date))" } ?? summary)
        .onHover { over in
            if over { hover = source; refresh(source) }
            else if hover == source { hover = nil }
        }
        .onDisappear {
            if pinned == source { pinned = nil }
            if hover == source { hover = nil }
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

struct UsageDetail: View {
    let source: UsageSource
    let window: UsageWindow?
    let progress: UsageProgress
    let fiveHour: UsageWindow?
    let date: Date
    let full: Bool
    let busy: Bool
    let allowed: Bool?
    @Environment(\.colorScheme) private var scheme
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
            if full {
                Text(source.rawValue).font(.headline).transition(labelTransition)
            }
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
                        UsageBar(progress: progress)
                            .transition(labelTransition)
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
            } else if source == .claude && !busy {
                Text(fiveHour == nil ? "Usage unavailable" : "Weekly limit unavailable")
            } else if window != nil {
                Text("Refreshing usage…")
            } else {
                Text(busy ? "Checking usage…" : "Usage unavailable")
            }
            if let fiveHour {
                HStack(spacing: 4) {
                    Text("5-hour · \(fiveHour.remaining)% left")
                        .fontWeight(.semibold).foregroundStyle(UsageSource.orangeText(scheme))
                    if let time = fiveHour.timeUntilReset(at: date) {
                        if full { Spacer(minLength: 0) }
                        else { Text("·").opacity(0.46) }
                        Text("Resets in \(time)").opacity(full ? 1 : 0.72)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
            } else if full && source == .claude && window != nil {
                Text("5-hour usage unavailable").opacity(0.7)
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
    let progress: UsageProgress

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.11))
            let width = geometry.size.width * progress.remaining
            Rectangle().fill(.tint)
                .frame(width: width)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(UsageSource.orange).frame(width: geometry.size.width * progress.tip)
                }
                .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
