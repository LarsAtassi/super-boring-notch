//
//  ClaudePanelView.swift
//  superBoringNotch
//
//

import Defaults
import SwiftUI

/// Claude's palette: the coral accent on warm cream text.
enum ClaudeColors {
    static let coral = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255) // #D97757
    static let cream = Color(red: 0xF0 / 255, green: 0xEE / 255, blue: 0xE6 / 255) // #F0EEE6
    static let track = cream.opacity(0.12)
}

/// What the panel body shows under the header.
private enum ClaudePanelPage: Equatable {
    case usage
    case agents
    case sessions
    case history(sessionID: String)
}

struct ClaudePanelView: View {
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @ObservedObject private var api = ClaudeAPIMode.shared
    @Default(.claudeAPIMode) private var apiModeOn
    @Default(.claudeSessionHistory) private var historyEnabled
    @State private var page: ClaudePanelPage = .usage

    var body: some View {
        // Redraws every 30s so the countdowns tick and a window whose reset
        // time has passed drops to 0% without waiting for new data.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 8) {
                header
                if page == .agents {
                    ClaudeAgentList(
                        agents: claude.activeAgents,
                        showsProject: claude.sessions.count > 1,
                        now: context.date
                    ) {
                        go(to: .usage)
                    }
                } else if page == .sessions {
                    ClaudeSessionList(sessions: claude.activeSessions, now: context.date) { id in
                        go(to: .history(sessionID: id))
                    } onBack: {
                        go(to: .usage)
                    }
                } else if case .history(let id) = page, let session = claude.sessions[id] {
                    ClaudeSessionHistory(session: session, now: context.date) {
                        go(to: .sessions)
                    }
                } else if apiModeOn && api.isActive {
                    // Billed to the API key: spend is what counts, from $0.00.
                    costView(claude.totalSessionCost ?? 0)
                } else if let usage = claude.usage {
                    // Only for accounts that have a 5-hour limit. A plan
                    // without one never reports it, and an empty bar for a
                    // limit that does not exist would only raise questions.
                    if let fiveHour = usage.shownFiveHour(at: context.date) {
                        ClaudeLimitRow(title: "Current session", window: fiveHour, now: context.date)
                    }
                    ClaudeLimitRow(title: "Weekly", window: usage.sevenDay, now: context.date)
                    if let caption = staleCaption(now: context.date) {
                        Text(caption)
                            .font(.system(size: 9.5))
                            .foregroundStyle(ClaudeColors.cream.opacity(0.4))
                            .lineLimit(1)
                            .help("Plan limits come from a Claude Code session in a terminal. Open one to refresh them.")
                    }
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
        // Nothing left to list: go back on its own.
        .onChange(of: claude.activeAgentCount) { _, count in
            if count == 0 && page == .agents { page = .usage }
        }
        .onChange(of: claude.sessions.count) { _, _ in
            if case .history(let id) = page, claude.sessions[id] == nil { page = .sessions }
            if claude.sessions.isEmpty && page != .agents { page = .usage }
        }
        .onChange(of: historyEnabled) { _, enabled in
            if !enabled && page != .agents { page = .usage }
        }
    }

    /// "As of 2h ago", once the limits are old enough that they may no longer
    /// be right. They only move while a terminal session is reporting.
    private func staleCaption(now: Date) -> String? {
        guard let updatedAt = claude.usageUpdatedAt else { return nil }
        let age = now.timeIntervalSince(updatedAt)
        guard age >= 10 * 60 else { return nil }
        if age < 24 * 3600 { return "As of \(ClaudeDuration.text(age)) ago" }
        return "As of " + updatedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func go(to newPage: ClaudePanelPage) {
        withAnimation(.smooth(duration: 0.25)) { page = newPage }
    }

    private var showsSessionPages: Bool {
        if case .history = page { return true }
        return page == .sessions
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ClaudeColors.coral)
            Text("Claude")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ClaudeColors.cream)
            // Only once a key is saved: without one it can't switch on.
            if api.hasKey || apiModeOn {
                apiToggle
            }
            Spacer(minLength: 4)
            // Two separate pills, each its own button. ViewThatFits drops the
            // labels only when the panel is too narrow for both in full.
            ViewThatFits(in: .horizontal) {
                statusPills(compact: false)
                statusPills(compact: true)
            }
        }
    }

    /// "Use API key" switch: coral while Claude Code bills the key.
    private var apiToggle: some View {
        let on = apiModeOn && api.isActive
        let failed = !on && api.lastError != nil
        return Button {
            withAnimation(.smooth(duration: 0.2)) { api.setEnabled(!on) }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: failed ? "exclamationmark.triangle.fill" : "key.fill")
                    .font(.system(size: 8, weight: .semibold))
                Text("API")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(on ? ClaudeColors.coral : (failed ? .orange : ClaudeColors.cream.opacity(0.55)))
            .modifier(ClaudePill(tint: on ? ClaudeColors.coral : ClaudeColors.cream))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(on
            ? "Claude Code bills your API key. Click to go back to your Claude plan."
            : (api.lastError ?? "Use your API key instead of your Claude plan"))
    }

    private func statusPills(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if claude.sessionsNeedingInput > 0 {
                Button {
                    claude.focusSessionNeedingInput()
                } label: {
                    HStack(spacing: 4) {
                        ClaudeRingingBell()
                        if !compact {
                            Text("Needs input")
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .foregroundStyle(ClaudeColors.coral)
                    .modifier(ClaudePill(tint: ClaudeColors.coral))
                }
                .buttonStyle(.plain)
                .help("Go to the Claude Code session that needs input")
            }
            if claude.sessionsJustFinished > 0 {
                Button {
                    claude.focusFinishedSession()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                        if !compact {
                            Text("Done")
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .foregroundStyle(ClaudeColors.coral)
                    .modifier(ClaudePill(tint: ClaudeColors.coral))
                }
                .buttonStyle(.plain)
                .help("Claude finished: go to the session")
            }
            if claude.activeAgentCount > 0 {
                Button {
                    go(to: page == .agents ? .usage : .agents)
                } label: {
                    ClaudeAgentIndicator(count: claude.activeAgentCount, expanded: page == .agents, compact: compact)
                        .modifier(ClaudePill(tint: ClaudeColors.cream))
                }
                .buttonStyle(.plain)
                .help(page == .agents ? "Back to usage" : "Show what each agent is doing")
            }
            if !claude.sessions.isEmpty {
                let count = claude.sessions.count
                let label = compact ? "\(count)" : (count == 1 ? "1 session" : "\(count) sessions")
                if historyEnabled {
                    Button {
                        go(to: showsSessionPages ? .usage : .sessions)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "terminal")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(label)
                                .font(.system(size: 10, weight: .medium))
                                .monospacedDigit()
                            Image(systemName: showsSessionPages ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .opacity(0.6)
                        }
                        .foregroundStyle(ClaudeColors.cream.opacity(0.8))
                        .modifier(ClaudePill(tint: ClaudeColors.cream))
                    }
                    .buttonStyle(.plain)
                    .help(showsSessionPages ? "Back to usage" : "Show sessions and what ran since each last prompt")
                } else if claude.activeAgentCount == 0 && claude.sessionsNeedingInput == 0 {
                    // History off: just the count, as before.
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(ClaudeColors.cream.opacity(0.55))
                }
            }
        }
        .fixedSize()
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

    /// Nothing to chart yet. Says which of the two reasons applies: no
    /// session at all, or sessions that have not reported plan limits.
    ///
    /// The limits come from Claude Code's status line, which only a terminal
    /// session has and which carries them only after the first reply. A
    /// session elsewhere (the desktop app, an IDE) shows up here through its
    /// hooks but never reports limits, so "send a prompt" would be wrong.
    private var waiting: some View {
        let hasSessions = !claude.sessions.isEmpty
        return VStack(spacing: 5) {
            Image(systemName: hasSessions ? "gauge.with.dots.needle.33percent" : "terminal")
                .font(.system(size: 20))
                .foregroundStyle(ClaudeColors.coral.opacity(0.7))
            Text(hasSessions ? "Plan limits not reported yet" : "No Claude Code session")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(hasSessions
                 ? "They arrive after the first reply of a session running in a terminal"
                 : "Start Claude Code and its activity shows up here")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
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
    var expanded = false
    var compact = false
    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ClaudeColors.coral)
                .frame(width: 6, height: 6)
                .opacity(pulsing ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulsing)
                .onAppear { pulsing = true }
            Text(compact ? "\(count)" : count == 1 ? "1 agent active" : "\(count) agents active")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ClaudeColors.cream.opacity(0.8))
            // Says it can be clicked, and which way it goes.
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(ClaudeColors.cream.opacity(0.5))
        }
    }
}

