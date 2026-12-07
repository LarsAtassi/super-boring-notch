//
//  LayoutSettingsView.swift
//  boringNotch
//
//  Size of the opened notch, and which panels appear in it.
//

import Defaults
import SwiftUI

struct LayoutSettings: View {
    @Default(.openNotchWidth) var openWidth
    @Default(.openNotchHeight) var openHeight
    @Default(.notchPanelOrder) var panelOrder
    @Default(.notchGridColumns) var gridColumns
    @Default(.notchPanelSpans) private var panelSpans
    @Default(.notchPanelCards) private var panelCards

    // Panel toggles write through to their own Defaults keys, which SwiftUI does
    // not observe via `panelOrder`. This forces a redraw when one flips.
    @Default(.showMusicPanel) private var showMusic
    @Default(.showCalendar) private var showCalendar
    @Default(.showShortcutsPanel) private var showShortcuts
    @Default(.showMirror) private var showMirror
    @Default(.showClaudePanel) private var showClaude
    @Default(.showTimerPanel) private var showTimer
    @Default(.showClipboardPanel) private var showClipboard
    @Default(.showSystemStatsPanel) private var showStats
    @Default(.claudeIntegration) private var claudeIntegration

    @State private var showsList = false

    /// The widths each column count was last left with, for as long as this
    /// page is open, so trying 2 columns and going back to 4 does not lose
    /// the 4-column layout.
    @State private var rememberedWidths: [Int: RememberedWidths] = [:]

    private struct RememberedWidths {
        let panels: [NotchPanel]
        let spans: [Int]
    }

    /// The arrangement each row count was last left with, on the same terms:
    /// trying two rows and going back to one gives the one-row layout back.
    @State private var rememberedRows: [Int: LayoutEditorRows] = [:]

