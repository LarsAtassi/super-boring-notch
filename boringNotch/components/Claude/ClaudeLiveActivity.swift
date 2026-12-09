//
//  ClaudeLiveActivity.swift
//  boringNotch
//
//  The closed-notch live activity while Claude Code works: a usage ring on
//  the left and, on the right, a dancing pixel crab, a clickable ringing bell
//  while a session waits for you, or a check mark just after a turn finished.
//  The right side sits beside the music bars when music plays.
//

import Defaults
import SwiftUI

/// The closed notch with something on either side of the camera housing and
/// nothing over it. Used when no music activity is showing: Claude's ring and
/// crab, the timer's ring and countdown, or one of each.
///
/// The two sides may differ in width. The caller shifts the whole notch by
/// half the difference so the black middle stays over the real cut-out.
struct ClosedSideActivity<Left: View, Right: View>: View {
    /// The closed notch's height, as the music activity uses it.
    let height: CGFloat
    /// Width of the black middle section, matching the real notch cut-out.
    let middleWidth: CGFloat
    let leftWidth: CGFloat
    let rightWidth: CGFloat
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    private var side: CGFloat { max(0, height - 12) }

    var body: some View {
        HStack {
            left
                .frame(width: leftWidth, height: side)

            Rectangle()
                .fill(.black)
                .frame(width: middleWidth)

            right
                .frame(width: rightWidth, height: side)
        }
        .frame(height: height, alignment: .center)
    }
}

/// What Claude shows on the left of the closed notch, opposite the crab: how
/// much of the 5-hour plan limit is used, as a ring. Under API billing there
/// is no limit to show, so it is the spend instead.
struct ClaudeUsageIndicator: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @ObservedObject private var api = ClaudeAPIMode.shared
    @Default(.claudeAPIMode) private var apiModeOn
    @Default(.claudeUsageRing) private var enabled
    let size: CGFloat

    var body: some View {
        // Re-evaluated every minute so a window whose reset time has passed
        // empties without waiting for the next status line.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Group {
                if !enabled {
                    Color.clear
                } else if apiModeOn && api.isActive {
                    Text(Self.compactCost(claude.totalSessionCost ?? 0))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(ClaudeColors.coral)
                        .help("Spend of the open sessions, estimated at API list prices")
                } else if let usage = claude.usage, let shown = usage.compactWindow(at: context.date) {
                    let percentage = shown.window.percentage(at: context.date)
                    let hasFiveHour = usage.shownFiveHour(at: context.date) != nil
                    // The dot tells the weekly ring apart from the 5-hour one
                    // it stands in for. An account that has no 5-hour limit
                    // only ever shows the weekly ring, so there is nothing to
                    // tell apart and the dot would be there for good.
                    ClaudeUsageRing(fraction: percentage / 100, marksWeekly: shown.isWeekly && hasFiveHour)
                        .padding(3)
                        .help(shown.isWeekly
                            ? "Weekly limit: \(Int(percentage.rounded()))% used."
                                + (hasFiveHour ? " No 5-hour window is running." : "")
                            : "Current session: \(Int(percentage.rounded()))% of your 5-hour limit used")
                } else {
                    // No limits reported yet (they arrive with a terminal
                    // session's status line). An empty ring would read as 0%.
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ClaudeColors.coral.opacity(0.75))
                }
            }
            .frame(width: size, height: size)
        }
    }

    /// As short as a price gets while still saying something: "42¢", "$4.20"
    /// would not fit beside the notch, so "$4.2", then "$12".
    static func compactCost(_ cost: Double) -> String {
        if cost < 0.995 { return "\(Int((cost * 100).rounded()))¢" }
        if cost < 9.95 { return String(format: "$%.1f", cost) }
        return "$\(Int(cost.rounded()))"
    }
}

/// A thin progress ring in Claude's coral. Turns red for the last tenth, when
/// the limit is close enough to change what you do next.
struct ClaudeUsageRing: View {
    /// 0...1
    let fraction: Double
    /// A dot in the middle says this is the weekly limit, shown while no
    /// 5-hour window is running, not the 5-hour one the ring normally shows.
    var marksWeekly = false
    var lineWidth: CGFloat = 2.4

    private var clamped: Double { min(max(fraction, 0), 1) }
    private var tint: Color {
        clamped >= 0.9 ? Color(red: 0.94, green: 0.33, blue: 0.31) : ClaudeColors.coral
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(ClaudeColors.cream.opacity(0.18), lineWidth: lineWidth)
            Circle()
                // A sliver even at 1%: an empty ring looks like a broken one.
                .trim(from: 0, to: clamped > 0 ? max(clamped, 0.03) : 0)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if marksWeekly {
                Circle()
                    .fill(tint)
                    .frame(width: lineWidth * 1.3, height: lineWidth * 1.3)
            }
        }
        .padding(lineWidth / 2)
        .animation(NotchMetrics.layoutAnimation, value: clamped)
    }
}

