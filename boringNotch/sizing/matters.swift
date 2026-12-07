//
//  sizeMatters.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 05/08/24.
//

import Combine
import Defaults
import Foundation
import SwiftUI

let downloadSneakSize: CGSize = .init(width: 65, height: 1)
let batterySneakSize: CGSize = .init(width: 160, height: 1)

let shadowPadding: CGFloat = 20

/// Bounds for the user-configurable expanded notch. The upper bounds keep the
/// panel from growing past a typical built-in display. The lowest height in use
/// depends on how many rows of panels there are; see `minimumHeight`.
enum OpenNotchSizeLimits {
    static let widthRange: ClosedRange<CGFloat> = 400...1200
    static let heightRange: ClosedRange<CGFloat> = 150...500
    static let defaultWidth: CGFloat = 640
    static let defaultHeight: CGFloat = 190

    /// Most rows the Layout page offers. Three rows at their minimum height
    /// still fit under `heightRange`'s upper bound.
    static let maximumRows = 3

    /// The least height a row of panels can be given before the panels in it
    /// start to lose an edge. Measured: the timer needs 110 pt and the
    /// calendar's empty state 120 pt.
    static let minimumRowHeight: CGFloat = 120

    /// Everything in the opened notch that is not a row of panels: the header,
    /// as tall as the tallest built-in notch, and the padding under the rows.
    static let chromeHeight: CGFloat = 50

    /// The shortest the opened notch may be with this many rows of panels.
    /// Cards take their padding out of each row, so rows on cards are given
    /// that much more.
    static func minimumHeight(rows: Int, onCards: Bool) -> CGFloat {
        let rows = CGFloat(max(1, rows))
        let rowHeight = minimumRowHeight + (onCards ? NotchMetrics.panelPadding * 2 : 0)
        let needed = chromeHeight + rowHeight * rows + NotchMetrics.panelSpacing * (rows - 1)
        return needed.clamped(to: heightRange)
    }

    /// The heights the opened notch may have with the panels as they are
    /// arranged now.
    static var currentHeightRange: ClosedRange<CGFloat> {
        let minimum = minimumHeight(
            rows: NotchPanelLayout.rowCount,
            onCards: Defaults[.notchPanelCards]
        )
        return minimum...heightRange.upperBound
    }
}

/// Size of the notch while open. Computed rather than constant so changing the
/// setting takes effect without a relaunch.
///
/// The height is the one the user chose, raised where the panels are arranged
/// in more rows than that height can hold. The stored setting is left alone,
/// so going back to fewer rows gives the chosen height back.
var openNotchSize: CGSize {
    .init(
        width: Defaults[.openNotchWidth].clamped(to: OpenNotchSizeLimits.widthRange),
        height: Defaults[.openNotchHeight].clamped(to: OpenNotchSizeLimits.currentHeightRange)
    )
}

/// Tells the window when the opened notch's size changes for a reason other
/// than the size sliders: a panel switched on from its own settings page, or
/// dragged onto a new row, makes the notch taller, and so does opening a
/// mirror that has a row to itself.
@MainActor
final class OpenNotchSizeFollower {
    static let shared = OpenNotchSizeFollower()

    private var observation: AnyCancellable?
    private var lastSize = openNotchSize

    private init() {}

    /// Called once at launch.
    func activate() {
        guard observation == nil else { return }
        observation = Defaults.publisher(keys: NotchPanelLayout.rowCountKeys + [.notchPanelCards], options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.check() }
    }

    func check() {
        let size = openNotchSize
        guard size != lastSize else { return }
        lastSize = size
        NotificationCenter.default.post(name: .openNotchSizeChanged, object: nil)
    }
}

var windowSize: CGSize {
    .init(width: openNotchSize.width, height: openNotchSize.height + shadowPadding)
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

@MainActor func getScreenFrame(_ screenUUID: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }
    
    if let screen = selectedScreen {
        return screen.frame
    }
    
    return nil
}

@MainActor func getClosedNotchSize(screenUUID: String? = nil) -> CGSize {
    // Default notch size, to avoid using optionals
    var notchHeight: CGFloat = Defaults[.nonNotchHeight]
    var notchWidth: CGFloat = 185

    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }

    // Check if the screen is available
    if let screen = selectedScreen {
        // Calculate and set the exact width of the notch
        if let topLeftNotchpadding: CGFloat = screen.auxiliaryTopLeftArea?.width,
           let topRightNotchpadding: CGFloat = screen.auxiliaryTopRightArea?.width
        {
            notchWidth = screen.frame.width - topLeftNotchpadding - topRightNotchpadding + 4
        }

        // Check if the Mac has a notch
        if screen.safeAreaInsets.top > 0 {
            // This is a display WITH a notch - use notch height settings
            notchHeight = Defaults[.notchHeight]
            if Defaults[.notchHeightMode] == .matchRealNotchSize {
                notchHeight = screen.safeAreaInsets.top
            } else if Defaults[.notchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        } else {
            // This is a display WITHOUT a notch - use non-notch height settings
            notchHeight = Defaults[.nonNotchHeight]
            if Defaults[.nonNotchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        }
    }

    return .init(width: notchWidth, height: notchHeight)
}