    var body: some View {
        Form {
            Section {
                LabeledContent("Width") {
                    HStack(spacing: 10) {
                        Slider(value: $openWidth, in: OpenNotchSizeLimits.widthRange)
                            .onChange(of: openWidth) { _, value in
                                let snapped = (value / 10).rounded() * 10
                                if snapped != value { openWidth = snapped }
                                postSizeChange()
                            }
                        Text("\(openWidth, specifier: "%.0f") pt")
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }

                LabeledContent("Height") {
                    HStack(spacing: 10) {
                        // Shows the height in use, which is the chosen one
                        // unless the rows need more.
                        Slider(value: heightBinding, in: heightRange)
                            .onChange(of: openHeight) { _, value in
                                let snapped = (value / 5).rounded() * 5
                                if snapped != value { openHeight = snapped }
                                postSizeChange()
                            }
                        Text("\(effectiveHeight, specifier: "%.0f") pt")
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }

                HStack {
                    Button("Reset to default") {
                        openWidth = OpenNotchSizeLimits.defaultWidth
                        openHeight = OpenNotchSizeLimits.defaultHeight
                        postSizeChange()
                    }
                    Spacer()
                    Button("Preview") {
                        NotchPreviewer.showNotch()
                    }
                }
            } header: {
                Text("Opened notch size")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Applies to the notch when it is expanded. The closed notch keeps its real size, which is set under Appearance.")
                    Text(rowCount == 1
                         ? "The notch is at least \(Int(heightRange.lowerBound)) pt tall, so that no panel is cut off."
                         : "With \(rowCount) rows of panels the notch is at least \(Int(heightRange.lowerBound)) pt tall, so that no panel is cut off.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                LayoutEditor(
                    notchSize: CGSize(width: openWidth, height: effectiveHeight),
                    columns: gridColumns,
                    visible: enabledPanels,
                    hidden: panels.filter { !$0.isEnabled },
                    spans: Dictionary(uniqueKeysWithValues: enabledPanels.map { ($0, $0.span) }),
                    flagged: flaggedPanels,
                    onChange: applyLayout
                )
                .padding(.vertical, 4)

                Picker("Columns", selection: $gridColumns) {
                    ForEach(Array(NotchGrid.columnRange), id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: gridColumns) { old, new in
                    refitWidths(from: old, to: new)
                }

                Picker("Rows", selection: rowsBinding) {
                    ForEach(rowChoices, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(rowChoices.count < 2)

                Defaults.Toggle(key: .notchPanelCards) {
                    Text("Show panels on cards")
                }
            } header: {
                Text("Panels in the opened notch")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drag a panel next to another to put them in one row, or onto the top or bottom edge of a row to give it a row of its own. Drag the handle between two panels to resize them, down to one column. Drag a panel to the tray to hide it.")
                    Text("Rows spreads the panels over that many rows, and the notch grows taller to fit them. A row holds one panel per column at most.")
                    if flaggedPanels.contains(.claude) {
                        Label(
                            "Claude stays out of the notch until Claude Code integration is switched on under Claude.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .symbolRenderingMode(.multicolor)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("Edit as a list", isExpanded: $showsList) {
                    ForEach(Array(panels.enumerated()), id: \.element.id) { index, panel in
                        HStack(spacing: 10) {
                            ReorderButtons(
                                canMoveUp: index > 0,
                                canMoveDown: index < panels.count - 1,
                                moveUp: { move(from: index, to: index - 1) },
                                moveDown: { move(from: index, to: index + 1) }
                            )

                            Image(systemName: panel.systemImage)
                                .frame(width: 20)
                                .foregroundStyle(panel.isEnabled ? Color.effectiveAccent : .secondary)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(panel.title)
                                Text(panel.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Picker("", selection: spanBinding(for: panel)) {
                                ForEach(spanChoices(for: panel), id: \.self) { span in
                                    Text(span == 1 ? "1 col" : "\(span) cols").tag(span)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 88)
                            .disabled(!panel.isEnabled)

                            Toggle("", isOn: binding(for: panel))
                                .labelsHidden()
                                .toggleStyle(.switch)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } footer: {
                Text("The same settings without dragging. The mirror also needs a camera and the mirror button in the notch header.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var panels: [NotchPanel] {
        NotchPanelLayout.orderedPanels
    }

    private var enabledPanels: [NotchPanel] {
        panels.filter(\.isEnabled)
    }

    /// The enabled panels as the rows the editor shows.
    private var editorRows: LayoutEditorRows {
        let shown = enabledPanels
        return LayoutEditorRows(
            visible: shown,
            spans: Dictionary(uniqueKeysWithValues: shown.map { ($0, $0.span) }),
            columns: gridColumns
        )
    }

    /// Rows the opened notch makes room for; see `NotchPanelLayout.rowCount`.
    private var rowCount: Int {
        NotchPanelLayout.rowCount
    }

    private var heightRange: ClosedRange<CGFloat> {
        OpenNotchSizeLimits.currentHeightRange
    }

    /// The height the notch opens at: the chosen one, or what the rows need
    /// if that is more.
    private var effectiveHeight: CGFloat {
        openHeight.clamped(to: heightRange)
    }

    private var heightBinding: Binding<CGFloat> {
        Binding(
            get: { effectiveHeight },
            set: { openHeight = $0.clamped(to: heightRange) }
        )
    }

    /// Row counts the current panels can be arranged in, and always the
    /// current one so the picker never shows a blank.
    private var rowChoices: [Int] {
        let rows = editorRows
        guard !rows.isEmpty else { return [1] }
        let upper = min(OpenNotchSizeLimits.maximumRows, rows.mostRows)
        var choices = rows.fewestRows <= upper ? Array(rows.fewestRows...upper) : []
        if !choices.contains(rows.rows.count) { choices.append(rows.rows.count) }
        return choices.sorted()
    }

    private var rowsBinding: Binding<Int> {
        Binding(
            get: { max(1, editorRows.rows.count) },
            set: { setRowCount($0) }
        )
    }

    /// Spreads the panels over `target` rows. A row count visited before,
    /// with the same panels in the same order, gets back the arrangement it
    /// had. Panels dragged into a new order since then are a newer wish than
    /// the remembered rows, so those are spread afresh.
    private func setRowCount(_ target: Int) {
        let current = editorRows
        guard !current.isEmpty, target != current.rows.count else { return }
        rememberedRows[current.rows.count] = current

        let next: LayoutEditorRows
        if let remembered = rememberedRows[target],
           remembered.columns == current.columns,
           remembered.order == current.order {
            next = remembered
        } else {
            next = current.withRowCount(target)
        }
        applyLayout(visible: next.order, spans: next.spans)
    }

    /// Placed in the layout but held back by another setting.
    private var flaggedPanels: Set<NotchPanel> {
        showClaude && !claudeIntegration ? [.claude] : []
    }

    /// Widths the list offers: up to the grid's columns, and always the
    /// panel's current one so the picker never shows a blank.
    private func spanChoices(for panel: NotchPanel) -> [Int] {
        let upper = min(gridColumns, NotchGrid.spanRange.upperBound)
        var choices = Array(NotchGrid.spanRange.lowerBound...max(NotchGrid.spanRange.lowerBound, upper))
        if !choices.contains(panel.span) { choices.append(panel.span) }
        return choices
    }

    /// Writes back what the editor arranged: which panels show, in what order,
    /// and any widths that changed. Only touches keys whose value differs, so
    /// a drag that ends where it began writes nothing.
    private func applyLayout(visible: [NotchPanel], spans: [NotchPanel: Int]) {
        let order = visible + panels.filter { !visible.contains($0) }
        if order != panelOrder { NotchPanelLayout.setOrder(order) }

        for panel in NotchPanel.allCases {
            let shown = visible.contains(panel)
            if panel.isEnabled != shown { panel.isEnabled = shown }
        }

        guard !spans.isEmpty else { return }
        var stored = panelSpans
        for (panel, span) in spans {
            stored[panel.rawValue] = span.clamped(to: NotchGrid.spanRange)
        }
        if stored != panelSpans { panelSpans = stored }
    }

    /// Carries the panel widths over to a new column count. Rows stay
    /// together and keep their proportions; a column count visited before,
    /// with the same panels, gets back exactly what it had.
    private func refitWidths(from old: Int, to new: Int) {
        let shown = enabledPanels
        guard old != new, !shown.isEmpty else { return }

        let current = shown.map(\.span)
        rememberedWidths[old] = RememberedWidths(panels: shown, spans: current)

        let next: [Int]
        if let remembered = rememberedWidths[new], remembered.panels == shown {
            next = remembered.spans
        } else {
            next = NotchGrid.refit(spans: current, from: old, to: new)
        }

        var stored = panelSpans
        for (panel, span) in zip(shown, next) {
            stored[panel.rawValue] = span.clamped(to: NotchGrid.spanRange)
        }
        if stored != panelSpans { panelSpans = stored }
    }

    private func binding(for panel: NotchPanel) -> Binding<Bool> {
        Binding(
            get: { panel.isEnabled },
            set: { panel.isEnabled = $0 }
        )
    }

    private func spanBinding(for panel: NotchPanel) -> Binding<Int> {
        Binding(
            get: { panel.span },
            set: { newSpan in
                // Setting one panel's width rebalances the others so the row
                // still fills the grid, rather than silently leaving a gap or
                // pushing a panel onto a second row.
                let enabled = enabledPanels
                guard let index = enabled.firstIndex(of: panel),
                      let balanced = NotchGrid.rebalance(
                          spans: enabled.map(\.span),
                          fixed: index,
                          to: newSpan,
                          columns: gridColumns
                      )
                else {
                    panel.span = newSpan
                    return
                }
                for (panel, span) in zip(enabled, balanced) {
                    panel.span = span
                }
            }
        )
    }

    private func move(from: Int, to: Int) {
        var order = panels
        guard order.indices.contains(from), order.indices.contains(to) else { return }
        order.swapAt(from, to)
        NotchPanelLayout.setOrder(order)
    }

    private func postSizeChange() {
        NotificationCenter.default.post(name: Notification.Name.openNotchSizeChanged, object: nil)
    }
}

/// Opens the notch so a size change can be seen straight away.
enum NotchPreviewer {
    @MainActor
    static func showNotch() {
        BoringViewCoordinator.shared.currentView = .home
        NotificationCenter.default.post(name: Notification.Name.previewOpenNotch, object: nil)
    }
}

extension Notification.Name {
    static let previewOpenNotch = Notification.Name("PreviewOpenNotch")
}
