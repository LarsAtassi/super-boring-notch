//
//  LayoutEditorView.swift
//  boringNotch
//
//  A miniature of the opened notch that is edited directly: drag a panel next
//  to another to share a row, to the edge of a row to give it a row of its own,
//  or to the tray to hide it. Drag the handle between two panels to resize.
//
//  The editor works in whole rows that each fill the grid exactly. Saved like
//  that, `NotchGrid.packRows` and `NotchGrid.expandSpans`, the two functions
//  the notch lays out with, give back the same rows, so what is arranged here
//  is what the notch draws.
//

import AppKit
import SwiftUI

// MARK: - Rows

/// The visible panels as the rows the notch will draw.
///
/// Every row adds up to exactly the grid's columns. That is what lets the
/// editor treat a row as a real thing: a panel dropped into a full row takes
/// columns from its new neighbours instead of spilling onto the next row.
struct LayoutEditorRows: Equatable {
    struct Item: Equatable {
        let panel: NotchPanel
        var span: Int
    }

    /// Where a panel being placed should go.
    enum Drop: Equatable {
        /// Into the row that holds `anchor`, at `index` among its panels.
        case join(anchor: NotchPanel, index: Int)
        /// Into a row of its own, above the row that holds the given panel or
        /// at the bottom when there is none.
        case newRow(before: NotchPanel?)
    }

    let columns: Int
    private(set) var rows: [[Item]]

    init(visible: [NotchPanel], spans: [NotchPanel: Int], columns: Int) {
        let columns = columns.clamped(to: NotchGrid.columnRange)
        let stored = visible.map { spans[$0] ?? $0.defaultSpan }
        self.columns = columns
        self.rows = NotchGrid.packRows(spans: stored, columns: columns).map { row in
            let filled = NotchGrid.expandSpans(row.map { stored[$0] }, columns: columns)
            return zip(row, filled).map { Item(panel: visible[$0], span: $1) }
        }
    }

    var isEmpty: Bool { rows.isEmpty }

    var order: [NotchPanel] {
        rows.flatMap { $0.map(\.panel) }
    }

    /// A span for every visible panel. Stored together with `order` these
    /// pack back into the same rows.
    var spans: [NotchPanel: Int] {
        Dictionary(rows.joined().map { ($0.panel, $0.span) }, uniquingKeysWith: { first, _ in first })
    }

    func contains(_ panel: NotchPanel) -> Bool {
        rowIndex(of: panel) != nil
    }

    func rowIndex(of panel: NotchPanel) -> Int? {
        rows.firstIndex { $0.contains { $0.panel == panel } }
    }

    /// The rows without `panel`. The panels it shared a row with divide the
    /// columns it leaves, in proportion to what they had.
    func removing(_ panel: NotchPanel) -> LayoutEditorRows {
        guard let index = rowIndex(of: panel) else { return self }
        var next = self
        var row = rows[index].filter { $0.panel != panel }
        if row.isEmpty {
            next.rows.remove(at: index)
        } else {
            let shared = NotchGrid.share(columns, inProportionTo: row.map(\.span))
            for position in row.indices { row[position].span = shared[position] }
            next.rows[index] = row
        }
        return next
    }

    /// The rows with `panel`, which must not be in them yet, put where `drop`
    /// says.
    ///
    /// Joining a row gives the newcomer an even share of it, taken a column at
    /// a time from whichever panel is widest, so nobody drops below one
    /// column. A row that ends up with the same panels as a row of `original`
    /// gets that row's widths back: dragging a panel around and bringing it
    /// home must not cost anyone their size.
    func placing(_ panel: NotchPanel, _ drop: Drop, keeping original: LayoutEditorRows) -> LayoutEditorRows {
        guard !contains(panel) else { return self }
        var next = self

        switch drop {
        case .join(let anchor, let index):
            guard let rowIndex = rowIndex(of: anchor), rows[rowIndex].count < columns else {
                return placing(panel, .newRow(before: nil), keeping: original)
            }
            var row = rows[rowIndex]
            let share = max(1, columns / (row.count + 1))
            var taken = 0
            while taken < share {
                // The widest gives; of two equally wide, the later one.
                guard let giver = row.indices.max(by: { (row[$0].span, $0) < (row[$1].span, $1) }),
                      row[giver].span > 1 else { break }
                row[giver].span -= 1
                taken += 1
            }
            row.insert(Item(panel: panel, span: max(1, taken)), at: min(max(0, index), row.count))
            next.rows[rowIndex] = row

        case .newRow(let before):
            let index = before.flatMap { rowIndex(of: $0) } ?? rows.count
            next.rows.insert([Item(panel: panel, span: columns)], at: index)
        }

        return next.keepingWidths(of: original)
    }

    /// The rows with a hidden panel brought back: beside the last row's panels
    /// while that row can still fit one more, otherwise on a new row.
    func adding(_ panel: NotchPanel) -> LayoutEditorRows {
        guard !contains(panel) else { return self }
        if let last = rows.last, last.count < columns, let anchor = last.first {
            return placing(panel, .join(anchor: anchor.panel, index: last.count), keeping: self)
        }
        return placing(panel, .newRow(before: nil), keeping: self)
    }

