import SwiftUI

struct ClaudePanelView: View {
    @ObservedObject var claude = ClaudeCodeManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if claude.activeSessions.isEmpty {
                Text("No Claude sessions").foregroundStyle(.secondary)
            }
            ForEach(claude.activeSessions) { session in
                Label(session.projectName, systemImage: "terminal")
            }
        }
    }
}