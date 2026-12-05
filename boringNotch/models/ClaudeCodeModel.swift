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
}

enum ClaudeSessionStatus: Equatable {
    case idle, working, waitingForInput, error
}

/// The JSON Claude Code pipes to the status line command. 
/// Decoded:
/// Model name
/// Plan limits
struct ClaudeStatusLinePayload: Decodable {
    let model: Model?
    let rateLimits: RateLimits?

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

struct ClaudeSession: Identifiable, Equatable {
    let id: String // session_id
    var cwd: String?
    var startedAt = Date()
    var lastActivity = Date()
    var status: ClaudeSessionStatus = .idle

    var projectName: String {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude"
    }
}