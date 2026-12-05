//
//  ClaudePanelView.swift
//  superBoringNotch
//
//

import SwiftUI

/// Claude's palette: the coral accent on warm cream text.
enum ClaudeColors {
    static let coral = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255) // #D97757
    static let cream = Color(red: 0xF0 / 255, green: 0xEE / 255, blue: 0xE6 / 255) // #F0EEE6
    static let track = cream.opacity(0.12)
}

struct ClaudePanelView: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared

    var body: some View {
        // Redraws every 30s so the countdowns tick and a window whose reset
        // time has passed drops to 0% without waiting for new data.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 8) {
                header
                if let usage = claude.usage {
                    ClaudeLimitRow(title: "Current session", window: usage.fiveHour, now: context.date)
                    ClaudeLimitRow(title: "Weekly", window: usage.sevenDay, now: context.date)
                } else if let cost = claude.totalSessionCost, cost > 0 {
                    // No plan limits arrive with API billing; show the spend instead.
                    // `> 0` keeps plan users on "waiting" before their first
                    // response, when the cost is 0 and the limits aren't in yet.
                    costView(cost)
                } else {
                    waiting
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ClaudeColors.coral)
            Text("Claude")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ClaudeColors.cream)
            Spacer(minLength: 4)
            if claude.sessionsNeedingInput > 0 {
                // Waiting on the user beats "busy": it's the one you can act on.
                Button {
                    claude.focusSessionNeedingInput()
                } label: {
                    HStack(spacing: 4) {
                        ClaudeRingingBell()
                        Text("Needs input")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(ClaudeColors.coral)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Go to the Claude Code session that needs input")
            } else if claude.activeAgentCount > 0 {
                ClaudeAgentIndicator(count: claude.activeAgentCount)
            } else if !claude.sessions.isEmpty {
                Text(claude.sessions.count == 1 ? "1 session" : "\(claude.sessions.count) sessions")
                    .font(.system(size: 10))
                    .foregroundStyle(ClaudeColors.cream.opacity(0.55))
            }
        }
    }

    private func costView(_ cost: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(claude.sessions.count == 1 ? "Session cost" : "Cost of open sessions")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ClaudeColors.cream)
            Text(ClaudeCodeManager.formatCost(cost))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ClaudeColors.coral)
            Text("Estimate at API list prices")
                .font(.system(size: 9.5))
                .foregroundStyle(ClaudeColors.cream.opacity(0.5))
        }
    }

    private var waiting: some View {
        VStack(spacing: 5) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 20))
                .foregroundStyle(ClaudeColors.coral.opacity(0.7))
            Text("No usage yet")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Send a prompt in Claude Code")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .multilineTextAlignment(.center)
    }
}

private struct ClaudeLimitRow: View {
    let title: String
    let window: ClaudeLimitWindow?
    let now: Date

    var body: some View {
        let percentage = window?.percentage(at: now)

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ClaudeColors.cream)
                Spacer(minLength: 4)
                Text(percentage.map { "\(Int($0.rounded()))%" } ?? "–")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ClaudeColors.cream)
            }
            ClaudeUsageBar(fraction: (percentage ?? 0) / 100)
            Text(resetText)
                .font(.system(size: 9.5))
                .foregroundStyle(ClaudeColors.cream.opacity(0.5))
                .lineLimit(1)
        }
    }

    private var resetText: String {
        guard let window else { return "Not reported" }
        guard let resetsAt = window.resetsAt else { return "" }
        let remaining = resetsAt.timeIntervalSince(now)
        if remaining <= 0 { return "Reset" }
        if remaining < 60 { return "Resets in <1m" }
        if remaining < 24 * 3600 {
            let hours = Int(remaining) / 3600
            let minutes = (Int(remaining) % 3600) / 60
            return hours > 0 ? "Resets in \(hours)h \(minutes)m" : "Resets in \(minutes)m"
        }
        return "Resets " + resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

private struct ClaudeUsageBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ClaudeColors.track)
                Capsule()
                    .fill(ClaudeColors.coral)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 5)
        .animation(NotchMetrics.layoutAnimation, value: fraction)
    }
}

/// A pulsing coral dot and how many agents are working: the main agent while
/// it answers a prompt, plus every subagent it has running.
private struct ClaudeAgentIndicator: View {
    let count: Int
    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ClaudeColors.coral)
                .frame(width: 6, height: 6)
                .opacity(pulsing ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulsing)
                .onAppear { pulsing = true }
            Text(count == 1 ? "1 agent active" : "\(count) agents active")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ClaudeColors.cream.opacity(0.8))
        }
    }
}