    /// The rows after the handle to the right of `left` is dragged to sit
    /// `boundary` columns in from the row's left edge.
    func movingBoundary(after left: NotchPanel, to boundary: Int) -> LayoutEditorRows {
        guard let rowIndex = rowIndex(of: left),
              let position = rows[rowIndex].firstIndex(where: { $0.panel == left }) else { return self }
        let moved = Self.movedBoundary(rows[rowIndex].map(\.span), after: position, to: boundary)
        var next = self
        for index in next.rows[rowIndex].indices { next.rows[rowIndex][index].span = moved[index] }
        return next
    }

    /// A row's spans after the boundary to the right of the panel at `index`
    /// moves to `boundary` columns from the left.
    ///
    /// Works like a splitter with several panes. The panel beside the handle
    /// on the growing side takes the columns; on the shrinking side the
    /// nearest panel gives first and, once it is down to one column, the next
    /// one along. The row always adds up to what it did before.
    static func movedBoundary(_ spans: [Int], after index: Int, to boundary: Int) -> [Int] {
        let left = index + 1
        guard index >= 0, left < spans.count else { return spans }
        let total = spans.reduce(0, +)
        let current = spans[..<left].reduce(0, +)
        // Everyone keeps at least a column on both sides of the handle.
        let target = min(max(boundary, left), total - (spans.count - left))

        var result = spans
        var change = target - current
        if change > 0 {
            result[left - 1] += change
            var giver = left
            while change > 0, giver < result.count {
                let taken = min(change, result[giver] - 1)
                result[giver] -= taken
                change -= taken
                giver += 1
            }
        } else if change < 0 {
            change = -change
            result[left] += change
            var giver = left - 1
            while change > 0, giver >= 0 {
                let taken = min(change, result[giver] - 1)
                result[giver] -= taken
                change -= taken
                giver -= 1
            }
        }
        return result
    }

    /// Fewest rows these panels can be put in: a row holds one panel per
    /// column at most.
    var fewestRows: Int {
        let panels = rows.reduce(0) { $0 + $1.count }
        return max(1, Int((Double(panels) / Double(columns)).rounded(.up)))
    }

    /// Most rows these panels can be spread over: one each.
    var mostRows: Int {
        max(1, rows.reduce(0) { $0 + $1.count })
    }

    /// The same panels, in the same order, in `target` rows.
    ///
    /// Going down, neighbouring rows are joined, the pair with the fewest
    /// panels first, so the rows the user built stay together as long as they
    /// can. Going up, the fullest row is split in two. Either way the new rows
    /// share the grid's columns in proportion to the widths the panels had.
    /// A count the panels cannot be put in leaves the rows as close to it as
    /// they get.
    func withRowCount(_ target: Int) -> LayoutEditorRows {
        let target = target.clamped(to: fewestRows...max(fewestRows, mostRows))
        var next = self

        while next.rows.count > target {
            let joinable = next.rows.indices.dropLast().filter {
                next.rows[$0].count + next.rows[$0 + 1].count <= columns
            }
            // Of equally small pairs, the lower one: the top row is the one
            // the eye lands on, and the one to disturb last.
            guard let upper = joinable.min(by: {
                let left = next.rows[$0].count + next.rows[$0 + 1].count
                let right = next.rows[$1].count + next.rows[$1 + 1].count
                return (left, -$0) < (right, -$1)
            }) else {
                // No two neighbours fit in one row, though the panels would
                // fit in fewer rows: deal them out again from the top.
                return dealt(into: target)
            }
            let joined = next.rows[upper] + next.rows[upper + 1]
            next.rows[upper] = Self.filling(joined, columns: columns)
            next.rows.remove(at: upper + 1)
        }

        while next.rows.count < target {
            guard let fullest = next.rows.indices.max(by: {
                (next.rows[$0].count, $0) < (next.rows[$1].count, $1)
            }), next.rows[fullest].count > 1 else { break }
            let row = next.rows[fullest]
            let kept = (row.count + 1) / 2
            next.rows[fullest] = Self.filling(Array(row[..<kept]), columns: columns)
            next.rows.insert(Self.filling(Array(row[kept...]), columns: columns), at: fullest + 1)
        }

        return next
    }

    /// Every panel in order, in `count` rows as even in length as they come.
    private func dealt(into count: Int) -> LayoutEditorRows {
        let items = rows.flatMap { $0 }
        guard count > 0, items.count <= count * columns else { return self }
        var next = self
        next.rows = []
        var start = 0
        for index in 0..<count {
            let remainingRows = count - index
            let length = Int((Double(items.count - start) / Double(remainingRows)).rounded(.up))
            guard length > 0 else { continue }
            next.rows.append(Self.filling(Array(items[start..<start + length]), columns: columns))
            start += length
        }
        return next
    }

    /// A row's panels given the whole grid between them, in proportion to
    /// the widths they came with.
    private static func filling(_ row: [Item], columns: Int) -> [Item] {
        let shared = NotchGrid.share(columns, inProportionTo: row.map(\.span))
        return zip(row, shared).map { Item(panel: $0.panel, span: $1) }
    }

    private func keepingWidths(of original: LayoutEditorRows) -> LayoutEditorRows {
        var next = self
        for rowIndex in next.rows.indices {
            let panels = Set(next.rows[rowIndex].map(\.panel))
            guard let match = original.rows.first(where: { Set($0.map(\.panel)) == panels }) else { continue }
            for position in next.rows[rowIndex].indices {
                let panel = next.rows[rowIndex][position].panel
                if let item = match.first(where: { $0.panel == panel }) {
                    next.rows[rowIndex][position].span = item.span
                }
            }
        }
        return next
    }
}

