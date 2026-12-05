//
//  ClaudeSettingsView.swift
//  boringNotch
//
//  Settings -> Claude: turns the Claude Code integration on and off.
//

import Defaults
import SwiftUI

struct ClaudeSettings: View {
    @Default(.claudeIntegration) var claudeIntegration
    @ObservedObject private var claude = ClaudeCodeManager.shared

    var body: some View {
        Form {
            Section {
                Toggle("Show Claude Code activity", isOn: $claudeIntegration)
                    .onChange(of: claudeIntegration) { _, on in
                        ClaudeCodeManager.shared.setEnabled(on)
                    }
                if claudeIntegration {
                    ClaudeListenerStatusRow(
                        isListening: claude.isListening,
                        sessionCount: claude.sessions.count
                    )
                }
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Receives events from Claude Code hooks on localhost:7777. Nothing is reachable from other machines, and nothing is sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Claude")
    }
}

/// Says whether the listener actually came up, since a port already in use
/// (for example a second copy of the app) otherwise fails silently.
private struct ClaudeListenerStatusRow: View {
    let isListening: Bool
    let sessionCount: Int

    var body: some View {
        if isListening {
            Label(
                sessionCount == 1 ? "Listening · 1 session" : "Listening · \(sessionCount) sessions",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
            .font(.caption)
        } else {
            Label(
                "Not listening — port 7777 may be in use by another app",
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.orange)
            .font(.caption)
        }
    }
}
