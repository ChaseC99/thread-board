import SwiftUI

struct BoardExtrasLayout {
    static let activityHeight: CGFloat = 188
    static let pagerHeight: CGFloat = 34
    static let compactLinksHeight: CGFloat = 48
    static let fullLinksHeight: CGFloat = 146
    let dock: ProjectDockLayout
    let showActivity: Bool
    let compactLinks: Bool
    let gap: CGFloat

    init(height: CGFloat, count: Int) {
        let margin: CGFloat = 12
        let minimumGap: CGFloat = 14
        // The last tile always opens a new chat without specifying a directory.
        dock = ProjectDockLayout(
            availableHeight: height - Self.compactLinksHeight - margin - minimumGap, count: count + 1)
        let remaining = height - dock.height
        let gaps: CGFloat = dock.rows > 0 ? 2 : 1
        let activitySpace = Self.activityHeight + gaps * Self.pagerHeight + margin
        showActivity = remaining >= activitySpace + Self.compactLinksHeight
        compactLinks = remaining < activitySpace + Self.fullLinksHeight
        let spare = remaining - (compactLinks ? Self.compactLinksHeight : Self.fullLinksHeight)
        if showActivity {
            gap = min(96, max(Self.pagerHeight, (spare - Self.activityHeight) / (gaps + 1)))
        } else {
            gap = min(80, max(minimumGap, spare / 2))
        }
    }
}

struct BoardExtras: View {
    let d: Desk
    @Binding var carousel: Carousel

