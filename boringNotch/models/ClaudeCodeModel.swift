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
    let toolInput: ClaudeToolInput?

    // UserPromptSubmit
    let prompt: String?
}

/// The few tool_input fields the notch reads, from the Agent tool's call.
/// Every field is decoded on its own and dropped if its type is unexpected:
/// tool_input differs per tool, and one odd field must not lose the event.
struct ClaudeToolInput: Decodable {
    let prompt: String?
    let description: String?
    let subagentType: String?
    let model: String?

    private enum CodingKeys: String, CodingKey {
        case prompt, description, subagentType, model
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try? container.decode(String.self, forKey: .prompt)
        description = try? container.decode(String.self, forKey: .description)
        subagentType = try? container.decode(String.self, forKey: .subagentType)
        model = try? container.decode(String.self, forKey: .model)
    }
}

/// Who gave an agent its current task.
enum ClaudeAsker: Equatable {
    case user
    case mainAgent
    case subagent(type: String)
}

/// One agent working right now, as the "agents active" list shows it.
struct ClaudeAgentInfo: Identifiable, Equatable {
    let id: String
    let sessionID: String
    let projectName: String
    /// "Main agent", or the subagent's type such as "Explore".
    let name: String
    let model: String?
    /// The Agent tool's few-word description, when there is one.
    let summary: String?
    let task: String?
    let askedBy: ClaudeAsker
    let startedAt: Date
}

/// One agent in a session's history for the current turn: the main agent
/// answering the last prompt, or a subagent started since. Stays listed
/// after it finishes, until the next prompt starts a new turn.
struct ClaudeAgentRecord: Identifiable, Equatable {
    let id: String // agent_id, or "main" for the main agent
    let name: String
    var model: String?
    let summary: String?
    let task: String?
    let askedBy: ClaudeAsker
    let startedAt: Date
    var endedAt: Date?
}

/// A subagent running in a session.
struct ClaudeSubagent: Equatable {
    let type: String
    var summary: String?
    var task: String?
    var model: String?
    var askedBy: ClaudeAsker
    var startedAt = Date()
}

/// An Agent tool call seen in PreToolUse, waiting for its SubagentStart.
/// The two events share no ID, so they are paired by subagent type, in order.
struct ClaudePendingSpawn: Equatable {
    let subagentType: String?
    let summary: String?
    let task: String?
    let model: String?
    let askedBy: ClaudeAsker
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
    /// When Claude last finished a turn here, while that is still news: set on
    /// Stop, cleared by a click, the next prompt, or after a short while.
    var finishedAt: Date?
    /// The terminal window to bring forward when this session needs you.
    var origin: ClaudeTerminalOrigin?
    /// This session's cost estimate from the status line, in USD.
    var costUSD: Double?
    /// Subagents running right now, by agent_id.
    var subagents: [String: ClaudeSubagent] = [:]
    /// Agent tool calls whose subagent hasn't started yet.
    var pendingSpawns: [ClaudePendingSpawn] = []
    /// What the user last asked the main agent.
    var currentPrompt: String?
    var currentPromptAt: Date?
    /// The session's model, from the status line (e.g. "Opus").
    var model: String?
    /// Agents since the last prompt, oldest first. Empty while history is off.
    var turnHistory: [ClaudeAgentRecord] = []

    var statusText: String {
        switch status {
        case .working: return "Working"
        case .waitingForInput: return "Needs input"
        case .idle: return finishedAt != nil ? "Done" : "Idle"
        case .error: return "Error"
        }
    }

    /// The main agent while it works on a prompt, plus each running subagent.
    var activeAgentCount: Int {
        (status == .working ? 1 : 0) + subagents.count
    }

    var projectName: String {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude"
    }
}