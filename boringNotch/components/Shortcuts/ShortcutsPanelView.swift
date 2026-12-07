//
//  ShortcutsPanelView.swift
//  boringNotch
//
//  Grid of tiles in the opened notch that run Apple Shortcuts.
//

import Defaults
import SwiftUI

struct ShortcutsPanelView: View {
    @EnvironmentObject var vm: BoringViewModel
    @Default(.shortcutItems) var shortcutItems
    @Default(.closeNotchAfterShortcut) var closeAfterRun
    @Default(.shortcutTileHeight) var tileHeight
    @ObservedObject private var store = ShortcutResultStore.shared

    /// Set while a shortcut is firing, purely so the tile can acknowledge the tap.
    @State private var firingID: UUID?

    var body: some View {
        Group {
            if shortcutItems.isEmpty {
                emptyState
            } else {
                // The tile size is solved against the real available area rather
                // than fixed, so the panel fills whatever space the grid cell and
                // the notch height give it instead of leaving a dead margin.
                GeometryReader { geo in
                    let solution = ShortcutGridLayout.solve(
                        count: shortcutItems.count,
                        size: geo.size,
                        spacing: NotchMetrics.tileSpacing,
                        preferredTile: tileHeight
                    )

                    if let solution {
                        if solution.scrolls {
                            // Too many tiles for the space at a legible size —
                            // scroll rather than overflow the panel.
                            ScrollView(.vertical, showsIndicators: false) {
                                tileGrid(solution)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        } else {
                            tileGrid(solution)
                                .frame(
                                    maxWidth: .infinity,
                                    maxHeight: .infinity,
                                    alignment: .topLeading
                                )
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tileGrid(_ solution: ShortcutGridSolution) -> some View {
        let rows = stride(from: 0, to: shortcutItems.count, by: solution.columns).map { start in
            Array(shortcutItems[start..<min(start + solution.columns, shortcutItems.count)])
        }

        return VStack(alignment: .leading, spacing: NotchMetrics.tileSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: NotchMetrics.tileSpacing) {
                    ForEach(row) { item in
                        ShortcutTile(
                            item: item,
                            isFiring: firingID == item.id,
                            height: solution.tileHeight,
                            result: store.results[item.id],
                            isRunning: store.running.contains(item.id),
                            action: { run(item) }
                        )
                        .frame(width: solution.tileWidth)
                    }
                }
            }
        }
        .animation(NotchMetrics.layoutAnimation, value: solution)
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.tertiary)
            Text("No shortcuts")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Add them in Settings")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .multilineTextAlignment(.center)
    }

    private func run(_ item: ShortcutItem) {
        firingID = item.id
        if item.showsResult {
            // The point of clicking a result tile is to see the new value, so
            // the notch stays open for it.
            store.refresh(item)
        } else {
            ShortcutsRunner.run(item)
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            firingID = nil
            if closeAfterRun && !item.showsResult {
                vm.close()
            }
        }
    }
}

/// A tile modelled on the cards in Shortcuts.app: a tinted face, the glyph
/// top-left, the name bottom-left.
struct ShortcutTile: View {
    let item: ShortcutItem
    var isFiring: Bool = false
    var height: CGFloat = 62
    /// What the shortcut last output, for a tile set to show it.
    var result: ShortcutResult? = nil
    var isRunning: Bool = false
    /// Previews in settings shouldn't react to the pointer.
    var isInteractive: Bool = true
    var action: () -> Void = {}

    @State private var isHovering = false

    private var base: Color { item.color }

    /// Outline tiles sit on a dark face, so their content takes the tint.
    private var contentColor: Color {
        item.style == .outline ? base : .white
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(contentColor)
                        .shadow(color: .black.opacity(item.style == .outline ? 0 : 0.25), radius: 1, y: 0.5)
                    if item.showsResult {
                        Spacer(minLength: 2)
                        // Pulses while the shortcut runs; hollow when the last
                        // run failed and the value below is an old one.
                        ShortcutResultDot(
                            color: contentColor,
                            isRunning: isRunning,
                            isStale: result?.failed ?? false
                        )
                    }
                }

                if item.showsResult {
                    Spacer(minLength: 2)
                    Text(result?.text ?? "–")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(contentColor.opacity(result?.text == nil ? 0.55 : 1))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .contentTransition(.opacity)
                    if item.showsLabel {
                        Text(item.displayLabel)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(contentColor.opacity(0.8))
                            .lineLimit(1)
                    }
                } else if item.showsLabel {
                    Spacer(minLength: 4)
                    Text(item.displayLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(contentColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: (item.showsLabel || item.showsResult) ? .topLeading : .center
            )
            .animation(.easeOut(duration: 0.2), value: result?.text)
            .frame(height: height)
            .background { face }
            .scaleEffect(isFiring ? 0.94 : (isHovering ? 1.03 : 1.0))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .allowsHitTesting(isInteractive)
        .onHover { hovering in
            guard isInteractive else { return }
            withAnimation(NotchMetrics.hoverAnimation) { isHovering = hovering }
        }
        .animation(NotchMetrics.pressAnimation, value: isFiring)
    }

    private var helpText: String {
        guard item.showsResult else { return item.displayLabel }
        guard let result else { return "\(item.displayLabel): click to run" }
        let age = result.updatedAt.formatted(date: .omitted, time: .shortened)
        return result.failed
            ? "\(item.displayLabel): the last run failed. Click to try again."
            : "\(item.displayLabel): updated \(age). Click to refresh."
    }

    @ViewBuilder
    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: NotchMetrics.tileRadius, style: .continuous)
        let lift = isHovering ? 1.0 : 0.0

        switch item.style {
        case .gradient:
            // Shade by mixing toward black rather than by lowering opacity.
            // Opacity over the notch's black face desaturates as it darkens,
            // which is what made these read as muddy next to Shortcuts.app's
            // vivid cards.
            shape
                .fill(
                    LinearGradient(
                        colors: [
                            base.lightened(by: 0.06 + 0.06 * lift),
                            base.darkened(by: 0.20 - 0.06 * lift)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay { topEdgeHighlight(shape) }
                .shadow(color: base.opacity(0.35 * lift), radius: 6, y: 2)

        case .filled:
            shape
                .fill(base.lightened(by: 0.06 * lift))
                .overlay { topEdgeHighlight(shape) }
                .shadow(color: base.opacity(0.35 * lift), radius: 6, y: 2)

        case .glass:
            shape
                .fill(base.opacity(0.20 + 0.12 * lift))
                .overlay {
                    shape.strokeBorder(base.opacity(0.45 + 0.2 * lift), lineWidth: 0.8)
                }

        case .outline:
            shape
                .fill(Color.white.opacity(0.05 + 0.05 * lift))
                .overlay {
                    shape.strokeBorder(base.opacity(0.7 + 0.3 * lift), lineWidth: 1.2)
                }
        }
    }

    /// Hairline highlight along the top edge, the way Apple's tinted cards
    /// catch light.
    private func topEdgeHighlight(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(
            LinearGradient(
                colors: [.white.opacity(0.28), .white.opacity(0.04)],
                startPoint: .top,
                endPoint: .bottom
            ),
            lineWidth: 0.8
        )
    }
}

/// The small status light on a result tile.
private struct ShortcutResultDot: View {
    let color: Color
    let isRunning: Bool
    let isStale: Bool
    @State private var pulsing = false

    var body: some View {
        Circle()
            .strokeBorder(color.opacity(0.9), lineWidth: 1.2)
            .background(Circle().fill(color.opacity(isStale ? 0 : 0.9)))
            .frame(width: 6, height: 6)
            .opacity(isRunning ? (pulsing ? 0.25 : 1) : (isStale ? 0.9 : 0.55))
            .animation(
                isRunning ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true) : .default,
                value: pulsing
            )
            .onChange(of: isRunning, initial: true) { _, running in pulsing = running }
            .padding(.top, 2)
    }
}
