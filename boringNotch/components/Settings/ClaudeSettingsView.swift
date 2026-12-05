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
    @Default(.claudeBesideMusic) var claudeBesideMusic
    @Default(.claudeSessionHistory) var claudeSessionHistory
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
                Text("Receives events from Claude Code hooks on localhost:7777.")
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
                    Text("Append this to your ~/.claude/settings.json.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Show in its own tab", isOn: $showClaudeTab)
                    Toggle("Show as a panel on Home", isOn: $showClaudePanel)
                    Toggle("Dancing crab in the closed notch while Claude works", isOn: $claudeLiveActivity)
                    if claudeLiveActivity {
                        Toggle("Show it beside the music bars while music plays", isOn: $claudeBesideMusic)
                    }
                    Toggle("Ring a bell when a session needs input", isOn: $claudeInputSound)
                    Toggle("Session history: click a session to see the agents since its last prompt", isOn: $claudeSessionHistory)
                        .onChange(of: claudeSessionHistory) { _, on in
                            if !on { ClaudeCodeManager.shared.clearHistory() }
                        }
                } header: {
                    Text("Interface")
                } footer: {
                    Text("The tab sits next to Home and Shelf in the opened notch. The Home panel shares the grid with your other panel and can be arranged under Layout.")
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

    /// What every hook runs: pipe the event JSON to the app, plus two headers
    /// saying where the session lives, so the bell can bring that tab forward.
    /// `$__CFBundleIdentifier` is the terminal app; `$PPID` is Claude itself.
    static let eventCommand = #"curl -s -m 1 -H 'Expect:' -H "X-Claude-App: $__CFBundleIdentifier" -H "X-Claude-TTY: $(ps -o tty= -p $PPID)" --data-binary @- http://localhost:7777/event"#

    static let hookEvents = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "Stop",
        "SubagentStart", "SubagentStop", "Notification", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "PreToolUse",
    ]

    /// PreToolUse fires for every tool; only questions to the user and
    /// subagent launches (Agent, called Task in older versions) matter.
    static let hookMatchers = ["PreToolUse": "AskUserQuestion|Agent|Task"]

    /// The hooks plus a status line that is just curl: the app replies to
    /// /usage with the text Claude Code shows.
    static var setupJSON: String {
        var hooks: [String: Any] = [:]
        for event in hookEvents {
            var hook: [String: Any] = ["type": "command", "command": eventCommand]
            // SessionEnd runs in the foreground so it isn't cut off as Claude exits.
            if event != "SessionEnd" { hook["async"] = true }
            var entry: [String: Any] = ["hooks": [hook]]
            if let matcher = hookMatchers[event] { entry["matcher"] = matcher }
            hooks[event] = [entry]
        }
        let root: [String: Any] = [
            "hooks": hooks,
            "statusLine": [
                "type": "command",
                "command": "curl -s -m 1 -H 'Expect:' --data-binary @- http://localhost:7777/usage",
                "refreshInterval": 5,
            ],
        ]
        let data = (try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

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
