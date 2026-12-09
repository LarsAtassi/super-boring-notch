//
//  ClipboardPanelView.swift
//  boringNotch
//
//  The last few copied texts in the opened notch. Click one to copy it again.
//

import Defaults
import SwiftUI

struct ClipboardPanelView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var clipboard = ClipboardManager.shared
    @Default(.clipboardHistory) private var historyOn
    @Default(.closeNotchAfterClipboardCopy) private var closeAfterCopy

    /// The entry just clicked, so its row can say "Copied" for a moment.
    @State private var copiedID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                    VStack(spacing: 3) {
                        ForEach(clipboard.entries) { entry in
                            ClipboardRow(
                                entry: entry,
                                justCopied: copiedID == entry.id,
                                onCopy: { copy(entry) },
                                onRemove: {
                                    withAnimation(NotchMetrics.layoutAnimation) { clipboard.remove(entry) }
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
        .onDisappear { vm.isHoveringScrollablePanel = false }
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
                    // The word where there is room for it, a bin where the
                    // panel is one column wide.
                    ViewThatFits(in: .horizontal) {
                        Text("Clear")
                            .font(.system(size: 10, weight: .medium))
                            .fixedSize()
                        Image(systemName: "trash")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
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

/// One entry on one line. The panel is small, so the row is the copied text
/// and nothing else; where and when it was copied is in the tooltip.
private struct ClipboardRow: View {
    let entry: ClipboardEntry
    let justCopied: Bool
    let onCopy: () -> Void
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 5) {
                if justCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.effectiveAccent)
                        .transition(.scale.combined(with: .opacity))
                }
                Text(justCopied ? "Copied" : entry.preview)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(justCopied ? Color.effectiveAccent : .white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if hovering && !justCopied {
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
        .help(tooltip)
        .onHover { over in
            withAnimation(NotchMetrics.hoverAnimation) { hovering = over }
        }
        .animation(NotchMetrics.hoverAnimation, value: justCopied)
    }

    /// The start of the text, then "Copied from Safari at 14:32".
    private var tooltip: String {
        let text = entry.text.count > 300 ? String(entry.text.prefix(300)) + "…" : entry.text
        let time = entry.copiedAt.formatted(date: .omitted, time: .shortened)
        let origin = entry.source.map { "Copied from \($0) at \(time)" } ?? "Copied at \(time)"
        return "\(text)\n\n\(origin)"
    }
}