// MARK: - Geometry

/// Everything the editor draws and hit-tests, worked out from plain values.
///
/// Positions are computed here rather than left to stacks because the mouse
/// layer needs the same rectangles the drawing uses; two sources would drift.
struct LayoutEditorGeometry {
    struct Tile: Equatable {
        let panel: NotchPanel
        let frame: CGRect
        /// Columns the panel covers.
        let span: Int
        let row: Int
    }

    /// The gap between two neighbours in a row, which resizes both of them.
    struct Divider: Equatable {
        let left: NotchPanel
        let row: Int
        let line: CGRect
        let hit: CGRect
    }

    struct Chip: Equatable {
        let panel: NotchPanel
        let frame: CGRect
    }

    // The opened notch keeps these margins around its panels, in notch points.
    private static let gridSideInset: CGFloat = 31
    private static let gridTopInset: CGFloat = 44
    private static let gridBottomInset: CGFloat = 12

    static let maxCanvasHeight: CGFloat = 230
    static let trayGap: CGFloat = 10
    static let trayInset: CGFloat = 8
    static let chipHeight: CGFloat = 24
    static let chipSpacing: CGFloat = 6
    static let trayLabel = "Hidden"
    private static let dividerReach: CGFloat = 4

    let size: CGSize
    /// The black face of the notch.
    let canvas: CGRect
    /// Where the panels go inside it.
    let grid: CGRect
    let scale: CGFloat
    let columns: Int
    let columnWidth: CGFloat
    let spacing: CGFloat
    let tiles: [Tile]
    /// The band each row of panels occupies, top to bottom.
    let rowFrames: [CGRect]
    let dividers: [Divider]
    let tray: CGRect
    let trayLabelFrame: CGRect
    let chips: [Chip]

    init(
        width: CGFloat,
        notchSize: CGSize,
        rows: LayoutEditorRows,
        hidden: [NotchPanel]
    ) {
        let width = max(120, width)
        let columns = rows.columns
        let notch = CGSize(width: max(1, notchSize.width), height: max(1, notchSize.height))

        let scale = min(width / notch.width, Self.maxCanvasHeight / notch.height)
        let canvasSize = CGSize(width: notch.width * scale, height: notch.height * scale)
        let canvas = CGRect(
            x: ((width - canvasSize.width) / 2).rounded(),
            y: 0,
            width: canvasSize.width,
            height: canvasSize.height
        )
        let grid = CGRect(
            x: canvas.minX + Self.gridSideInset * scale,
            y: canvas.minY + Self.gridTopInset * scale,
            width: max(1, canvas.width - 2 * Self.gridSideInset * scale),
            height: max(1, canvas.height - (Self.gridTopInset + Self.gridBottomInset) * scale)
        )

        let spacing = max(4, NotchMetrics.panelSpacing * scale)
        let columnWidth = max(1, (grid.width - spacing * CGFloat(columns - 1)) / CGFloat(columns))

        let rows = rows.rows
        let rowHeight = rows.isEmpty
            ? grid.height
            : max(1, (grid.height - spacing * CGFloat(rows.count - 1)) / CGFloat(rows.count))

        var tiles: [Tile] = []
        var rowFrames: [CGRect] = []
        var dividers: [Divider] = []
        for (rowIndex, row) in rows.enumerated() {
            let y = grid.minY + CGFloat(rowIndex) * (rowHeight + spacing)
            rowFrames.append(CGRect(x: grid.minX, y: y, width: grid.width, height: rowHeight))
            var x = grid.minX
            for (position, item) in row.enumerated() {
                let tileWidth = columnWidth * CGFloat(item.span) + spacing * CGFloat(item.span - 1)
                tiles.append(Tile(
                    panel: item.panel,
                    frame: CGRect(x: x, y: y, width: tileWidth, height: rowHeight),
                    span: item.span,
                    row: rowIndex
                ))
                x += tileWidth
                if position < row.count - 1 {
                    let lineHeight = min(22, rowHeight * 0.45)
                    dividers.append(Divider(
                        left: item.panel,
                        row: rowIndex,
                        line: CGRect(
                            x: x + spacing / 2 - 1.5,
                            y: y + (rowHeight - lineHeight) / 2,
                            width: 3,
                            height: lineHeight
                        ),
                        hit: CGRect(
                            x: x - Self.dividerReach,
                            y: y,
                            width: spacing + 2 * Self.dividerReach,
                            height: rowHeight
                        )
                    ))
                }
                x += spacing
            }
        }

        // The tray: a label, then the hidden panels as chips, wrapping.
        let labelSize = Self.textSize(Self.trayLabel, font: Self.trayLabelFont)
        let trayTop = canvas.maxY + Self.trayGap
        let inner = CGRect(
            x: Self.trayInset,
            y: trayTop + Self.trayInset,
            width: width - 2 * Self.trayInset,
            height: Self.chipHeight
        )
        let labelFrame = CGRect(
            x: inner.minX + 4,
            y: inner.minY,
            width: labelSize.width,
            height: Self.chipHeight
        )

        var chips: [Chip] = []
        var chipX = labelFrame.maxX + 10
        var chipY = inner.minY
        for panel in hidden {
            let chipWidth = Self.chipSize(for: panel).width
            if chipX + chipWidth > inner.maxX, chipX > labelFrame.minX {
                chipX = labelFrame.minX
                chipY += Self.chipHeight + Self.chipSpacing
            }
            chips.append(Chip(
                panel: panel,
                frame: CGRect(x: chipX, y: chipY, width: chipWidth, height: Self.chipHeight)
            ))
            chipX += chipWidth + Self.chipSpacing
        }

        let tray = CGRect(
            x: 0,
            y: trayTop,
            width: width,
            height: chipY + Self.chipHeight + Self.trayInset - trayTop
        )

        self.size = CGSize(width: width, height: tray.maxY)
        self.canvas = canvas
        self.grid = grid
        self.scale = scale
        self.columns = columns
        self.columnWidth = columnWidth
        self.spacing = spacing
        self.tiles = tiles
        self.rowFrames = rowFrames
        self.dividers = dividers
        self.tray = tray
        self.trayLabelFrame = labelFrame
        self.chips = chips
    }

