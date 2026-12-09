//
//  BoringHeader.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct BoringHeader: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @StateObject var tvm = ShelfStateViewModel.shared
    @Default(.claudeIntegration) var claudeIntegration
    @Default(.showClaudeTab) var showClaudeTab
    @Default(.clipboardHistory) var clipboardHistory
    @Default(.showClipboardTab) var showClipboardTab
    @Default(.boringShelf) var boringShelf
    @Default(.showMirror) var showMirror
    @Namespace private var tabSelection
    /// Measured width of the buttons on the right (mirror, settings, battery),
    /// which share that side with any tabs that did not fit on the left.
    @State private var buttonsWidth: CGFloat = 0

    private struct TabLayout {
        var tabWidth = TabSelectionView.standardTabWidth
        var left: [TabModel] = []
        var right: [TabModel] = []
    }

    /// Where each tab goes, given the width of one side of the header.
    ///
    /// The tabs stay together on the left for as long as they fit there, a
    /// little narrower if that is what it takes. Once they do not, as many as
    /// fit go on the left and the rest on the right, next to the housing. If
    /// the right side cannot take those beside its buttons, the tabs get
    /// narrower again, a little at a time, until everything fits or they are
    /// as narrow as an icon allows.
    private func tabLayout(side: CGFloat) -> TabLayout {
        let all = tabs
        guard !all.isEmpty else { return TabLayout() }
        let buttons = buttonsWidth > 0 ? buttonsWidth + Self.rightSpacing : 0

        let together = (side / CGFloat(all.count)).rounded(.down)
        if together >= TabSelectionView.minimumTabWidth {
            return TabLayout(
                tabWidth: min(TabSelectionView.standardTabWidth, together),
                left: all,
                right: []
            )
        }

        var width = TabSelectionView.standardTabWidth
        while true {
            let leftCount = min(all.count, Int(side / width))
            let rightCount = all.count - leftCount
            let fits = rightCount == 0 || CGFloat(rightCount) * width + buttons <= side
            if fits || width <= TabSelectionView.tightTabWidth {
                return TabLayout(
                    tabWidth: width,
                    left: Array(all.prefix(leftCount)),
                    right: Array(all.dropFirst(leftCount))
                )
            }
            width = max(TabSelectionView.tightTabWidth, width - 1)
        }
    }

    private static let rightSpacing: CGFloat = 4

    private var claudeTab: Bool { claudeIntegration && showClaudeTab }
    private var clipboardTab: Bool { clipboardHistory && showClipboardTab }

    /// The shelf's own rule for showing tabs, or a Claude or Clipboard tab to
    /// switch to
    private var showsTabs: Bool {
        let shelfTabs = (!tvm.isEmpty || coordinator.alwaysShowTabs) && Defaults[.boringShelf]
        return shelfTabs || claudeTab || clipboardTab
    }

    private var tabs: [TabModel] {
        guard showsTabs else { return [] }
        return TabModel.enabled(shelf: boringShelf, claude: claudeTab, clipboard: clipboardTab)
    }

    var body: some View {
        GeometryReader { geo in
            content(width: geo.size.width)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
    }

    /// The header is two equal sides around the camera housing. Tabs go on
    /// the left as far as they fit; a narrow notch leaves room for fewer, and
    /// the rest carry on to the right of the housing instead of being cut off.
    private func content(width: CGFloat) -> some View {
        let housing = vm.notchState == .open ? vm.closedNotchSize.width : 0
        let side = max(0, (width - housing) / 2)
        let layout = tabLayout(side: side)

        return HStack(spacing: 0) {
            HStack {
                if !layout.left.isEmpty {
                    TabSelectionView(tabs: layout.left, tabWidth: layout.tabWidth, animation: tabSelection)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
            }

            HStack(spacing: Self.rightSpacing) {
                if vm.notchState == .open {
                    if !layout.right.isEmpty {
                        TabSelectionView(tabs: layout.right, tabWidth: layout.tabWidth, animation: tabSelection)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: Self.rightSpacing) {
                        if showMirror {
                            Button(action: {
                                vm.toggleCameraPreview()
                            }) {
                                Capsule()
                                    .fill(.black)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        Image(systemName: "web.camera")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        if Defaults[.settingsIconInNotch] {
                            Button(action: {
                                DispatchQueue.main.async {
                                    SettingsWindowController.shared.showWindow()
                                }
                                
                            }) {
                                Capsule()
                                    .fill(.black)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        Image(systemName: "gear")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        if Defaults[.showBatteryIndicator] {
                            BoringBatteryView(
                                batteryWidth: 30,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn,
                                levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity,
                                timeToFullCharge: batteryModel.timeToFullCharge,
                                isForNotification: false
                            )
                        }
                    }
                    // Measured rather than added up: the battery's width
                    // depends on its own settings.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { buttonsWidth = $0 }
                }
            }
            .font(.system(.headline, design: .rounded))
            // With tabs on this side the row is anchored at the housing: if
            // it ever runs out of room, the buttons are what run off the far
            // edge, never a tab under the housing.
            .frame(maxWidth: .infinity, alignment: layout.right.isEmpty ? .trailing : .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
