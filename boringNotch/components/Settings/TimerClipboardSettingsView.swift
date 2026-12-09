//
//  TimerClipboardSettingsView.swift
//  boringNotch
//
//  Settings → Timer and Settings → Clipboard.
//

import Defaults
import SwiftUI

struct TimerSettings: View {
    @Default(.showTimerPanel) private var showTimerPanel
    @Default(.timerSound) private var timerSound

    var body: some View {
        Form {
            Section {
                Toggle("Show the timer panel on Home", isOn: $showTimerPanel)
                Toggle("Play a sound when the time is up", isOn: $timerSound)
            } header: {
                Text("Timer")
            } footer: {
                Text("Start a countdown from the opened notch. While it runs, the closed notch shows the remaining time, next to the music or Claude activity if there is one. The panel's position and width are set under Layout.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Timer")
    }
}

struct ClipboardSettings: View {
    @Default(.clipboardHistory) private var clipboardHistory
    @Default(.showClipboardPanel) private var showClipboardPanel
    @Default(.showClipboardTab) private var showClipboardTab
    @Default(.clipboardHistoryLimit) private var limit
    @Default(.closeNotchAfterClipboardCopy) private var closeAfterCopy
    @ObservedObject private var clipboard = ClipboardManager.shared

    var body: some View {
        Form {
            Section {
                Toggle("Keep a history of copied text", isOn: $clipboardHistory)
                if clipboardHistory {
                    accessRow
                }
            } header: {
                Text("Clipboard history")
            } footer: {
                Text("Off by default, because it means this app reads everything you copy. The history is kept in memory only and is gone when the app quits. Nothing is written to disk or sent anywhere. Entries that a password manager marks as confidential are skipped, and only text is recorded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if clipboardHistory {
                Section {
                    Toggle("Show a Clipboard tab in the notch", isOn: $showClipboardTab)
                    Toggle("Show the clipboard panel on Home", isOn: $showClipboardPanel)
                    Toggle("Close the notch after copying an entry", isOn: $closeAfterCopy)
                    Picker("Entries to keep", selection: $limit) {
                        ForEach([5, 10, 15, 20, 30], id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .onChange(of: limit) { _, _ in clipboard.trim() }
                    HStack {
                        Text(clipboard.entries.isEmpty
                             ? "Nothing remembered right now"
                             : (clipboard.entries.count == 1
                                ? "1 entry remembered"
                                : "\(clipboard.entries.count) entries remembered"))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear History") { clipboard.clear() }
                            .disabled(clipboard.entries.isEmpty)
                    }
                } header: {
                    Text("Tab and panel")
                } footer: {
                    Text("Click an entry in the tab or the panel to put it back on the clipboard, then paste as usual. The tab sits next to Home in the opened notch and has room to show more of each entry. The panel's position and width are set under Layout.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // Don't leave the notch on a tab that no longer exists.
        .onChange(of: clipboardHistory) { _, _ in leaveHiddenClipboardTab() }
        .onChange(of: showClipboardTab) { _, _ in leaveHiddenClipboardTab() }
        .formStyle(.grouped)
        .navigationTitle("Clipboard")
    }

    private func leaveHiddenClipboardTab() {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.currentView == .clipboard && !(clipboardHistory && showClipboardTab) {
            coordinator.currentView = .home
        }
    }

    /// What macOS itself will do about this app reading the clipboard, where
    /// the system has a say (the "Paste from Other Apps" privacy setting).
    @ViewBuilder
    private var accessRow: some View {
        switch clipboard.systemAccess {
        case .allowed, .unknown:
            EmptyView()
        case .asks:
            Label(
                "macOS may ask before this app reads the clipboard. To stop the prompts, allow it under System Settings → Privacy & Security → Paste from Other Apps.",
                systemImage: "hand.raised.fill"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        case .denied:
            Label(
                "macOS is blocking this app from reading the clipboard. Allow it under System Settings → Privacy & Security → Paste from Other Apps.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(.orange)
        }
    }
}
