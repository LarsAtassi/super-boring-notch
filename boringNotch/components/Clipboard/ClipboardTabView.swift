//
//  ClipboardTabView.swift
//  boringNotch
//
//  The clipboard history as its own tab: the list on the left and, where the
//  notch is wide enough, the entry under the pointer in full on the right.
//

import Defaults
import SwiftUI

struct ClipboardTabView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var clipboard = ClipboardManager.shared
    @Default(.clipboardHistory) private var historyOn
    @Default(.closeNotchAfterClipboardCopy) private var closeAfterCopy

    /// The entry just clicked, so its row can say "Copied" for a moment.
    @State private var copiedID: UUID?
    /// The row under the pointer, which is the entry the preview shows.
    @State private var hoveredID: UUID?

    /// Narrower than this and the tab is the list alone: a preview squeezed
    /// in beside it would leave neither enough room to read.
    private static let previewMinimumWidth: CGFloat = 420
    private static let previewWidthRange: ClosedRange<CGFloat> = 200...420

    /// The hovered entry, or the newest while nothing is hovered. Looked up
    /// by ID, so a row removed from under the pointer falls back as well.
    private var previewedEntry: ClipboardEntry? {
        guard historyOn else { return nil }
        return clipboard.entries.first { $0.id == hoveredID } ?? clipboard.entries.first
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let previewWidth = width >= Self.previewMinimumWidth
                ? (width * 0.4).clamped(to: Self.previewWidthRange)
                : 0
            let showsPreview = previewWidth > 0 && previewedEntry != nil
            let listWidth = showsPreview ? width - NotchMetrics.panelSpacing - previewWidth : width

            // Redraws every 30s so "2m" does not stay "2m" while the notch
            // is held open.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HStack(alignment: .top, spacing: NotchMetrics.panelSpacing) {
                    listColumn(
                        detail: ClipboardTabRow.Detail(listWidth: listWidth),
                        // The preview already says what a tooltip would.
                        showsTooltips: !showsPreview,
                        now: context.date
                    )
                    if showsPreview, let entry = previewedEntry {
                        ClipboardPreviewPane(entry: entry)
                            .frame(width: previewWidth)
                            .transition(.opacity)
                    }
                }
            }
        }
        .onDisappear { vm.isHoveringScrollablePanel = false }
    }

    private func listColumn(detail: ClipboardTabRow.Detail, showsTooltips: Bool, now: Date) -> some View {
        // The rows carry half the gap between them above and below, so the
        // first one needs that much less under the header.
        VStack(alignment: .leading, spacing: 6 - ClipboardTabRow.gap / 2) {
            header
            if !historyOn {
                placeholder(
                    symbol: "clipboard",
                    title: "History is off",
                    detail: "Turn it on in Settings → Clipboard"
                )
            } else if clipboard.entries.isEmpty {
                placeholder(
                    symbol: "clipboard",
                    title: "Nothing copied yet",
                    detail: "Copied text shows up here"
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(clipboard.entries) { entry in
                            ClipboardTabRow(
                                entry: entry,
                                justCopied: copiedID == entry.id,
                                detail: detail,
                                showsTooltip: showsTooltips,
                                now: now,
                                onCopy: { copy(entry) },
                                onRemove: {
                                    withAnimation(NotchMetrics.layoutAnimation) { clipboard.remove(entry) }
                                },
                                onHover: { over in
                                    // Moving from one row to the next can
                                    // report the new row before the old one
                                    // ends; only the row that holds the hover
                                    // may clear it.
                                    if over {
                                        hoveredID = entry.id
                                    } else if hoveredID == entry.id {
                                        hoveredID = nil
                                    }
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Scrolling the list must not be read as the swipe that
                // closes the notch.
                .onHover { vm.isHoveringScrollablePanel = $0 }
                // Removing the last entry replaces the list while the pointer
                // is still over it, and no hover-ended arrives for a view
                // that is gone.
                .onDisappear { vm.isHoveringScrollablePanel = false }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "clipboard.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.effectiveAccent)
            Text("Clipboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            if historyOn && !clipboard.entries.isEmpty {
                Button {
                    withAnimation(NotchMetrics.layoutAnimation) { clipboard.clear() }
                } label: {
                    Text("Clear all")
                        .font(.system(size: 10, weight: .medium))
                        .fixedSize()
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Forget everything in the history")
            }
        }
        // As tall as the button whether or not it is there, so the title
        // stays put when the last entry goes.
        .frame(height: 18)
    }

    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .multilineTextAlignment(.center)
    }

    private func copy(_ entry: ClipboardEntry) {
        copiedID = entry.id
        Task { @MainActor in
            // Long enough to read "Copied" before the row moves to the top or
            // the notch closes.
            try? await Task.sleep(for: .milliseconds(380))
            withAnimation(NotchMetrics.layoutAnimation) { clipboard.copy(entry) }
            copiedID = nil
            if closeAfterCopy { vm.close() }
        }
    }
}

/// One entry on one line, like the panel's row, with where and when it was
/// copied at the trailing edge when the list is wide enough for that.
private struct ClipboardTabRow: View {
    /// How much of "Safari · 2m" a row has room for.
    enum Detail {
        case none, time, sourceAndTime

        init(listWidth: CGFloat) {
            if listWidth >= 300 {
                self = .sourceAndTime
            } else if listWidth >= 200 {
                self = .time
            } else {
                self = .none
            }
        }
    }

    /// Space between two rows. Each row holds half of it above and below
    /// itself, inside its hover area, so the pointer goes straight from one
    /// row to the next and the preview does not flash the newest entry on
    /// the way.
    static let gap: CGFloat = 3

    let entry: ClipboardEntry
    let justCopied: Bool
    let detail: Detail
    let showsTooltip: Bool
    let now: Date
    let onCopy: () -> Void
    let onRemove: () -> Void
    let onHover: (Bool) -> Void

    @State private var hovering = false

    private var showsRemove: Bool { hovering && !justCopied }

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 5) {
                if justCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.effectiveAccent)
                        .transition(.scale.combined(with: .opacity))
                }
                Text(justCopied ? "Copied" : line)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(justCopied ? Color.effectiveAccent : .white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if detail != .none || showsRemove {
                    // The remove button takes the place of the details
                    // without changing the width they hold, so the text does
                    // not re-truncate under the pointer.
                    ZStack(alignment: .trailing) {
                        if detail != .none {
                            Text(detailText)
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.4))
                                .lineLimit(1)
                                .fixedSize()
                                .opacity(hovering || justCopied ? 0 : 1)
                        }
                        if showsRemove {
                            Button(action: onRemove) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .frame(width: 14, height: 14)
                                    .background(Circle().fill(Color.white.opacity(0.14)))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Remove from the history")
                            .transition(.opacity)
                        }
                    }
                }
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        justCopied
                            ? Color.effectiveAccent.opacity(0.18)
                            : Color.white.opacity(hovering ? 0.11 : 0.055)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .conditionalModifier(showsTooltip) { $0.help(tooltip) }
        .padding(.vertical, Self.gap / 2)
        .onHover { over in
            withAnimation(NotchMetrics.hoverAnimation) { hovering = over }
            onHover(over)
        }
        .animation(NotchMetrics.hoverAnimation, value: justCopied)
    }

    /// The entry's one-line preview, made from its start only: a row shows a
    /// few dozen characters, and collapsing all of a very long copy for every
    /// row on every redraw would be wasted work.
    private var line: String {
        entry.text.prefix(600).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "Safari · 2m", or the time alone.
    private var detailText: String {
        let age = ClipboardEntryText.age(of: entry, at: now)
        guard detail == .sourceAndTime, let source = entry.source, !source.isEmpty else { return age }
        // Cut by hand rather than by the layout: the details keep their own
        // width, and a long app name must not take the row from the text.
        let name = source.count > 18 ? String(source.prefix(17)) + "…" : source
        return "\(name) · \(age)"
    }

    /// The start of the text, then "Copied from Safari at 14:32".
    private var tooltip: String {
        let start = entry.text.prefix(300)
        let text = start.endIndex < entry.text.endIndex ? String(start) + "…" : entry.text
        let time = entry.copiedAt.formatted(date: .omitted, time: .shortened)
        let origin = entry.source.map { "Copied from \($0) at \(time)" } ?? "Copied at \(time)"
        return "\(text)\n\n\(origin)"
    }
}

/// The previewed entry in full, as far as the pane is tall, over a line
/// saying where and when it was copied and how long it is.
private struct ClipboardPreviewPane: View {
    let entry: ClipboardEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.system(size: 11))
                .lineSpacing(2)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.leading)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Drops the app name first, then the time, as the pane narrows.
            ViewThatFits(in: .horizontal) {
                detailLine(source.map { "\($0) · \(time) · \(length)" } ?? "\(time) · \(length)")
                detailLine("\(time) · \(length)")
                detailLine(length)
            }
            .font(.system(size: 9.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.4))
        }
        .notchPanelCard()
    }

    /// What the pane lays out: the text without the empty lines around it,
    /// which would only push the content out of a pane this short, and no
    /// more of a very long copy than a pane could ever show.
    private var text: String {
        String(entry.text.trimmingCharacters(in: .newlines).prefix(4000))
    }

    private func detailLine(_ line: String) -> some View {
        Text(line)
            .lineLimit(1)
            .fixedSize()
    }

    private var source: String? {
        entry.source.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var time: String {
        ClipboardEntryText.time(of: entry)
    }

    private var length: String {
        let count = entry.text.count
        return count == 1 ? "1 character" : "\(count.formatted()) characters"
    }
}

private enum ClipboardEntryText {
    /// "now", "2m", "3h", "2d": short enough to sit at the end of a row.
    static func age(of entry: ClipboardEntry, at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(entry.copiedAt)))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 24 * 3600 { return "\(seconds / 3600)h" }
        return "\(seconds / (24 * 3600))d"
    }

    /// "14:32", with the weekday in front once it was not today.
    static func time(of entry: ClipboardEntry) -> String {
        if Calendar.current.isDateInToday(entry.copiedAt) {
            return entry.copiedAt.formatted(date: .omitted, time: .shortened)
        }
        return entry.copiedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
