//
//  ClaudeLiveActivity.swift
//  boringNotch
//
//  The closed-notch live activity while Claude Code works: a dancing pixel
//  crab on the right, a clickable ringing bell while a session waits for
//  you, or a checkmark when one has just finished. Beside the music bars when music plays, on its own otherwise.
//

import Defaults
import SwiftUI

struct ClaudeLiveActivity: View {
    /// The closed notch's height, as the music activity uses it.
    let height: CGFloat
    /// Width of the black middle section, matching the real notch cut-out.
    let middleWidth: CGFloat

    private var side: CGFloat { max(0, height - 12) }

    var body: some View {
        HStack {
            // Left stays empty: the notch grows evenly on both sides, so the
            // black middle keeps lining up with the real cut-out.
            Color.clear
                .frame(width: side, height: side)

            Rectangle()
                .fill(.black)
                .frame(width: middleWidth)

            ClaudeSideIndicator(size: side)
        }
        .frame(height: height, alignment: .center)
    }
}

/// What Claude shows on the right of the closed notch, on its own or beside
/// the music bars: the dancing crab while agents work, a bell you can click
/// while a session waits for you, or a checkmark when one has just finished.
struct ClaudeSideIndicator: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @Default(.claudeFinishedCue) private var finishedCue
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
            } else if finishedCue && claude.sessionsJustFinished > 0 {
                Button {
                    claude.focusFinishedSession()
                } label: {
                    ClaudeFinishedCheck()
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Claude finished: go to the session")
            } else {
                ClaudeCrab(dancing: claude.activeAgentCount > 0)
            }
        }
        .frame(width: size, height: size)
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

/// A checkmark that pops in, then breathes softly: Claude finished a turn.
struct ClaudeFinishedCheck: View {
    @State private var shown = false
    @State private var breathing = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ClaudeColors.coral)
            .scaleEffect(shown ? 1 : 0.3)
            .opacity(breathing ? 0.65 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.5), value: shown)
            .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: breathing)
            .onAppear {
                shown = true
                // Start breathing once the pop has settled.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { breathing = true }
            }
    }
}