    func tile(_ panel: NotchPanel) -> Tile? {
        tiles.first { $0.panel == panel }
    }

    func chip(_ panel: NotchPanel) -> Chip? {
        chips.first { $0.panel == panel }
    }

    func tiles(inRow row: Int) -> [Tile] {
        tiles.filter { $0.row == row }
    }

    // MARK: Text metrics

    static let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let trayLabelFont = NSFont.systemFont(ofSize: 11, weight: .regular)

    static func textSize(_ text: String, font: NSFont) -> CGSize {
        let measured = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(measured.width), height: ceil(measured.height))
    }

    static func chipSize(for panel: NotchPanel) -> CGSize {
        // Leading pad, icon, gap, title, trailing pad.
        let title = textSize(panel.title, font: chipFont).width
        return CGSize(width: 9 + 14 + 5 + title + 11, height: chipHeight)
    }

    // MARK: Moving

    /// Where the dragged panel should go for a pointer over the notch, or nil
    /// to leave things as they are.
    ///
    /// Each row is three bands. The middle joins the row, at the place the
    /// pointer picks among the panels already there. The strips along the top
    /// and bottom open a new row above or below, which is how a panel gets a
    /// row to itself. A row that already has a panel in every column cannot
    /// take another, so its middle acts as two halves of the same.
    func drop(dragging panel: NotchPanel, at point: CGPoint) -> LayoutEditorRows.Drop? {
        guard !rowFrames.isEmpty else { return .newRow(before: nil) }

        // Gaps and margins belong to the nearest row, so there is no dead
        // strip where the drag stops responding.
        let row = rowFrames.firstIndex { point.y < $0.maxY + spacing / 2 } ?? rowFrames.count - 1
        let frame = rowFrames[row]
        let mine = tile(panel)

        func others(in row: Int) -> [Tile] {
            tiles(inRow: row).filter { $0.panel != panel }
        }
        /// A row that is nothing but the dragged panel. Asking for a new row
        /// right beside it would only describe where it already is.
        func isOwnRow(_ row: Int) -> Bool {
            rowFrames.indices.contains(row) && mine?.row == row && others(in: row).isEmpty
        }

        let neighbours = others(in: row)
        guard let first = neighbours.first else { return nil }

        enum Band { case top, middle, bottom }
        let edge = min(frame.height * Self.newRowBand, Self.newRowBandLimit)
        var band: Band = point.y < frame.minY + edge ? .top
            : point.y > frame.maxY - edge ? .bottom
            : .middle
        if band == .middle, mine?.row != row, neighbours.count >= columns {
            band = point.y < frame.midY ? .top : .bottom
        }

        switch band {
        case .top:
            return isOwnRow(row - 1) ? nil : .newRow(before: first.panel)
        case .bottom:
            if isOwnRow(row + 1) { return nil }
            let below = rowFrames.indices.contains(row + 1) ? others(in: row + 1).first?.panel : nil
            return .newRow(before: below)
        case .middle:
            // Counting the panels whose middle the pointer has passed means a
            // panel only trades places once it is past the middle of its
            // neighbour. Trading on first contact makes two panels of
            // different widths flip back and forth under a still pointer.
            let index = neighbours.filter { $0.frame.midX < point.x }.count
            return .join(anchor: first.panel, index: index)
        }
    }

    /// The share of a row's height, top and bottom, that opens a new row.
    private static let newRowBand: CGFloat = 0.28
    private static let newRowBandLimit: CGFloat = 24

    // MARK: Resizing

    /// How many columns lie left of the pointer, to the nearest whole column.
    func boundary(at pointerX: CGFloat) -> Int {
        Int(((pointerX - grid.minX + spacing / 2) / (columnWidth + spacing)).rounded())
    }
}

// MARK: - Editor

struct LayoutEditor: View {
    let notchSize: CGSize
    let columns: Int
    /// Panels shown in the notch, in order.
    let visible: [NotchPanel]
    /// Panels that are switched off.
    let hidden: [NotchPanel]
    /// Stored column counts for the visible panels.
    let spans: [NotchPanel: Int]
    /// Panels that are placed but will not appear until something else is
    /// switched on; they get a small warning mark.
    var flagged: Set<NotchPanel> = []
    /// Called once when a drag ends: the new visible order, and a span for
    /// each of those panels.
    let onChange: (_ visible: [NotchPanel], _ spans: [NotchPanel: Int]) -> Void

    private struct Press: Equatable {
        let panel: NotchPanel
        let start: CGPoint
    }