/// What each active agent is doing: its model, its current task, and who
/// gave it that task.
private struct ClaudeAgentList: View {
    @EnvironmentObject var vm: BoringViewModel
    let agents: [ClaudeAgentInfo]
    let showsProject: Bool
    let now: Date
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeBackButton(title: "Usage", action: onBack)

            if agents.isEmpty {
                Text("No agents running")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(agents) { agent in
                            ClaudeAgentRow(agent: agent, showsProject: showsProject, now: now)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onHover { vm.isHoveringClaudeAgents = $0 }
            }
        }
        // Vanishing while hovered would leave the close gesture switched off.
        .onDisappear { vm.isHoveringClaudeAgents = false }
    }
}

private struct ClaudeAgentRow: View {
    let agent: ClaudeAgentInfo
    let showsProject: Bool
    let now: Date
    /// Set once the agent finished (history only); nil while it runs.
    var endedAt: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if endedAt == nil {
                    Circle()
                        .fill(ClaudeColors.coral)
                        .frame(width: 5, height: 5)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .heavy))
                        .foregroundStyle(ClaudeColors.cream.opacity(0.45))
                        .frame(width: 5)
                }
                Text(agent.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ClaudeColors.cream)
                    .lineLimit(1)
                // A subagent with no model in its call runs on its definition's
                // default, which the hooks don't report.
                Text(agent.model ?? "agent default")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(ClaudeColors.coral)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(ClaudeColors.coral.opacity(0.15)))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if showsProject {
                    Text(agent.projectName)
                        .font(.system(size: 9.5))
                        .foregroundStyle(ClaudeColors.cream.opacity(0.45))
                        .lineLimit(1)
                }
            }

            if let summary = agent.summary {
                Text(summary)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ClaudeColors.cream.opacity(0.9))
                    .lineLimit(1)
            }
            Text(agent.task ?? "Task not reported")
                .font(.system(size: 10))
                .foregroundStyle(ClaudeColors.cream.opacity(agent.task == nil ? 0.35 : 0.65))
                .lineLimit(2)
                .help(agent.task ?? "")

            Text("\(askedByText) · \(elapsedText)")
                .font(.system(size: 9.5))
                .foregroundStyle(ClaudeColors.cream.opacity(0.45))
        }
    }

    private var askedByText: String {
        switch agent.askedBy {
        case .user: return "Asked by you"
        case .mainAgent: return "Asked by the main agent"
        case .subagent(let type): return "Asked by the \(type) agent"
        }
    }

    private var elapsedText: String {
        if let endedAt {
            return "took " + ClaudeDuration.text(endedAt.timeIntervalSince(agent.startedAt), short: true)
        }
        let seconds = now.timeIntervalSince(agent.startedAt)
        return seconds < 60 ? "just now" : ClaudeDuration.text(seconds)
    }
}

