import SwiftUI

extension UsageSource {
    static let orange = Color(red: 0.94, green: 0.47, blue: 0.29)

    static func orangeText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? orange : Color(red: 0.62, green: 0.22, blue: 0.09)
    }
}

// Both lengths are fractions of the full weekly allowance.
struct UsageProgress {
    let remaining: CGFloat
    let tip: CGFloat
    let pace: Double?

    init(window: UsageWindow?, fiveHour: UsageWindow?, weeklyShare: Double? = nil, date: Date) {
        let valid = window?.reset.map { $0 > date } ?? true
        remaining = valid ? CGFloat(window?.remaining ?? 0) / 100 : 0
        if let fiveHour, fiveHour.reset.map({ $0 > date }) ?? true {
            tip = min(remaining, CGFloat(weeklyShare ?? 0.10) * CGFloat(fiveHour.remaining) / 100)
        } else {
            tip = 0
        }
        pace = valid ? window?.elapsed(date).map { 1 - $0 } : nil
    }

    var tipStart: CGFloat { remaining - tip }
}

struct UsageRing: View {
    let source: UsageSource
    let progress: UsageProgress

    private static let claudeMark = Shortcut.claude.destination.flatMap {
        NSImage(contentsOf: $0.appending(path: "Contents/Resources/TrayIconTemplate@3x.png"))
    }

    private var ink: AnyShapeStyle {
        let base = Color.primary.opacity(0.84)
        guard progress.tip > 0 else { return AnyShapeStyle(base) }
        if progress.tip == progress.remaining { return AnyShapeStyle(UsageSource.orange) }
        // Put the gradient seam in the unfilled track, away from both rounded caps.
        let gap = (1 - progress.remaining) / 2
        let join = gap + progress.tipStart
        return AnyShapeStyle(AngularGradient(
            stops: [.init(color: base, location: join), .init(color: UsageSource.orange, location: join)],
            center: .center, startAngle: .degrees(-360 * gap), endAngle: .degrees(360 * (1 - gap))))
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.32), lineWidth: 2.2)
            if progress.remaining > 0 {
                Circle().trim(from: 0, to: progress.remaining)
                    .stroke(ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if source == .claude, let mark = Self.claudeMark {
                // The menu bar template includes padding around the starburst.
                Image(nsImage: mark).renderingMode(.template).resizable().interpolation(.high)
                    .frame(width: 23, height: 23).foregroundStyle(.primary)
            } else {
                UsageLogo(source: source).frame(width: 16, height: 16)
            }
            if let pace = progress.pace {
                Capsule().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 3.5, height: 7)
                    .overlay(Capsule().fill(Color.primary.opacity(0.72)).frame(width: 1.5, height: 6))
                    .offset(y: -13).rotationEffect(.degrees(360 * pace))
            }
        }
        .frame(width: 26, height: 26)
        .padding(3)
    }
}

private struct UsageLogo: View {
    let source: UsageSource

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            switch source {
            case .codex:
                var loop = Path()
                loop.move(to: CGPoint(x: 0, y: 3.868))
                loop.addLine(to: CGPoint(x: -6.7, y: 0))
                loop.addArc(center: CGPoint(x: -1.5, y: -5.9), radius: 5.2,
                            startAngle: .degrees(-180), endAngle: .degrees(-38.4), clockwise: false)
                for _ in 0..<6 {
                    context.stroke(loop, with: .color(.primary),
                                   style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                    context.rotate(by: .degrees(60))
                }
            case .claude:
                var rays = Path()
                let ends: [(CGFloat, CGFloat)] = [
                    (-10.9, -4.2), (-7.3, -9.1), (-2.3, -10.4), (3.6, -10.9), (8.5, -7.3),
                    (10.9, -2), (10.7, 2.3), (8.4, 7.4), (3.5, 10.7), (-2, 11),
                    (-6.8, 9), (-10.3, 5.9), (-10.8, 0)
                ]
                for (x, y) in ends {
                    rays.move(to: .zero)
                    rays.addLine(to: CGPoint(x: x, y: y))
                }
                context.stroke(rays, with: .color(.primary),
                               style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
            }
        }
    }
}
