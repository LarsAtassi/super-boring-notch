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