/// A tinted capsule behind each header status, so the bell and the agent
/// count read as two separate things you can click.
private struct ClaudePill: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
            .contentShape(Capsule())
    }
}

/// "‹ Usage"-style link back to the previous page.
private struct ClaudeBackButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(ClaudeColors.cream.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

enum ClaudeDuration {
    /// "45s" (short only), "3m", "1h 20m".
    static func text(_ interval: TimeInterval, short: Bool = false) -> String {
        let seconds = max(0, Int(interval))
        if seconds < 60 { return short ? "\(seconds)s" : "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }
}

/// Every open session; click one to see what ran since its last prompt.
private struct ClaudeSessionList: View {
    @EnvironmentObject var vm: BoringViewModel
    let sessions: [ClaudeSession]
    let now: Date
    let onSelect: (String) -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeBackButton(title: "Usage", action: onBack)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sessions) { session in
                        Button {
                            onSelect(session.id)
                        } label: {
                            ClaudeSessionRow(session: session, now: now)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onHover { vm.isHoveringClaudeAgents = $0 }
        }
        .onDisappear { vm.isHoveringClaudeAgents = false }
    }
}

private struct ClaudeSessionRow: View {
    let session: ClaudeSession
    let now: Date
    @State private var hovering = false

    private var statusColor: Color {
        switch session.status {
        case .working, .waitingForInput: return ClaudeColors.coral
        case .idle, .error: return ClaudeColors.cream.opacity(0.45)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(session.projectName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ClaudeColors.cream)
                    .lineLimit(1)
                if let model = session.model {
                    Text(model)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(ClaudeColors.coral)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(ClaudeColors.coral.opacity(0.15)))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(session.statusText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(statusColor)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ClaudeColors.cream.opacity(0.4))
            }
            if let prompt = session.currentPrompt {
                Text("You asked: \(prompt)")
                    .font(.system(size: 10))
                    .foregroundStyle(ClaudeColors.cream.opacity(0.65))
                    .lineLimit(1)
            }
            Text(agentsText)
                .font(.system(size: 9.5))
                .foregroundStyle(ClaudeColors.cream.opacity(0.45))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ClaudeColors.cream.opacity(hovering ? 0.08 : 0.04))
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
    }

    private var agentsText: String {
        let subagents = session.turnHistory.filter { $0.id != "main" }.count
        let since = session.currentPromptAt.map { " · prompt \(ClaudeDuration.text(now.timeIntervalSince($0))) ago" } ?? ""
        switch subagents {
        case 0: return "No subagents this turn" + since
        case 1: return "1 subagent this turn" + since
        default: return "\(subagents) subagents this turn" + since
        }
    }
}

/// One session's agents since its last prompt, running and finished.
private struct ClaudeSessionHistory: View {
    @EnvironmentObject var vm: BoringViewModel
    let session: ClaudeSession
    let now: Date
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ClaudeBackButton(title: "Sessions", action: onBack)
                Spacer(minLength: 4)
                Text("\(session.projectName) · \(session.statusText)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ClaudeColors.cream.opacity(0.6))
                    .lineLimit(1)
            }

            if session.turnHistory.isEmpty {
                Text("Nothing yet: history starts with the next prompt")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(session.turnHistory) { record in
                            ClaudeAgentRow(
                                agent: ClaudeAgentInfo(
                                    id: record.id,
                                    sessionID: session.id,
                                    projectName: session.projectName,
                                    name: record.name,
                                    model: record.model,
                                    summary: record.summary,
                                    task: record.task,
                                    askedBy: record.askedBy,
                                    startedAt: record.startedAt
                                ),
                                showsProject: false,
                                now: now,
                                endedAt: record.endedAt
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onHover { vm.isHoveringClaudeAgents = $0 }
            }
        }
        .onDisappear { vm.isHoveringClaudeAgents = false }
    }
}
