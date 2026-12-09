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

    /// Only the tabs whose feature is switched on, in the order they appear.
    static func enabled(shelf: Bool, claude: Bool, clipboard: Bool) -> [TabModel] {
        var result = [TabModel(label: "Home", icon: "house.fill", view: .home)]
        if shelf {
            result.append(TabModel(label: "Shelf", icon: "tray.fill", view: .shelf))
        }
        if claude {
            result.append(TabModel(label: "Claude", icon: "sparkle", view: .claude))
        }
        if clipboard {
            result.append(TabModel(label: "Clipboard", icon: "clipboard.fill", view: .clipboard))
        }
        return result
    }
}

/// A run of tab buttons. The header shows one run left of the camera housing
/// and, when the notch is too narrow for all of them there, a second run to
/// its right with the rest.
struct TabSelectionView: View {
    /// How wide a tab is when there is room, and how far it may be squeezed
    /// when there is not. Fixed widths, so the header can work out how many
    /// fit beside the housing without measuring them.
    static let standardTabWidth: CGFloat = 48
    static let minimumTabWidth: CGFloat = 36
    /// The least a tab gets once the tabs are split around the housing and
    /// the notch is at its narrowest: the icons close together, but all of
    /// them there.
    static let tightTabWidth: CGFloat = 24

    let tabs: [TabModel]
    var tabWidth: CGFloat = TabSelectionView.standardTabWidth
    /// Shared between the two runs, so the selection capsule belongs to
    /// whichever run holds the selected tab.
    let animation: Namespace.ID

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var claude = ClaudeCodeManager.shared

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
                    .frame(width: tabWidth, height: 26)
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