    private struct Move: Equatable {
        let panel: NotchPanel
        /// Where inside the panel it was grabbed, as a fraction of its size,
        /// so the grab point survives the panel changing size mid-drag.
        let grab: CGPoint
        /// The layout without the dragged panel. Every place the panel tries
        /// is built on this, never on the previous try, so a long wander
        /// around the notch cannot pile up rounding in the rows it crossed.
        let rest: LayoutEditorRows
        var rows: LayoutEditorRows
        var overCanvas: Bool
        var lastChange: Date
        /// The layout before the last change, and where the pointer was then.
        var previous: LayoutEditorRows?
        var changePoint: CGPoint
    }

    private struct Resize: Equatable {
        let left: NotchPanel
        let row: [NotchPanel]
        var rows: LayoutEditorRows
    }

    private enum Hover: Equatable {
        case tile(NotchPanel)
        case chip(NotchPanel)
        case divider(NotchPanel)
    }

    @State private var width: CGFloat = 440
    @State private var press: Press?
    @State private var move: Move?
    @State private var resize: Resize?
    @State private var pointer: CGPoint = .zero
    @State private var hover: Hover?

    private static let spring = NotchMetrics.layoutAnimation
    private static let dragThreshold: CGFloat = 3
    private static let reorderPause: TimeInterval = 0.12
    /// How far the pointer must travel before a change may be undone by the
    /// very next one. A new row changes every row's height, which can leave a
    /// still pointer over the band that asks for the old layout back.
    private static let bounceGuard: CGFloat = 8

