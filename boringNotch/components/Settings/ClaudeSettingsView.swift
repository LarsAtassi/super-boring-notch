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
    @Default(.claudeUsageRing) var claudeUsageRing
    @Default(.claudeDoneCue) var claudeDoneCue
    @Default(.claudeDoneSound) var claudeDoneSound
    @Default(.claudeDoneMinimumSeconds) var claudeDoneMinimumSeconds
    @Default(.claudeSessionHistory) var claudeSessionHistory
    @Default(.claudeAPIMode) var claudeAPIMode
    @Default(.claudeAPIBaseURL) var claudeAPIBaseURL
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @ObservedObject private var api = ClaudeAPIMode.shared
    @State private var copied = false
    @State private var keyDraft = ""
    @State private var urlDraft = ""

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
                        Toggle("Usage ring on the left: the 5-hour limit, or the weekly one when no 5-hour window is running", isOn: $claudeUsageRing)
                        Toggle("Check mark when Claude finishes a turn; click it to go to the session", isOn: $claudeDoneCue)
                            .onChange(of: claudeDoneCue) { _, on in
                                if !on { ClaudeCodeManager.shared.clearFinished() }
                            }
                    }
                    Toggle("Ring a bell when a session needs input", isOn: $claudeInputSound)
                    Toggle("Play a soft sound when Claude finishes a turn", isOn: $claudeDoneSound)
                    if (claudeLiveActivity && claudeDoneCue) || claudeDoneSound {
                        Picker("Shortest turn to announce", selection: $claudeDoneMinimumSeconds) {
                            ForEach(doneMinimumChoices, id: \.self) { seconds in
                                Text(Self.minimumLabel(seconds)).tag(seconds)
                            }
                        }
                    }
                    Toggle("Session history: click a session to see the agents since its last prompt", isOn: $claudeSessionHistory)
                        .onChange(of: claudeSessionHistory) { _, on in
                            if !on { ClaudeCodeManager.shared.clearHistory() }
                        }
                } header: {
                    Text("Interface")
                } footer: {
                    Text("The tab sits next to Home and Shelf in the opened notch. The Home panel shares the grid with your other panel and can be arranged under Layout. A turn shorter than the one chosen finishes without check mark or sound. The check mark stays for two minutes, or until you click it or send the next prompt. Plan limits come from a Claude Code session in a terminal; the last ones reported are kept until a new session updates them. A dot inside the ring means it shows the weekly limit.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                apiSection
            }
        }
        // Don't leave the notch on a tab that no longer exists.
        .onChange(of: claudeIntegration) { _, _ in leaveHiddenClaudeTab() }
        .onChange(of: showClaudeTab) { _, _ in leaveHiddenClaudeTab() }
        .formStyle(.grouped)
        .navigationTitle("Claude")
    }

    /// Choices for the shortest turn that gets a check mark and a sound, in
    /// seconds, and always the stored one so the picker never shows a blank.
    private var doneMinimumChoices: [Int] {
        var choices = [0, 15, 30, 60, 120, 300, 600]
        if !choices.contains(claudeDoneMinimumSeconds) { choices.append(claudeDoneMinimumSeconds) }
        return choices.sorted()
    }

    private static func minimumLabel(_ seconds: Int) -> String {
        switch seconds {
        case ...0: return "Always"
        case ..<60: return "\(seconds) seconds"
        case 60: return "1 minute"
        default: return seconds % 60 == 0 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
        }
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

    // API access

    private var apiSection: some View {
        Section {
            // Switches through ClaudeAPIMode, not onChange, so flipping it from
            // the notch while this view is open doesn't switch twice.
            Toggle("Use an API key instead of my Claude plan", isOn: Binding(
                get: { claudeAPIMode },
                set: { api.setEnabled($0) }
            ))

            LabeledContent("API key") {
                HStack {
                    SecureField(api.hasKey ? "Saved in the Keychain" : "sk-ant-…", text: $keyDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey)
                        .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    if api.hasKey {
                        Button("Remove", role: .destructive) { api.removeKey() }
                    }
                }
            }

            LabeledContent("API URL") {
                HStack {
                    TextField("", text: $urlDraft, prompt: Text(ClaudeAPIMode.defaultBaseURL))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveURL)
                    Button("Apply", action: saveURL)
                        .disabled(urlDraft == claudeAPIBaseURL)
                }
            }

            LabeledContent("Claude Code settings") {
                HStack {
                    Text(api.settingsFilePath ?? "Not connected")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Button(api.settingsFilePath == nil ? "Choose…" : "Change…") {
                        api.chooseSettingsFile()
                    }
                }
            }

            if let error = api.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            } else if claudeAPIMode && api.isActive {
                Label("Claude Code is using your API key", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
            }
        } header: {
            Text("API access")
        } footer: {
            Text("While this is on, Claude Code bills your API key instead of your Claude plan. The key stays in the macOS Keychain and Claude Code asks SuperBoringNotch for it. On quitting SuperBoringNotch Claude Code will go back to your default plan. \"Choose…\" gives the app access to ~/.claude/settings.json only. A changed API URL applies to new Claude Code sessions.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { urlDraft = claudeAPIBaseURL }
    }

    private func saveKey() {
        api.saveKey(keyDraft)
        keyDraft = ""
    }

    private func saveURL() {
        guard let url = ClaudeAPIMode.validatedBaseURL(urlDraft) else {
            urlDraft = claudeAPIBaseURL
            return
        }
        claudeAPIBaseURL = url
        urlDraft = url
        // Rewrite settings.json with the new URL right away if API mode is on.
        if claudeAPIMode { api.setEnabled(true) }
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