/// What Claude shows on the right of the closed notch, on its own or beside
/// the music bars: the dancing crab while agents work, a bell you can click
/// while a session waits for you, or a check mark just after a turn finished.
struct ClaudeSideIndicator: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared
    let size: CGFloat

    var body: some View {
        Group {
            if claude.sessionsNeedingInput > 0 {
                Button {
                    claude.focusSessionNeedingInput()
                } label: {
                    ClaudeRingingBell()
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Go to the Claude Code session that needs input")
            } else if claude.showsDoneCue && claude.activeAgentCount == 0 {
                // Only while nothing is running: another session, or a
                // background subagent of the same one, keeps the crab.
                Button {
                    claude.focusFinishedSession()
                } label: {
                    ClaudeDoneCheck()
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .help("Claude finished: go to the session")
            } else {
                ClaudeCrab(dancing: claude.activeAgentCount > 0)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.2), value: claude.showsDoneCue)
    }
}

/// A check mark that draws itself in one stroke: the turn is done.
struct ClaudeDoneCheck: View {
    @State private var drawn = false

    var body: some View {
        ClaudeCheckShape()
            .trim(from: 0, to: drawn ? 1 : 0)
            .stroke(
                ClaudeColors.coral,
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            )
            .padding(4.5)
            .onAppear {
                withAnimation(.easeOut(duration: 0.4).delay(0.05)) { drawn = true }
            }
    }
}

private struct ClaudeCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.minY + rect.height * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.92, y: rect.minY + rect.height * 0.18))
        return path
    }
}

/// A small original pixel crab in Claude's coral. Two frames, swapped a few
/// times a second, with a one-pixel hop, read as a dance at notch size.
struct ClaudeCrab: View {
    var dancing: Bool
    /// Nil follows the surrounding foregroundStyle, like an SF Symbol does.
    var color: Color? = ClaudeColors.coral
    /// Fixed pixel size in points; nil fits whole points into the frame.
    var pixelSize: CGFloat? = nil

    // "X" is a filled pixel. Eyes are gaps, so the black notch shows through.
    private static let frames: [[String]] = [
        [
            "X.........X",
            "XX.......XX",
            ".XX.....XX.",
            "..XXXXXXX..",
            "..X.XXX.X..",
            "..XXXXXXX..",
            "...XXXXX...",
            "..X.X.X.X..",
            ".X.......X.",
        ],
        [
            "...........",
            "XX.......XX",
            "X.X.....X.X",
            ".XXXXXXXXX.",
            "..X.XXX.X..",
            "..XXXXXXX..",
            "...XXXXX...",
            "...X.X.X...",
            "..X.....X..",
        ],
    ]

    var body: some View {
        if dancing {
            TimelineView(.periodic(from: .now, by: 0.22)) { context in
                let frame = Int(context.date.timeIntervalSinceReferenceDate / 0.22) % 2
                crab(frame: frame)
            }
        } else {
            crab(frame: 0)
        }
    }

    private func crab(frame: Int) -> some View {
        Canvas { context, size in
            let rows = Self.frames[frame]
            let columns = rows[0].count
            let cell = pixelSize
                ?? floor(min(size.width / CGFloat(columns), size.height / CGFloat(rows.count + 1)))
            guard cell > 0 else { return }

            let width = cell * CGFloat(columns)
            let height = cell * CGFloat(rows.count)
            // Frame 1 sits a pixel higher: the hop.
            let hop: CGFloat = frame == 1 ? -cell : 0
            let origin = CGPoint(x: (size.width - width) / 2, y: (size.height - height) / 2 + hop)

            for (y, row) in rows.enumerated() {
                for (x, pixel) in row.enumerated() where pixel == "X" {
                    let rect = CGRect(
                        x: origin.x + CGFloat(x) * cell,
                        y: origin.y + CGFloat(y) * cell,
                        width: cell,
                        height: cell
                    )
                    context.fill(Path(rect), with: color.map { .color($0) } ?? .foreground)
                }
            }
        }
    }
}

/// A bell that rocks back and forth: a session is waiting for you.
struct ClaudeRingingBell: View {
    @State private var ringing = false

    var body: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ClaudeColors.coral)
            .rotationEffect(.degrees(ringing ? 14 : -14), anchor: .top)
            .animation(.easeInOut(duration: 0.18).repeatForever(autoreverses: true), value: ringing)
            .onAppear { ringing = true }
    }
}