    var body: some View {
        let geometry = currentGeometry

        ZStack(alignment: .topLeading) {
            canvasBackground(geometry)
            trayBackground(geometry)

            if resize != nil {
                columnGuides(geometry)
                    .transition(.opacity)
            }

            if let move, let slot = geometry.tile(move.panel) {
                placeholder(geometry)
                    .frame(width: slot.frame.width, height: slot.frame.height)
                    .position(x: slot.frame.midX, y: slot.frame.midY)
                    .animation(Self.spring, value: slot.frame)
                    .transition(.opacity)
            }

            ForEach(NotchPanel.allCases) { panel in
                token(panel, geometry)
            }

            if move == nil {
                ForEach(geometry.dividers, id: \.left) { divider in
                    dividerHandle(divider, geometry)
                }
            }

            LayoutEditorMouseLayer(
                cursors: cursors(geometry),
                onDown: mouseDown,
                onDrag: mouseDragged,
                onUp: mouseUp,
                onHover: mouseHovered,
                menu: contextMenu
            )
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, new in width = new }
            }
        }
        .animation(Self.spring, value: resize != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Notch layout editor")
        .accessibilityHint("Drag panels to arrange them. The list below does the same with the keyboard.")
    }

    // MARK: State → geometry

    private var baseRows: LayoutEditorRows {
        LayoutEditorRows(visible: visible, spans: spans, columns: columns)
    }

    private var draftRows: LayoutEditorRows {
        move?.rows ?? resize?.rows ?? baseRows
    }

    private var draftHidden: [NotchPanel] {
        guard let move else { return hidden }
        return hidden.filter { $0 != move.panel }
    }

    private var currentGeometry: LayoutEditorGeometry {
        LayoutEditorGeometry(
            width: width,
            notchSize: notchSize,
            rows: draftRows,
            hidden: draftHidden
        )
    }

    // MARK: Backgrounds

    private func canvasBackground(_ geometry: LayoutEditorGeometry) -> some View {
        let radius = max(8, 20 * geometry.scale)
        let islandWidth = min(geometry.canvas.width * 0.5, 190 * geometry.scale)
        let islandHeight = 30 * geometry.scale

        return ZStack(alignment: .top) {
            UnevenRoundedRectangle(
                topLeadingRadius: 5,
                bottomLeadingRadius: radius,
                bottomTrailingRadius: radius,
                topTrailingRadius: 5,
                style: .continuous
            )
            .fill(.black)

            // The physical notch, so it is clear which way is up.
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: islandHeight * 0.3,
                bottomTrailingRadius: islandHeight * 0.3,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(Color.white.opacity(0.07))
            .frame(width: islandWidth, height: islandHeight)

            if draftRows.isEmpty {
                Text(move == nil ? "No panels shown" : "Drop here to show")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, islandHeight)
            }
        }
        .frame(width: geometry.canvas.width, height: geometry.canvas.height)
        .position(x: geometry.canvas.midX, y: geometry.canvas.midY)
    }

    private func trayBackground(_ geometry: LayoutEditorGeometry) -> some View {
        let hiding = move.map { !$0.overCanvas } ?? false
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let hint: String? = {
            if hiding { return "Release to hide" }
            if draftHidden.isEmpty { return "Drag a panel here to hide it" }
            return nil
        }()

        return ZStack(alignment: .topLeading) {
            shape
                .fill(hiding ? Color.effectiveAccent.opacity(0.10) : Color.primary.opacity(0.04))
            shape
                .strokeBorder(
                    hiding ? Color.effectiveAccent.opacity(0.8) : Color.primary.opacity(0.10),
                    style: StrokeStyle(lineWidth: 1, dash: hiding ? [5, 4] : [])
                )

            if let hint, draftHidden.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(hiding ? AnyShapeStyle(Color.effectiveAccent) : AnyShapeStyle(.tertiary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(LayoutEditorGeometry.trayLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(
                        width: geometry.trayLabelFrame.width + 2,
                        height: geometry.trayLabelFrame.height,
                        alignment: .leading
                    )
                    .offset(
                        x: geometry.trayLabelFrame.minX - geometry.tray.minX,
                        y: geometry.trayLabelFrame.minY - geometry.tray.minY
                    )
            }
        }
        .frame(width: geometry.tray.width, height: geometry.tray.height)
        .position(x: geometry.tray.midX, y: geometry.tray.midY)
        .animation(Self.spring, value: hiding)
        .animation(Self.spring, value: geometry.tray.height)
    }

    private func columnGuides(_ geometry: LayoutEditorGeometry) -> some View {
        Path { path in
            guard geometry.columns > 1 else { return }
            for column in 1..<geometry.columns {
                let x = geometry.grid.minX
                    + CGFloat(column) * (geometry.columnWidth + geometry.spacing)
                    - geometry.spacing / 2
                path.move(to: CGPoint(x: x, y: geometry.grid.minY - 3))
                path.addLine(to: CGPoint(x: x, y: geometry.grid.maxY + 3))
            }
        }
        .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
    }

    private func placeholder(_ geometry: LayoutEditorGeometry) -> some View {
        let shape = RoundedRectangle(cornerRadius: tileRadius(geometry), style: .continuous)
        return shape
            .fill(Color.effectiveAccent.opacity(0.14))
            .overlay {
                shape.strokeBorder(
                    Color.effectiveAccent.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            }
    }

    private func tileRadius(_ geometry: LayoutEditorGeometry) -> CGFloat {
        max(5, NotchMetrics.panelRadius * geometry.scale)
    }

    // MARK: Panels

    /// One view per panel for the whole life of the editor. A panel keeps its
    /// identity whether it is a tile in the notch, a chip in the tray or in the
    /// hand, which is what lets it glide between the three.
    @ViewBuilder
    private func token(_ panel: NotchPanel, _ geometry: LayoutEditorGeometry) -> some View {
        let tile = geometry.tile(panel)
        let chip = geometry.chip(panel)
        let dragged = move?.panel == panel
        let asTile = tile != nil
        let size = tile?.frame.size
            ?? chip?.frame.size
            ?? LayoutEditorGeometry.chipSize(for: panel)
        let center: CGPoint = {
            if dragged, let move {
                return CGPoint(
                    x: pointer.x - move.grab.x * size.width + size.width / 2,
                    y: pointer.y - move.grab.y * size.height + size.height / 2
                )
            }
            if let tile { return CGPoint(x: tile.frame.midX, y: tile.frame.midY) }
            if let chip { return CGPoint(x: chip.frame.midX, y: chip.frame.midY) }
            return CGPoint(x: geometry.tray.midX, y: geometry.tray.midY)
        }()
        let hovered = hover == .tile(panel) || hover == .chip(panel)
        let resizing = resize?.row.contains(panel) ?? false

        ZStack {
            LayoutEditorTile(
                panel: panel,
                radius: tileRadius(geometry),
                highlighted: hovered || dragged,
                lifted: dragged,
                flagged: flagged.contains(panel),
                spanNote: resizing ? tile.map { $0.span == 1 ? "1 column" : "\($0.span) columns" } : nil
            )
            .frame(width: size.width, height: size.height)
            .opacity(asTile ? 1 : 0)

            // A chip cannot shrink below its label. Pinned to the slot and
            // clipped, so a faded-out chip never props a narrow tile open.
            LayoutEditorChip(panel: panel, highlighted: hovered || dragged)
                .frame(width: size.width, height: size.height)
                .clipped()
                .opacity(asTile ? 0 : 1)
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(dragged ? 1.04 : 1)
        .shadow(color: .black.opacity(dragged ? 0.35 : 0), radius: dragged ? 9 : 0, y: dragged ? 5 : 0)
        .animation(Self.spring, value: size)
        .animation(Self.spring, value: asTile)
        .animation(NotchMetrics.hoverAnimation, value: hovered)
        .animation(NotchMetrics.hoverAnimation, value: dragged)
        .position(center)
        // In the hand the panel follows the pointer exactly; everywhere else a
        // change of place is a glide.
        .animation(dragged ? nil : Self.spring, value: center)
        .zIndex(dragged ? 10 : 0)
    }

    private func dividerHandle(
        _ divider: LayoutEditorGeometry.Divider,
        _ geometry: LayoutEditorGeometry
    ) -> some View {
        let active = resize?.left == divider.left || (resize == nil && hover == .divider(divider.left))
        return Capsule(style: .continuous)
            .fill(active ? Color.effectiveAccent : Color.white.opacity(0.28))
            .frame(width: active ? 4 : 3, height: divider.line.height + (active ? 6 : 0))
            .position(x: divider.line.midX, y: divider.line.midY)
            .animation(Self.spring, value: divider.line)
            .animation(NotchMetrics.hoverAnimation, value: active)
            .opacity(resize == nil || active ? 1 : 0.35)
    }

    // MARK: Mouse

    private func cursors(_ geometry: LayoutEditorGeometry) -> [LayoutEditorCursorRect] {
        guard move == nil, resize == nil else { return [] }
        var rects: [LayoutEditorCursorRect] = []
        for tile in geometry.tiles {
            // Kept clear of the handles either side so the two cursors never
            // claim the same strip.
            rects.append(.init(rect: tile.frame.insetBy(dx: 4, dy: 0), kind: .grab))
        }
        for chip in geometry.chips {
            rects.append(.init(rect: chip.frame, kind: .grab))
        }
        for divider in geometry.dividers {
            rects.append(.init(rect: divider.hit, kind: .resize))
        }
        return rects
    }

    private func target(at point: CGPoint, in geometry: LayoutEditorGeometry) -> Hover? {
        if let divider = geometry.dividers.first(where: { $0.hit.contains(point) }) {
            return .divider(divider.left)
        }
        if let tile = geometry.tiles.first(where: { $0.frame.contains(point) }) {
            return .tile(tile.panel)
        }
        if let chip = geometry.chips.first(where: { $0.frame.contains(point) }) {
            return .chip(chip.panel)
        }
        return nil
    }

    private func mouseHovered(_ point: CGPoint?) {
        guard press == nil, move == nil, resize == nil else { return }
        let next = point.flatMap { target(at: $0, in: currentGeometry) }
        if next != hover { hover = next }
    }

    private func mouseDown(_ point: CGPoint) -> LayoutEditorCursorRect.Kind? {
        let geometry = currentGeometry
        pointer = point
        hover = nil

        switch target(at: point, in: geometry) {
        case .divider(let left):
            guard let tile = geometry.tile(left) else { return nil }
            resize = Resize(
                left: left,
                row: geometry.tiles(inRow: tile.row).map(\.panel),
                rows: baseRows
            )
            return .resize
        case .tile(let panel), .chip(let panel):
            press = Press(panel: panel, start: point)
            return .grabbing
        case nil:
            return nil
        }
    }

    private func mouseDragged(_ point: CGPoint) {
        if let pressed = press, move == nil {
            let distance = hypot(point.x - pressed.start.x, point.y - pressed.start.y)
            guard distance >= Self.dragThreshold else { return }
            beginMove(pressed)
        }

        if move != nil {
            updateMove(to: point)
        } else if resize != nil {
            updateResize(to: point)
        }
    }

    private func beginMove(_ pressed: Press) {
        let geometry = currentGeometry
        let frame = geometry.tile(pressed.panel)?.frame
            ?? geometry.chip(pressed.panel)?.frame
            ?? CGRect(origin: pressed.start, size: LayoutEditorGeometry.chipSize(for: pressed.panel))
        let grab = CGPoint(
            x: ((pressed.start.x - frame.minX) / max(1, frame.width)).clamped(to: 0...1),
            y: ((pressed.start.y - frame.minY) / max(1, frame.height)).clamped(to: 0...1)
        )
        let rows = baseRows
        move = Move(
            panel: pressed.panel,
            grab: grab,
            rest: rows.removing(pressed.panel),
            rows: rows,
            overCanvas: rows.contains(pressed.panel),
            lastChange: .distantPast,
            previous: nil,
            changePoint: pressed.start
        )
    }

    private func updateMove(to point: CGPoint) {
        guard var next = move else { return }
        pointer = point

        let geometry = currentGeometry
        let overCanvas = geometry.canvas.insetBy(dx: -6, dy: -6).contains(point)
        // A panel coming up from the tray crosses the bottom edge first, and
        // the band there asks for a new row. A short wait lets it get to
        // where it is going before the notch starts rearranging itself.
        if overCanvas, !next.overCanvas { next.lastChange = Date() }
        next.overCanvas = overCanvas

        var candidate: LayoutEditorRows?
        if !overCanvas {
            candidate = next.rest
        } else if Date().timeIntervalSince(next.lastChange) >= Self.reorderPause,
                  let drop = geometry.drop(dragging: next.panel, at: point) {
            candidate = next.rest.placing(next.panel, drop, keeping: baseRows)
        }

        if let candidate, candidate != next.rows {
            let travelled = hypot(point.x - next.changePoint.x, point.y - next.changePoint.y)
            let bouncing = candidate == next.previous
                && candidate.contains(next.panel)
                && next.rows.contains(next.panel)
                && travelled < Self.bounceGuard
            if !bouncing {
                next.previous = next.rows
                next.rows = candidate
                next.changePoint = point
                next.lastChange = Date()
            }
        }
        if next != move { move = next }
    }

    private func updateResize(to point: CGPoint) {
        guard var next = resize else { return }
        pointer = point

        let boundary = currentGeometry.boundary(at: point.x)
        next.rows = baseRows.movingBoundary(after: next.left, to: boundary)
        if next != resize { resize = next }
    }

    private func mouseUp(_ point: CGPoint) {
        defer {
            press = nil
            move = nil
            resize = nil
            mouseHovered(point)
        }

        if let move {
            commit(move.rows)
        } else if let resize {
            commit(resize.rows)
        } else if let press, hidden.contains(press.panel) {
            // A plain click on a hidden panel brings it back.
            commit(baseRows.adding(press.panel))
        }
    }

    /// Hands a finished arrangement to the owner. Every visible panel's span
    /// goes along, not only the ones that changed: the rows only pack back
    /// the same way when each of them is stored at its full width.
    private func commit(_ rows: LayoutEditorRows) {
        guard rows != baseRows else { return }
        onChange(rows.order, rows.spans)
    }

    private func contextMenu(_ point: CGPoint) -> NSMenu? {
        guard move == nil, resize == nil else { return nil }
        let menu = NSMenu()
        switch target(at: point, in: currentGeometry) {
        case .tile(let panel):
            menu.addItem(LayoutEditorMenuItem(title: "Hide \(panel.title)") {
                commit(baseRows.removing(panel))
            })
        case .chip(let panel):
            menu.addItem(LayoutEditorMenuItem(title: "Show \(panel.title)") {
                commit(baseRows.adding(panel))
            })
        case .divider, nil:
            return nil
        }
        return menu
    }
}

// MARK: - Panel looks

/// A panel as it sits in the notch: a card on black.
private struct LayoutEditorTile: View {
    let panel: NotchPanel
    let radius: CGFloat
    let highlighted: Bool
    let lifted: Bool
    let flagged: Bool
    let spanNote: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        shape
            // Opaque when lifted, so the placeholder underneath does not show
            // through the panel in the hand.
            .fill(lifted ? Color(white: 0.20) : Color.white.opacity(highlighted ? 0.14 : 0.09))
            .overlay {
                shape.strokeBorder(
                    lifted ? Color.effectiveAccent.opacity(0.9) : Color.white.opacity(highlighted ? 0.22 : 0.12),
                    lineWidth: 1
                )
            }
            .overlay {
                ViewThatFits {
                    VStack(spacing: 4) {
                        icon(size: 15)
                        title
                        note
                    }
                    .padding(4)

                    HStack(spacing: 5) {
                        icon(size: 12)
                        title
                    }
                    .padding(3)

                    icon(size: 12)
                }
            }
            .overlay(alignment: .topTrailing) {
                if flagged {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.yellow)
                        .padding(5)
                }
            }
    }

    private func icon(size: CGFloat) -> some View {
        Image(systemName: panel.systemImage)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(Color.effectiveAccent)
    }

    private var title: some View {
        Text(panel.title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.9))
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var note: some View {
        if let spanNote {
            Text(spanNote)
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.5))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A panel as it sits in the tray: switched off, waiting.
private struct LayoutEditorChip: View {
    let panel: NotchPanel
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: panel.systemImage)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(panel.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Circular on purpose. The continuous style, which is the default,
            // has no room to ease into a full half-circle here and its border
            // leaves a stray tick at each end.
            let shape = Capsule(style: .circular)
            shape.fill(Color(nsColor: .controlBackgroundColor))
            shape.fill(Color.primary.opacity(highlighted ? 0.12 : 0.06))
            shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
    }
}

// MARK: - Mouse layer

struct LayoutEditorCursorRect: Equatable {
    enum Kind: Equatable {
        case grab
        case grabbing
        case resize

        var cursor: NSCursor {
            switch self {
            case .grab: return .openHand
            case .grabbing: return .closedHand
            case .resize: return .resizeLeftRight
            }
        }
    }

    let rect: CGRect
    let kind: Kind
}

/// Mouse handling lives in AppKit rather than in SwiftUI gestures for one
/// reason: the settings window can be dragged by its background, and a SwiftUI
/// drag gesture does not stop the window from coming along. A real view that
/// answers `mouseDownCanMoveWindow` with no does.
private struct LayoutEditorMouseLayer: NSViewRepresentable {
    let cursors: [LayoutEditorCursorRect]
    let onDown: (CGPoint) -> LayoutEditorCursorRect.Kind?
    let onDrag: (CGPoint) -> Void
    let onUp: (CGPoint) -> Void
    let onHover: (CGPoint?) -> Void
    let menu: (CGPoint) -> NSMenu?

    func makeNSView(context: Context) -> LayoutEditorMouseView {
        let view = LayoutEditorMouseView()
        apply(to: view)
        return view
    }

    func updateNSView(_ view: LayoutEditorMouseView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: LayoutEditorMouseView) {
        view.onDown = onDown
        view.onDrag = onDrag
        view.onUp = onUp
        view.onHover = onHover
        view.menuProvider = menu
        view.cursors = cursors
    }
}

final class LayoutEditorMouseView: NSView {
    var onDown: (CGPoint) -> LayoutEditorCursorRect.Kind? = { _ in nil }
    var onDrag: (CGPoint) -> Void = { _ in }
    var onUp: (CGPoint) -> Void = { _ in }
    var onHover: (CGPoint?) -> Void = { _ in }
    var menuProvider: (CGPoint) -> NSMenu? = { _ in nil }

    var cursors: [LayoutEditorCursorRect] = [] {
        didSet {
            if cursors != oldValue { window?.invalidateCursorRects(for: self) }
        }
    }

    private var dragCursor: NSCursor?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        for entry in cursors {
            addCursorRect(entry.rect, cursor: entry.kind.cursor)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        tracking = area
    }

    private func location(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func mouseDown(with event: NSEvent) {
        dragCursor = onDown(location(event))?.cursor
        dragCursor?.set()
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag(location(event))
        dragCursor?.set()
    }

    override func mouseUp(with event: NSEvent) {
        onUp(location(event))
        dragCursor = nil
        window?.invalidateCursorRects(for: self)
    }

    override func mouseMoved(with event: NSEvent) {
        onHover(location(event))
    }

    override func mouseEntered(with event: NSEvent) {
        onHover(location(event))
    }

    override func mouseExited(with event: NSEvent) {
        onHover(nil)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider(location(event))
    }
}

/// A menu item that carries its own action, so a menu can be built from
/// closures without a separate target object to keep alive.
private final class LayoutEditorMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    @objc private func run() {
        handler()
    }
}
