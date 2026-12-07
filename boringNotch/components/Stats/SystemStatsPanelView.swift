//
//  SystemStatsPanelView.swift
//  boringNotch
//
//  The Mac's vital signs in the opened notch: one line each for processor,
//  graphics, memory, network and disk.
//

import Defaults
import SwiftUI

struct SystemStatsPanelView: View {
    @ObservedObject private var manager = SystemStatsManager.shared
    @Default(.systemStatsMetrics) private var chosen

    var body: some View {
        GeometryReader { geo in
            let metrics = shownMetrics
            if metrics.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    header
                    placeholder
                }
            } else {
                let plan = StatsPlan(size: geo.size, count: metrics.count)
                VStack(alignment: .leading, spacing: StatsPlan.headerGap) {
                    if plan.showsHeader { header }
                    HStack(alignment: .top, spacing: StatsPlan.columnGap) {
                        ForEach(0..<plan.columns, id: \.self) { column in
                            VStack(spacing: plan.rowSpacing) {
                                ForEach(plan.metrics(metrics, inColumn: column)) { metric in
                                    StatsRow(
                                        metric: metric,
                                        stats: manager.stats,
                                        width: plan.columnWidth,
                                        stacked: plan.stacked
                                    )
                                    .frame(height: plan.rowHeight)
                                }
                            }
                            .frame(width: plan.columnWidth)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The chosen lines in their fixed order, without the graphics line on a
    /// Mac that does not report a graphics load.
    private var shownMetrics: [SystemStatMetric] {
        SystemStatMetric.allCases.filter { metric in
            chosen.contains(metric) && (metric != .gpu || manager.reportsGPU)
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "cpu")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StatsColors.accent)
            Text("Stats")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            thermalBadge
        }
        .frame(height: StatsPlan.headerHeight)
    }

    /// Says so when the Mac is throttling itself to cool down. Quiet otherwise:
    /// the system gives no temperature, only this verdict.
    @ViewBuilder
    private var thermalBadge: some View {
        switch manager.stats.thermalState {
        case .serious, .critical:
            let critical = manager.stats.thermalState == .critical
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Image(systemName: "thermometer.high")
                    Text(critical ? "Very hot" : "Hot")
                        .lineLimit(1)
                        .fixedSize()
                }
                Image(systemName: "thermometer.high")
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(critical ? StatsColors.hot : StatsColors.warm)
            .help(critical
                  ? "The Mac is very hot and is slowing itself down"
                  : "The Mac is hot and is slowing itself down")
        default:
            EmptyView()
        }
    }

    private var placeholder: some View {
        VStack(spacing: 3) {
            Image(systemName: "cpu")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.35))
            Text("Nothing selected")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Text("Pick the stats in Settings → Stats")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Fitting the lines into the cell

/// How many lines fit, in how many columns, and how tall each is.
///
/// The panel can be one narrow column of a six-column grid or the whole width
/// of the notch, on one row or on one of three, so nothing about its size is
/// given. Lines keep a readable height and the ones that do not fit are left
/// out from the end, rather than every line being squeezed.
struct StatsPlan {
    static let headerHeight: CGFloat = 16
    static let headerGap: CGFloat = 7
    static let columnGap: CGFloat = 16
    private static let minimumRowSpacing: CGFloat = 5
    private static let maximumRowSpacing: CGFloat = 12
    /// Narrowest a line can be and still hold a label and a figure.
    private static let minimumColumnWidth: CGFloat = 78
    /// Below this there is no room for a bar between the label and the
    /// figure, so the bar goes underneath them instead.
    private static let stackedBelow: CGFloat = 108
    /// Wide enough that two columns of lines read better than one long one.
    private static let comfortableTwoColumnWidth: CGFloat = 280

    let showsHeader: Bool
    let columns: Int
    let rowsPerColumn: Int
    let rowHeight: CGFloat
    let rowSpacing: CGFloat
    let columnWidth: CGFloat
    /// Lines carry their bar underneath rather than beside the label.
    let stacked: Bool

    /// One way of laying the lines out, and how many of them it gets in.
    private struct Option {
        let columns: Int
        let showsHeader: Bool
        let rows: Int
        let shown: Int
        let stacked: Bool
        let available: CGFloat
        let columnWidth: CGFloat
    }

    init(size: CGSize, count: Int) {
        let count = max(1, count)

        func option(columns: Int, showsHeader: Bool) -> Option {
            let columnWidth = max(1, (size.width - Self.columnGap * CGFloat(columns - 1)) / CGFloat(columns))
            let stacked = columnWidth < Self.stackedBelow
            let available = showsHeader ? size.height - Self.headerHeight - Self.headerGap : size.height
            let step = Self.rowHeights(stacked: stacked).lowerBound + Self.minimumRowSpacing
            let fitting = max(0, Int((available + Self.minimumRowSpacing) / step))
            let wanted = Int((Double(count) / Double(columns)).rounded(.up))
            let rows = min(wanted, fitting)
            return Option(
                columns: columns,
                showsHeader: showsHeader,
                rows: rows,
                shown: min(count, rows * columns),
                stacked: stacked,
                available: available,
                columnWidth: columnWidth
            )
        }

        let canSplit = count > 1 && size.width >= Self.minimumColumnWidth * 2 + Self.columnGap
        let prefersSplit = canSplit && count > 2 && size.width >= Self.comfortableTwoColumnWidth

        // In order of preference. The first that shows every line wins;
        // failing that, the one that shows the most. One roomy column beats
        // two cramped ones, and the figures matter more than the title.
        var options: [Option] = []
        if prefersSplit { options.append(option(columns: 2, showsHeader: true)) }
        options.append(option(columns: 1, showsHeader: true))
        if prefersSplit { options.append(option(columns: 2, showsHeader: false)) }
        options.append(option(columns: 1, showsHeader: false))
        if canSplit, !prefersSplit {
            options.append(option(columns: 2, showsHeader: true))
            options.append(option(columns: 2, showsHeader: false))
        }

        var best = options[0]
        for candidate in options.dropFirst() where best.shown < count && candidate.shown > best.shown {
            best = candidate
        }

        let rows = max(1, best.rows)
        // Lines grow into spare height up to a point, then the gaps do, so a
        // tall cell is filled evenly rather than left empty at the bottom.
        let rowHeight = ((best.available - Self.minimumRowSpacing * CGFloat(rows - 1)) / CGFloat(rows))
            .clamped(to: Self.rowHeights(stacked: best.stacked))
        let spare = best.available - rowHeight * CGFloat(rows)
        let rowSpacing = rows > 1
            ? (spare / CGFloat(rows - 1)).clamped(to: Self.minimumRowSpacing...Self.maximumRowSpacing)
            : 0

        self.showsHeader = best.showsHeader
        self.columns = best.columns
        self.rowsPerColumn = rows
        self.rowHeight = rowHeight
        self.rowSpacing = rowSpacing
        self.columnWidth = best.columnWidth
        self.stacked = best.stacked
    }

    /// Least and most a line may be tall.
    private static func rowHeights(stacked: Bool) -> ClosedRange<CGFloat> {
        stacked ? 19...24 : 14...30
    }

    /// The lines for one column, filled top to bottom, left column first.
    func metrics(_ metrics: [SystemStatMetric], inColumn column: Int) -> [SystemStatMetric] {
        let start = column * rowsPerColumn
        guard start < metrics.count else { return [] }
        return Array(metrics[start..<min(metrics.count, start + rowsPerColumn)])
    }
}

// MARK: - One line

private struct StatsRow: View {
    let metric: SystemStatMetric
    let stats: SystemStats
    /// Width of the whole line, which decides how much it can say.
    let width: CGFloat
    /// Too narrow for a bar beside the label: it goes under the line instead.
    let stacked: Bool

    private static let labelWidth: CGFloat = 24
    private static let spacing: CGFloat = 6
    private static let figureWidth: CGFloat = 31
    /// Below this a graph is a smudge and a plain bar says more.
    private static let minimumGraphWidth: CGFloat = 46
    /// From here on there is room to spell the figure out.
    private static let detailedWidth: CGFloat = 200

    private var detailed: Bool { width >= Self.detailedWidth }

    var body: some View {
        Group {
            switch metric {
            case .cpu:
                gauge(
                    fraction: stats.cpu,
                    history: stats.cpuHistory,
                    color: StatsColors.load(stats.cpu ?? 0),
                    figure: SystemStatsFormat.percent(stats.cpu)
                )
            case .gpu:
                gauge(
                    fraction: stats.gpu,
                    history: stats.gpuHistory,
                    color: StatsColors.load(stats.gpu ?? 0),
                    figure: SystemStatsFormat.percent(stats.gpu)
                )
            case .memory:
                gauge(
                    fraction: stats.memoryTotal > 0 ? stats.memoryFraction : nil,
                    history: nil,
                    color: memoryColor,
                    figure: memoryFigure
                )
            case .disk:
                gauge(
                    fraction: stats.diskUsedFraction,
                    history: nil,
                    color: StatsColors.disk(stats.diskUsedFraction ?? 0),
                    figure: diskFigure
                )
            case .network:
                network
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .help(tooltip)
    }

    // MARK: Label, graph, figure

    private func gauge(
        fraction: Double?,
        history: [Double]?,
        color: Color,
        figure: String
    ) -> some View {
        let figureWidth = detailed ? Self.detailedFigureWidth : Self.figureWidth
        let graphWidth = width - Self.labelWidth - figureWidth - Self.spacing * 2
        let figureText = Text(figure)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(fraction == nil ? 0.4 : 0.92))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.25), value: figure)

        return Group {
            if stacked {
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        label
                        Spacer(minLength: 0)
                        figureText
                    }
                    StatsBar(fraction: fraction ?? 0, color: color, height: 3)
                }
            } else {
                HStack(spacing: Self.spacing) {
                    label
                    Group {
                        if let history, graphWidth >= Self.minimumGraphWidth {
                            StatsSparkline(values: history, ceiling: 1, color: color)
                        } else {
                            StatsBar(fraction: fraction ?? 0, color: color)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    figureText
                        .frame(width: figureWidth, alignment: .trailing)
                }
            }
        }
    }

    private static let detailedFigureWidth: CGFloat = 78

    private var label: some View {
        Text(metric.shortTitle)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .fixedSize()
            .frame(width: Self.labelWidth, alignment: .leading)
    }

    // MARK: Network

    /// Two rates instead of a share of something. On the narrowest panels the
    /// label goes: the arrows already say what the line is.
    private var network: some View {
        let showsLabel = !stacked
        let ratesWidth: CGFloat = detailed ? 150 : 76
        let graphWidth = width - Self.labelWidth - ratesWidth - Self.spacing * 2

        return HStack(spacing: Self.spacing) {
            if showsLabel { label }
            if showsLabel, graphWidth >= Self.minimumGraphWidth {
                StatsSparkline(
                    values: stats.downloadHistory,
                    // Scaled to the busiest moment on screen, but never so
                    // tightly that a trickle looks like a flood.
                    ceiling: max(250_000, stats.downloadHistory.max() ?? 0),
                    color: StatsColors.accent
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showsLabel {
                Spacer(minLength: 0)
            }
            // Both rates step down in size together when they do not fit.
            // Left to shrink on their own, "148M" would end up smaller than
            // the "12M" beside it.
            ViewThatFits(in: .horizontal) {
                ForEach([11, 10, 9, 8] as [CGFloat], id: \.self) { size in
                    rates(size: size, spread: !showsLabel)
                }
            }
            .frame(width: showsLabel ? ratesWidth : nil, alignment: .trailing)
            .frame(maxWidth: showsLabel ? nil : .infinity)
        }
    }

    /// Download and upload side by side. `spread` pushes them to the two
    /// edges, for a line that has nothing else on it.
    private func rates(size: CGFloat, spread: Bool) -> some View {
        HStack(spacing: detailed ? 14 : 6) {
            rate(stats.download, symbol: "arrow.down", color: StatsColors.accent, size: size)
            if spread { Spacer(minLength: 4) }
            rate(stats.upload, symbol: "arrow.up", color: StatsColors.upload, size: size)
        }
    }

    private func rate(_ value: Double?, symbol: String, color: Color, size: CGFloat) -> some View {
        let text = detailed ? SystemStatsFormat.rate(value) : SystemStatsFormat.compactRate(value)
        return HStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.68, weight: .heavy))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(value == nil ? 0.4 : 0.92))
                .lineLimit(1)
                .fixedSize()
        }
    }

    // MARK: Wording

    private var memoryColor: Color {
        switch stats.memoryPressure {
        case .normal: return StatsColors.accent
        case .warning: return StatsColors.warm
        case .critical: return StatsColors.hot
        }
    }

    private var memoryFigure: String {
        guard stats.memoryTotal > 0 else { return "–" }
        guard detailed else { return SystemStatsFormat.percent(stats.memoryFraction) }
        return "\(SystemStatsFormat.memoryGigabytes(stats.memoryUsed)) / \(SystemStatsFormat.memoryGigabytes(stats.memoryTotal)) GB"
    }

    private var diskFigure: String {
        guard let free = stats.diskFree, let used = stats.diskUsedFraction else { return "–" }
        return detailed ? "\(SystemStatsFormat.diskSpace(free)) free" : SystemStatsFormat.percent(used)
    }

    private var tooltip: String {
        switch metric {
        case .cpu:
            let cores = ProcessInfo.processInfo.activeProcessorCount
            return "Processor: \(SystemStatsFormat.percent(stats.cpu)) of \(cores) cores in use"
        case .gpu:
            return "Graphics: \(SystemStatsFormat.percent(stats.gpu)) in use"
        case .memory:
            guard stats.memoryTotal > 0 else { return "Memory" }
            let pressure: String
            switch stats.memoryPressure {
            case .normal: pressure = ""
            case .warning: pressure = ". Memory is getting tight"
            case .critical: pressure = ". Memory is nearly exhausted"
            }
            return "Memory: \(SystemStatsFormat.memoryGigabytes(stats.memoryUsed)) of \(SystemStatsFormat.memoryGigabytes(stats.memoryTotal)) GB in use\(pressure)"
        case .network:
            return "Network: \(SystemStatsFormat.rate(stats.download)) down, \(SystemStatsFormat.rate(stats.upload)) up"
        case .disk:
            guard let free = stats.diskFree, let total = stats.diskTotal else { return "Disk" }
            return "Disk: \(SystemStatsFormat.diskSpace(free)) free of \(SystemStatsFormat.diskSpace(total))"
        }
    }
}

