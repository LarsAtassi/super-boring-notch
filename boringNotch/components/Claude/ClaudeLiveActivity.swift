//
//  ClaudeLiveActivity.swift
//  boringNotch
//
//  The closed-notch live activity while Claude Code works: a dancing pixel
//  crab on the left, and a ringing bell (or the agent count) on the right.
//  Laid out like the music live activity so the notch grows the same way.
//

import SwiftUI

struct ClaudeLiveActivity: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared

    /// The closed notch's height, as the music activity uses it.
    let height: CGFloat
    /// Width of the black middle section, matching the real notch cut-out.
    let middleWidth: CGFloat

    private var side: CGFloat { max(0, height - 12) }
    private var needsInput: Bool { claude.sessionsNeedingInput > 0 }

    var body: some View {
        HStack {
            // Dances while agents work; stands still while it waits on you.
            ClaudeCrab(dancing: claude.activeAgentCount > 0 && !needsInput)
                .frame(width: side, height: side)

            Rectangle()
                .fill(.black)
                .frame(width: middleWidth)

            Group {
                if needsInput {
                    ClaudeRingingBell()
                } else if claude.activeAgentCount > 1 {
                    Text("\(claude.activeAgentCount)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ClaudeColors.cream)
                } else {
                    Image(systemName: "sparkle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ClaudeColors.coral)
                }
            }
            .frame(width: side, height: side)
        }
        .frame(height: height, alignment: .center)
    }
}

/// A small original pixel crab in Claude's coral. Two frames, swapped a few
/// times a second, with a one-pixel hop, read as a dance at notch size.
struct ClaudeCrab: View {
    var dancing: Bool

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
            let cell = floor(min(size.width / CGFloat(columns), size.height / CGFloat(rows.count + 1)))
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
                    context.fill(Path(rect), with: .color(ClaudeColors.coral))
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
