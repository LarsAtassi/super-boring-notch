//
//  TabButton.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

struct TabButton: View {
    let label: String
    let icon: String
    let selected: Bool
    /// Drawn instead of the SF Symbol when set (the Claude crab).
    var customIcon: AnyView? = nil
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            Group {
                if let customIcon {
                    customIcon
                } else {
                    Image(systemName: icon)
                }
            }
            .padding(.horizontal, 15)
            .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

#Preview {
    TabButton(label: "Home", icon: "tray.fill", selected: true) {
        print("Tapped")
    }
}