// MARK: - Marks

private struct StatsBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(color)
                    // Never narrower than it is tall, so a low reading is a
                    // dot and not a sliver.
                    .frame(width: max(geo.size.height, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.5), value: fraction)
        .animation(.easeOut(duration: 0.5), value: color)
    }
}

/// The last minute or so as a filled line, newest at the right edge.
private struct StatsSparkline: View {
    let values: [Double]
    /// The value drawn at the top.
    let ceiling: Double
    let color: Color

    /// Horizontal distance between two readings.
    private static let step: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 1
            let floor = size.height - inset
            let height = max(1, size.height - inset * 2)

            // A baseline, so an idle graph is a line and not a blank.
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: floor))
            baseline.addLine(to: CGPoint(x: size.width, y: floor))
            context.stroke(baseline, with: .color(.white.opacity(0.12)), lineWidth: 1)

            let capacity = max(2, Int(size.width / Self.step) + 1)
            let shown = Array(values.suffix(capacity))
            guard shown.count > 1, ceiling > 0 else { return }

            let points: [CGPoint] = shown.enumerated().map { index, value in
                let fromRight = CGFloat(shown.count - 1 - index)
                let share = min(1, max(0, value / ceiling))
                return CGPoint(x: size.width - fromRight * Self.step, y: floor - CGFloat(share) * height)
            }

            var line = Path()
            line.addLines(points)

            var area = line
            area.addLine(to: CGPoint(x: points[points.count - 1].x, y: floor))
            area.addLine(to: CGPoint(x: points[0].x, y: floor))
            area.closeSubpath()

            context.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.38), color.opacity(0.04)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(
                line,
                with: .color(color),
                style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
            )
        }
        .animation(.easeOut(duration: 0.5), value: color)
    }
}

enum StatsColors {
    /// A calm green while all is well.
    static let accent = Color(red: 0.33, green: 0.85, blue: 0.62)
    static let upload = Color(red: 0.48, green: 0.68, blue: 1.0)
    static let warm = Color(red: 1.0, green: 0.72, blue: 0.22)
    static let hot = Color(red: 1.0, green: 0.38, blue: 0.34)

    /// Processor and graphics: busy is normal, pinned is worth a glance.
    static func load(_ fraction: Double) -> Color {
        if fraction >= 0.9 { return hot }
        if fraction >= 0.7 { return warm }
        return accent
    }

    /// A disk is fine until it is nearly full.
    static func disk(_ usedFraction: Double) -> Color {
        if usedFraction >= 0.95 { return hot }
        if usedFraction >= 0.85 { return warm }
        return accent
    }
}