    var body: some View {
        let projects = d.data.recentProjects
        GeometryReader { geo in
            let width = min(320, geo.size.width - 32)
            let layout = BoardExtrasLayout(height: geo.size.height, count: projects.count)
            if geo.size.height >= 60 {
                VStack(spacing: 0) {
                    if layout.showActivity {
                        TimelineView(.everyMinute) { context in
                            ActivityCarousel(d: d, carousel: $carousel, now: context.date)
                        }
                        // The hover controls occupy the first part of the gap below the stats.
                        .frame(width: width - 8, height: BoardExtrasLayout.activityHeight + BoardExtrasLayout.pagerHeight)
                        .padding(.bottom, layout.gap - BoardExtrasLayout.pagerHeight)
                    }
                    GlobalShortcuts(compact: layout.compactLinks)
                    if layout.dock.rows > 0 {
                        ProjectDock(d: d, projects: projects, layout: layout.dock)
                            .padding(.top, layout.gap - layout.dock.topInset)
                    }
                }
                .frame(width: width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

enum Shortcut: CaseIterable, Identifiable {
    case code, chrome, devices, xcode, github, claude
    var id: Self { self }

    var name: String {
        switch self {
        case .code: "VS Code"
        case .chrome: "Chrome"
        case .devices: "Device Hub"
        case .xcode: "Xcode"
        case .github: "GitHub PRs"
        case .claude: "Claude"
        }
    }

    var destination: URL? {
        let workspace = NSWorkspace.shared
        switch self {
        case .code: return workspace.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
        case .chrome: return workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome")
        case .devices:
            if let nested = Self.xcode.destination?.appendingPathComponent("Contents/Applications/DeviceHub.app"),
               FileManager.default.fileExists(atPath: nested.path) { return nested }
            return workspace.urlForApplication(withBundleIdentifier: "com.apple.dt.Devices")
        case .xcode: return workspace.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
        case .github: return URL(string: "https://github.com/pulls/inbox")
        case .claude: return workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
        }
    }

    // Load the installed icons once. VS Code ships the GitHub mark with its UI.
    static let icons: [Shortcut: NSImage] = {
        var icons = [Shortcut: NSImage]()
        for item in allCases where item != .github {
            if let url = item.destination { icons[item] = NSWorkspace.shared.icon(forFile: url.path) }
        }
        if let svg = code.destination?.appendingPathComponent("Contents/Resources/app/out/media/github.svg") {
            icons[.github] = NSImage(contentsOf: svg)
        }
        return icons
    }()
}

private struct ShortcutIcon: View {
    let item: Shortcut
    var body: some View {
        if item == .github {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.linearGradient(colors: [.white, Color(white: 0.8)], startPoint: .top, endPoint: .bottom))
                if let icon = Shortcut.icons[item] {
                    Image(nsImage: icon).resizable().renderingMode(.template).scaledToFit()
                        .foregroundStyle(.black).padding(3)
                } else {
                    Image(systemName: "arrow.triangle.pull").foregroundStyle(.black)
                }
            }.padding(2)
        } else if let icon = Shortcut.icons[item] {
            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
        } else {
            Image(systemName: "app.dashed").foregroundStyle(.secondary)
        }
    }
}

private struct GlobalShortcuts: View {
    let compact: Bool
    @State private var hover: Shortcut?
    @State private var failure: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 9 : 10)
        let columns = Array(repeating: GridItem(.flexible(), spacing: compact ? 2 : 7), count: compact ? 6 : 2)
        LazyVGrid(columns: columns, spacing: 7) {
            ForEach(Shortcut.allCases) { item in
                Button {
                    guard let url = item.destination else { failure = "\(item.name) isn’t installed."; return }
                    if item == .github {
                        if !NSWorkspace.shared.open(url) { failure = "Couldn’t open the GitHub PR inbox." }
                    } else {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                            if let error { DispatchQueue.main.async { failure = error.localizedDescription } }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        ShortcutIcon(item: item).frame(width: compact ? 34 : 27, height: compact ? 34 : 27)
                        if !compact {
                            Text(verbatim: item.name).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.9)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, compact ? 0 : 7)
                    .frame(maxWidth: .infinity, minHeight: compact ? 38 : 44)
                    .background(.primary.opacity(hover == item ? 0.13 : compact ? 0 : 0.055), in: shape)
                    .overlay(shape.strokeBorder(.primary.opacity(compact ? 0 : 0.08), lineWidth: 0.6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(item.name).accessibilityLabel(item.name)
                .onHover { inside in
                    if inside { hover = item } else if hover == item { hover = nil }
                }
            }
        }
        .padding(compact ? 5 : 0)
        .background(.primary.opacity(compact ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 14))
        .alert("Shortcut unavailable", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(verbatim: failure ?? "") }
    }
}

private struct ActivityCarousel: View {
    let d: Desk
    @Binding var carousel: Carousel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let now: Date
    @State private var daily: DailyActivity?
    @State private var loading = false

    // Switching between the first two pages reuses one read. The other
    // sources are consulted only when their card is actually on screen.
    private var week: UsageWindow? {
        guard let window = d.usage, window.minutes == 10080, (window.reset ?? .distantFuture) > now else { return nil }
        return window
    }

    private var request: Carousel.Request {
        guard d.online else { return .offline }
        let interval = Int(now.timeIntervalSince1970 / 900)
        switch carousel.page {
        case .today, .projects: return .daily(Calendar.current.startOfDay(for: now), d.last, d.data.hidden, d.data.projects)
        case .weekly: return .weekly(week?.reset, interval, d.manualRevision)
        case .tokens: return .tokens(interval, d.manualRevision)
        }
    }

    var body: some View {
        let page = carousel.page
        let request = request
        let history = carousel.weekly?.history
        let hovering = carousel.pausedAt != nil
        let deadline = hovering ? nil : carousel.deadline
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                switch page {
                case .today, .projects:
                    if let daily, Calendar.current.isDate(daily.midnight, inSameDayAs: now) {
                        MessageCard(activity: daily, now: now, page: page)
                    } else {
                        CardStatus(page: page, loading: loading)
                    }
                case .weekly:
                    if let week {
                        PlanCard(week: week, now: now, samples: history?.reset == week.reset ? history?.samples ?? [] : [])
                    } else {
                        CardStatus(page: page, loading: d.usageBusy)
                    }
                case .tokens:
                    if let tokens = carousel.tokens?.data, tokens.dailyUsageBuckets != nil {
                        TokenCard(usage: tokens, days: tokens.heatmap(through: now))
                    } else {
                        CardStatus(page: page, loading: loading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .id(page).transition(.opacity)
            PagerControls(carousel: $carousel)
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: page)
        .onHover { carousel.pause($0) }
        .onDisappear { carousel.pause(false) }
        .task(id: deadline) {
            guard let deadline else { return }
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled, carousel.pausedAt == nil, deadline == carousel.deadline else { return }
            carousel.select(page.shifted(1))
        }
        .task(id: request) { await load(request) }
    }

    private func load(_ request: Carousel.Request) async {
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        switch request {
        case .offline:
            daily = nil
            carousel.tokens = nil
            carousel.weekly = nil
        case let .daily(_, _, hidden, aliases):
            let data = await d.withFeed { try $0.readToday(at: .now, hidden: hidden, aliases: aliases) }
            if !Task.isCancelled { daily = data }
        case .tokens:
            guard request != carousel.tokens?.request else { return }
            let data: TokenActivity? = await d.withFeed { try $0.read("account/usage/read", [:]) }
            if !Task.isCancelled { carousel.tokens = (request, data) }
        case let .weekly(reset, _, _):
            guard request != carousel.weekly?.request else { return }
            d.checkUsage()
            guard let reset, let files = await d.withFeed({ $0.weeklyFiles(reset: reset) }) else { return }
            let scan = Task.detached(priority: .utility) { WeeklyHistory.read(files: files, reset: reset, through: .now) }
            let result = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            if !Task.isCancelled { carousel.weekly = (request, result) }
        }
    }
}

private struct PagerControls: View {
    @Binding var carousel: Carousel
    var body: some View {
        HStack(spacing: 0) {
            Button { carousel.select(carousel.page.shifted(-1)) } label: {
                Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle())
            }.accessibilityLabel("Previous activity card")
            ForEach(ActivityPage.allCases) { page in
                let selected = page == carousel.page
                Button { carousel.select(page) } label: {
                    Circle().fill(.primary.opacity(selected ? 0.9 : 0.22)).frame(width: 6, height: 6)
                        .frame(width: 17, height: 26).contentShape(Rectangle())
                }
                .accessibilityLabel(page.title).accessibilityAddTraits(selected ? .isSelected : [])
                .help(page.title)
            }
            Button { carousel.select(carousel.page.shifted(1)) } label: {
                Image(systemName: "chevron.right").frame(width: 26, height: 26).contentShape(Rectangle())
            }.accessibilityLabel("Next activity card")
        }
        .font(.caption.bold()).buttonStyle(.plain)
    }
}

private struct CardStatus: View {
    let page: ActivityPage
    let loading: Bool
    var body: some View {
        Text(verbatim: page.title).font(.headline)
        Text(loading ? "Loading activity…" : "Activity unavailable")
            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum Ink {
    static let mint = Color(red: 0.53, green: 0.87, blue: 0.78)
    static let sky = Color(red: 0.6, green: 0.78, blue: 0.98)
    static let lanes = [mint, Color(red: 0.74, green: 0.67, blue: 1), Color(red: 0.93, green: 0.73, blue: 0.51), sky]
}

private struct CardTitle: View {
    let page: ActivityPage
    let detail: String
    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: page.title).font(.headline)
            Spacer(minLength: 0)
            Text(verbatim: detail).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.85)
    }
}

private struct Metric: View {
    let number: String
    let caption: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: number).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(caption).font(.callout.weight(.medium)).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct MessageCard: View {
    let activity: DailyActivity
    let now: Date
    let page: ActivityPage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let detail = page == .today ? now.formatted(.dateTime.weekday().month().day()) : "Today"
        CardTitle(page: page, detail: activity.partial ? "Partial · " + detail : detail)
        if page == .today {
            let totals = activity.totals(through: now)
            let count = totals.reduce(0, +)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Metric(number: count.formatted(), caption: count == 1 ? "message sent" : "messages sent")
                Spacer(minLength: 0)
                Metric(number: activity.chats.formatted(), caption: activity.chats == 1 ? "chat" : "chats")
            }.padding(.vertical, 14)
            MessageBins(counts: totals, color: scheme == .dark ? Ink.mint : .teal, rows: 5)
                .frame(height: 57)
        } else if activity.chats > 0 {
            ForEach(activity.lanes(through: now)) { lane in
                let color = scheme == .dark ? Ink.lanes[lane.id] : [Color.teal, .purple, .orange, .blue][lane.id]
                VStack(spacing: 4) {
                    HStack {
                        Text(verbatim: lane.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(lane.count, format: .number).foregroundStyle(color).bold()
                    }.font(.callout.weight(.medium))
                    MessageBins(counts: lane.bins, color: color, rows: 1).frame(height: 9)
                }
                .padding(.top, 8).accessibilityElement(children: .combine)
            }
        } else {
            Text("No messages sent today").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        if page == .today || activity.chats > 0 {
            HStack {
                Text(activity.midnight, format: .dateTime.hour())
                Spacer()
                if now.timeIntervalSince(activity.midnight) >= 3600 {
                    Text(activity.midnight.addingTimeInterval(now.timeIntervalSince(activity.midnight) / 2),
                         format: .dateTime.hour().minute())
                    Spacer()
                }
                Text("Now").foregroundStyle(.primary)
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.top, 7)
        }
    }
}

private struct MessageBins: View {
    let counts: [Int]
    let color: Color
    let rows: Int

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(counts.count)
            let height = size.height / CGFloat(rows)
            let scale = Double(rows) / Double(max(rows, counts.max() ?? 0))
            for (i, count) in counts.enumerated() {
                let filled = Int(ceil(scale * Double(count)))
                for j in 0..<rows {
                    let rect = CGRect(x: CGFloat(i) * width, y: CGFloat(rows - j - 1) * height,
                                      width: width - 1.45, height: rows == 1 ? height : height - 2)
                    let ink = j < filled ? color.opacity(rows == 1 ? 1 : 0.6 + Double(j) / 10) : Color.primary.opacity(0.085)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.7), with: .color(ink))
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct PlanCard: View {
    let week: UsageWindow
    let now: Date
    let samples: [WeeklyHistory.Sample]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let used = 100 - week.remaining
        let color = scheme == .dark ? Ink.sky : Color.blue
        let reset = week.reset.map { "Resets " + $0.formatted(.dateTime.weekday().hour().minute()) } ?? ""
        CardTitle(page: .weekly, detail: reset)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Metric(number: "\(used)%", caption: "used")
            Spacer(minLength: 0)
            if let elapsed = week.elapsed(now) {
                Text("\(Int((elapsed * 100).rounded()))% of week elapsed").font(.caption.weight(.medium))
                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
        }.padding(.top, 8)
        if let start = samples.first?.date, now.timeIntervalSince(start) >= 60 {
            PlanGraph(points: samples.filter { $0.date < now } + [.init(date: now, used: Double(used))],
                      start: start, now: now, color: color)
                .frame(height: 102).padding(.top, 11)
        } else {
            ProgressView(value: Double(used), total: 100).tint(color).padding(.top, 24)
            Text("\(week.remaining)% remaining").font(.callout).foregroundStyle(.secondary).padding(.top, 7)
        }
    }
}

private struct PlanGraph: View {
    let points: [WeeklyHistory.Sample]
    let start: Date
    let now: Date
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let width = size.width - 32, top = 7.0, bottom = size.height - 24
            let duration = now.timeIntervalSince(start)
            let peak = points.map(\.used).max() ?? 0
            let step: Double = peak > 60 ? 25 : peak > 30 ? 20 : 10
            let ceiling = min(100, max(3, ceil(peak / step)) * step)
            func y(_ value: Double) -> Double { bottom - (bottom - top) * value / ceiling }
            func label(_ text: String, _ x: Double, _ y: Double, _ anchor: UnitPoint) {
                ctx.draw(Text(verbatim: text).font(.caption.weight(.medium)).foregroundStyle(.secondary),
                         at: .init(x: x, y: y), anchor: anchor)
            }
            for value in stride(from: 0, through: ceiling, by: step) {
                ctx.fill(Path(CGRect(x: 0, y: y(value), width: width, height: 0.6)), with: .color(.primary.opacity(0.14)))
                label("\(Int(value))%", size.width, y(value), .trailing)
            }
            var previous: CGPoint?
            for (i, sample) in points.enumerated() {
                let x = 4 + (width - 8) * sample.date.timeIntervalSince(start) / duration
                let point = CGPoint(x: x, y: y(sample.used))
                // Preserve gaps when Codex hasn't recorded samples for several hours.
                if let previous, sample.date.timeIntervalSince(points[i - 1].date) < 8100 {
                    var path = Path()
                    path.move(to: previous)
                    path.addLine(to: point)
                    ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                    path.addLine(to: CGPoint(x: x, y: bottom))
                    path.addLine(to: CGPoint(x: previous.x, y: bottom))
                    path.closeSubpath()
                    ctx.fill(path, with: .linearGradient(Gradient(colors: [color.opacity(0.26), color.opacity(0.01)]),
                                                         startPoint: .init(x: 0, y: top), endPoint: .init(x: 0, y: bottom)))
                }
                previous = point
                let r = i == points.count - 1 ? 3.6 : 1.8
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: point.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            }
            let middle = start.addingTimeInterval(duration / 2)
            let long = !Calendar.current.isDate(start, inSameDayAs: now)
            label(start.formatted(long ? .dateTime.weekday().hour() : .dateTime.hour().minute()), 0, bottom + 16, .leading)
            label(middle.formatted(long ? .dateTime.weekday().hour() : .dateTime.hour().minute()), width / 2, bottom + 16, .center)
            label("Now", width, bottom + 16, .trailing)
        }
        .accessibilityLabel("Weekly usage from \(start, format: .dateTime.weekday().hour().minute()) to now")
        .help("Weekly usage recorded in recent local Codex sessions. Gaps indicate missing readings.")
    }
}

private struct TokenCard: View {
    let usage: TokenActivity
    let days: [TokenActivity.Day]
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Int?

    var body: some View {
        let tone = scheme == .dark ? Ink.mint : Color.teal
        CardTitle(page: .tokens, detail: "Last 17 weeks")
        HStack(alignment: .firstTextBaseline) {
            if let i = hovered, days.indices.contains(i) {
                Text(days[i].date, format: .dateTime.month().day()).font(.headline)
                Spacer()
                Text("\(days[i].tokens, format: .number.precision(.fractionLength(0))) tokens").font(.callout.monospacedDigit())
            } else {
                if let streak = usage.summary?.currentStreakDays {
                    Metric(number: streak.formatted(), caption: "day streak")
                }
                Spacer(minLength: 3)
                if let best = usage.summary?.longestStreakDays {
                    Text("Best   \(best) days").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 38).lineLimit(1).minimumScaleFactor(0.8).padding(.vertical, 5)
        GeometryReader { geo in
            let width = (geo.size.width - 18) / 17
            let height = (geo.size.height - 16) / 7
            Canvas { ctx, _ in
                func label(_ string: String, _ x: Double, _ y: Double) {
                    ctx.draw(Text(verbatim: string).font(.caption.weight(.medium)).foregroundStyle(.secondary),
                             at: .init(x: x, y: y), anchor: .topLeading)
                }
                for (index, text) in [(0, "M"), (2, "W"), (4, "F"), (6, "S")] {
                    label(text, 0, 15 + CGFloat(index) * height)
                }
                var lastLabel = -100.0
                for (i, day) in days.enumerated() {
                    let x = 18 + CGFloat(i / 7) * width
                    if Calendar.current.component(.day, from: day.date) == 1,
                       x - lastLabel >= 32, x + 24 <= geo.size.width {
                        label(day.date.formatted(.dateTime.month(.abbreviated)), x, 0)
                        lastLabel = x
                    }
                    let rect = CGRect(x: x, y: 16 + CGFloat(i % 7) * height, width: width - 2.4, height: height - 2.4)
                    let path = Path(roundedRect: rect, cornerRadius: 2.3)
                    let color = day.tokens == 0 ? Color.primary.opacity(0.075) : tone.opacity(0.2 + 0.8 * day.intensity)
                    ctx.fill(path, with: .color(color))
                    if i == hovered { ctx.stroke(path, with: .color(.primary), lineWidth: 1) }
                }
            }
            .onContinuousHover { phase in
                if case .active(let p) = phase, p.x >= 18, p.y >= 16, p.x < geo.size.width, p.y < geo.size.height {
                    hovered = Int((p.x - 18) / width) * 7 + Int((p.y - 16) / height)
                } else { hovered = nil }
            }
            .accessibilityLabel("Daily token usage for the past 17 weeks")
        }.frame(height: 107)
    }
}
