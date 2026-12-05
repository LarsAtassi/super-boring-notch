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
    @Default(.showClaudeTab) var showClaudeTab
    @Default(.showClaudePanel) var showClaudePanel
    @Default(.claudeInputSound) var claudeInputSound
    @Default(.claudeLiveActivity) var claudeLiveActivity
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                // ClaudeCodeManager observes this setting itself, so no onChange.
                Toggle("Show Claude Code activity", isOn: $claudeIntegration)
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

            if claudeIntegration {
                Section {
                    HStack {
                        Text("Claude Code settings")
                        Spacer()
                        Button(copied ? "Copied" : "Copy to Clipboard") {
                            copySetup()
                        }
                    }
                } header: {
                    Text("Setup")
                } footer: {
                    Text("Paste into ~/.claude/settings.json, merging with anything already there, then start a new Claude Code session. The app can't edit that file itself: the macOS sandbox keeps it out of reach.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Show in its own tab", isOn: $showClaudeTab)
                    Toggle("Show as a panel on Home", isOn: $showClaudePanel)
                    Toggle("Dancing crab in the closed notch while Claude works", isOn: $claudeLiveActivity)
                    Toggle("Ring a bell when a session needs input", isOn: $claudeInputSound)
                } header: {
                    Text("Where to show it")
                } footer: {
                    Text("The tab sits next to Home and Shelf in the opened notch. The Home panel shares the grid with your other panels; arrange it under Layout.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // Don't leave the notch on a tab that no longer exists.
        .onChange(of: claudeIntegration) { _, _ in leaveHiddenClaudeTab() }
        .onChange(of: showClaudeTab) { _, _ in leaveHiddenClaudeTab() }
        .formStyle(.grouped)
        .navigationTitle("Claude")
    }

    private func copySetup() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.setupJSON, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// Hooks for sessions, prompts and subagents, and a status line that is just curl:
    /// the app replies to /usage with the text Claude Code shows.
    /// SessionEnd runs in the foreground so it isn't cut off as Claude exits.
    static let setupJSON = #"""
    {
      "hooks": {
        "SessionStart": [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "SessionEnd":   [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event" }] }],
        "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "Stop":             [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "SubagentStart":    [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "SubagentStop":     [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "Notification":     [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }],
        "PostToolUseFailure":[{ "hooks": [{ "type": "command", "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/event", "async": true }] }]
      },
      "statusLine": {
        "type": "command",
        "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/usage",
        "refreshInterval": 5
      }
    }
    """#

    private func leaveHiddenClaudeTab() {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.currentView == .claude && !(claudeIntegration && showClaudeTab) {
            coordinator.currentView = .home
        }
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
