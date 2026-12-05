//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    let label: String
    let icon: String
    let view: NotchViews

    // Keyed by the view, not a fresh UUID: the list is rebuilt on every render
    // now, and new IDs each time would make SwiftUI treat every tab as new.
    var id: NotchViews { view }
}

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.boringShelf) var boringShelf
    @Default(.claudeIntegration) var claudeIntegration
    @Default(.showClaudeTab) var showClaudeTab
    @ObservedObject private var claude = ClaudeCodeManager.shared
    @Namespace var animation

    /// Only the tabs whose feature is switched on.
    private var tabs: [TabModel] {
        var result = [TabModel(label: "Home", icon: "house.fill", view: .home)]
        if boringShelf {
            result.append(TabModel(label: "Shelf", icon: "tray.fill", view: .shelf))
        }
        if claudeIntegration && showClaudeTab {
            result.append(TabModel(label: "Claude", icon: "sparkle", view: .claude))
        }
        return result
    }

    /// The crab in the tab's white/grey like the other icons, dancing while
    /// agents work. 1.5pt pixels stay crisp on Retina and match symbol size.
    private var claudeTabIcon: some View {
        ClaudeCrab(dancing: claude.activeAgentCount > 0, color: nil, pixelSize: 1.5)
            .frame(width: 17, height: 15)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                    TabButton(
                        label: tab.label,
                        icon: tab.icon,
                        selected: coordinator.currentView == tab.view,
                        customIcon: tab.view == .claude ? AnyView(claudeTabIcon) : nil
                    ) {
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .frame(height: 26)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
        .clipShape(Capsule())
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
