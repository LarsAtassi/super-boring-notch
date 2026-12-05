// 
// ClaudeCodeModel.swift
//
// Created by L-R-A

import Foundation

/// One hook event as Claude Code sends it. (decoded using .convertFromSnakeCase)
struct ClaudeHookEvent: Decodable {
    // sent by events
    let hookEventName: String
    let sessionId: String
    let cwd: String?

    // SessionStart
    let source: String? // startup | resume | clear | compact | fork

    // SessionEnd
    let reason: String? // clear | resume | logout | prompt_input_exit | other

    // SubagentStart / SubagentStop (also set on any event fired inside a subagent)
    let agentId: String?
    let agentType: String? // e.g. "Explore", "general-purpose", "my-plugin:reviewer"

    // Notification
    let notificationType: String? // permission_prompt | idle_prompt | elicitation_dialog | ...

    // PreToolUse / PostToolUse / PermissionRequest
    let toolName: String?
}

enum ClaudeSessionStatus: Equatable {
    case idle, working, waitingForInput, error
}

/// The JSON Claude Code pipes to the status line command. 
/// Decoded:
/// Model name
/// Plan limits
struct ClaudeStatusLinePayload: Decodable {
    let sessionId: String?
    let model: Model?
    let rateLimits: RateLimits?
    let cost: Cost?

    /// Claude Code's own estimate at list price; resets on /clear.
    struct Cost: Decodable {
        let totalCostUsd: Double?
    }

    struct Model: Decodable {
        let displayName: String?
    }

    struct RateLimits: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?
    }

    /// Both fields optional so one odd window can't fail the whole payload.
    struct Window: Decodable {
        let usedPercentage: Double?
        let resetsAt: Double? // Unix epoch seconds
    }
}

/// One plan limit window (the 5-hour "current session" or the weekly one).
struct ClaudeLimitWindow: Equatable {
    var usedPercentage: Double // 0–100
    var resetsAt: Date?

    init?(_ window: ClaudeStatusLinePayload.Window?) {
        guard let used = window?.usedPercentage else { return nil }
        usedPercentage = used
        resetsAt = window?.resetsAt.map { Date(timeIntervalSince1970: $0) }
    }

    /// Once the reset time has passed the window is empty again, even if no
    /// new status line has arrived yet to say so.
    func percentage(at now: Date) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return min(max(usedPercentage, 0), 100)
    }
}

struct ClaudeUsage: Equatable {
    var fiveHour: ClaudeLimitWindow?
    var sevenDay: ClaudeLimitWindow?
}

/// Which terminal a session runs in, from the headers its hooks add.
/// Validated strictly: the tty ends up inside an AppleScript, and any local
/// process can POST to the listener.
struct ClaudeTerminalOrigin: Equatable {
    let bundleID: String // e.g. com.apple.Terminal
    let tty: String?     // e.g. /dev/ttys000

    init?(bundleID: String?, tty: String?) {
        guard let bundleID,
              bundleID.range(of: #"^[A-Za-z0-9][A-Za-z0-9.\-]{0,99}$"#, options: .regularExpression) != nil
        else { return nil }
        self.bundleID = bundleID

        // `ps -o tty=` prints e.g. "ttys000", padded with spaces.
        let trimmed = tty?.trimmingCharacters(in: .whitespaces) ?? ""
        if trimmed.range(of: #"^ttys?[0-9]{1,4}$"#, options: .regularExpression) != nil {
            self.tty = "/dev/" + trimmed
        } else {
            self.tty = nil
        }
    }
}

struct ClaudeSession: Identifiable, Equatable {
    let id: String // session_id
    var cwd: String?
    var startedAt = Date()
    var lastActivity = Date()
    var status: ClaudeSessionStatus = .idle
    /// The user clicked the bell for this wait: stop ringing, even though
    /// Claude only learns the answer once they reply in the terminal.
    var inputAcknowledged = false
    /// The terminal window to bring forward when this session needs you.
    var origin: ClaudeTerminalOrigin?
    /// This session's cost estimate from the status line, in USD.
    var costUSD: Double?
    /// Subagents running right now, agent_id → agent_type.
    var subagents: [String: String] = [:]

    /// The main agent while it works on a prompt, plus each running subagent.
    var activeAgentCount: Int {
        (status == .working ? 1 : 0) + subagents.count
    }

    var projectName: String {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude"
    }
}