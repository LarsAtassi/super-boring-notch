//
//  TimerPanelView.swift
//  boringNotch
//
//  The timer: a panel in the opened notch to start and control it, and the
//  two small pieces the closed notch shows while it runs.
//

import Defaults
import SwiftUI

struct TimerPanelView: View {
    @ObservedObject private var timer = TimerManager.shared
    @Default(.timerDraftMinutes) private var draftMinutes

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch timer.phase {
            case .idle:
                idle
            case .running, .paused:
                // Once a second is enough for a clock that shows seconds.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    countdown(now: context.date)
                }
            case .finished:
                finished
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(NotchMetrics.layoutAnimation, value: timer.phase.kind)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "timer")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(TimerColors.accent)
            Text("Timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Spacer(minLength: 4)
            if case .paused = timer.phase {
                Text("Paused")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TimerRoundButton(symbol: "minus", help: "Shorter") { step(-1) }
                    .disabled(draftMinutes <= TimerManager.minuteRange.lowerBound)
                Text(TimerManager.text(TimeInterval(draftMinutes * 60)))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                TimerRoundButton(symbol: "plus", help: "Longer") { step(1) }
                    .disabled(draftMinutes >= TimerManager.minuteRange.upperBound)
            }

            TimerWideButton(title: "Start", symbol: "play.fill", prominent: true) {
                timer.start(minutes: draftMinutes)
            }

            // One tap for the usual lengths; the row above is for the rest.
            HStack(spacing: 4) {
                ForEach(TimerManager.quickStarts, id: \.self) { minutes in
                    TimerChip(title: "\(minutes)") {
                        draftMinutes = minutes
                        timer.start(minutes: minutes)
                    }
                    .help("Start a \(minutes)-minute timer")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Small steps for short timers, bigger ones as they get longer: nobody
    /// needs to tell 91 minutes from 92.
    private func step(_ direction: Int) {
        let size: Int
        switch draftMinutes + min(direction, 0) {
        case ..<10: size = 1
        case ..<60: size = 5
        default: size = 15
        }
        withAnimation(.snappy(duration: 0.2)) {
            draftMinutes = (draftMinutes + direction * size).clamped(to: TimerManager.minuteRange)
        }
    }

    // MARK: Running

    private func countdown(now: Date) -> some View {
        let isPaused: Bool = { if case .paused = timer.phase { return true } else { return false } }()

        return VStack(spacing: 8) {
            Text(TimerManager.text(timer.remaining(at: now)))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isPaused ? Color.white.opacity(0.55) : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.25), value: Int(timer.remaining(at: now).rounded(.up)))
                .frame(maxWidth: .infinity)

            TimerBar(fraction: timer.fractionRemaining(at: now), dimmed: isPaused)

            HStack(spacing: 6) {
                if isPaused {
                    TimerWideButton(title: "Resume", symbol: "play.fill", prominent: true) { timer.resume() }
                        .help("Resume the timer")
                } else {
                    TimerWideButton(title: "Pause", symbol: "pause.fill") { timer.pause() }
                        .help("Pause the timer")
                }
                TimerWideButton(title: "+1 min", symbol: nil, shortTitle: "+1") { timer.add(seconds: 60) }
                    .help("Add a minute")
                TimerRoundButton(symbol: "xmark", help: "Cancel the timer") { timer.cancel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Finished

    private var finished: some View {
        VStack(spacing: 8) {
            TimerRingingBell()
                .font(.system(size: 20, weight: .semibold))
            Text("Time's up")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            HStack(spacing: 6) {
                TimerWideButton(title: "Done", symbol: "checkmark", prominent: true) { timer.cancel() }
                TimerWideButton(title: "Again", symbol: "arrow.clockwise") {
                    timer.start(minutes: draftMinutes)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension TimerManager.Phase {
    /// The phase without its payload, so the layout animates on a change of
    /// state but not on every tick of the clock.
    var kind: Int {
        switch self {
        case .idle: return 0
        case .running: return 1
        case .paused: return 2
        case .finished: return 3
        }
    }
}

// MARK: - Controls

private struct TimerRoundButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(isEnabled ? 0.9 : 0.3))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(hovering && isEnabled ? 0.2 : 0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

private struct TimerWideButton: View {
    let title: String
    let symbol: String?
    /// What to show when the full title does not fit and there is no symbol
    /// to fall back to.
    var shortTitle: String? = nil
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // In a one-column panel there is no room for "Pause" next to its
            // neighbours. Shrinking the text would make three sizes of label
            // in one row, so the label drops to its symbol instead.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    if let symbol { glyph(symbol) }
                    label(title)
                }
                if let symbol {
                    glyph(symbol, size: 10)
                } else {
                    label(shortTitle ?? title)
                }
            }
            .padding(.horizontal, 6)
            .foregroundStyle(prominent ? Color.black.opacity(0.85) : .white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(
                Capsule().fill(
                    prominent
                        ? TimerColors.accent.opacity(hovering ? 1 : 0.92)
                        : Color.white.opacity(hovering ? 0.2 : 0.1)
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct TimerChip: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(hovering ? TimerColors.accent : .white.opacity(0.7))
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .background(
                    Capsule().fill(
                        hovering ? TimerColors.accent.opacity(0.18) : Color.white.opacity(0.07)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct TimerBar: View {
    let fraction: Double
    var dimmed = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(TimerColors.accent.opacity(dimmed ? 0.5 : 1))
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 5)
        .animation(.linear(duration: 1), value: fraction)
    }
}

private extension TimerWideButton {
    func glyph(_ name: String, size: CGFloat = 8.5) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .bold))
    }

    func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
    }
}

/// A bell that rocks back and forth: the timer has run out.
struct TimerRingingBell: View {
    @State private var ringing = false

    var body: some View {
        Image(systemName: "bell.fill")
            .foregroundStyle(TimerColors.accent)
            .rotationEffect(.degrees(ringing ? 14 : -14), anchor: .top)
            .animation(.easeInOut(duration: 0.18).repeatForever(autoreverses: true), value: ringing)
            .onAppear { ringing = true }
    }
}

// MARK: - Closed notch

/// The countdown beside the closed notch.
struct TimerClosedText: View {
    @ObservedObject private var timer = TimerManager.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Group {
                if timer.phase == .finished {
                    TimerRingingBell()
                        .font(.system(size: 12, weight: .semibold))
                } else {
                    let isPaused: Bool = { if case .paused = timer.phase { return true } else { return false } }()
                    Text(TimerManager.text(timer.remaining(at: context.date)))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(TimerColors.accent.opacity(isPaused ? 0.55 : 1))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A ring that empties as the time runs down, for the side of the closed
/// notch the countdown is not on.
struct TimerClosedRing: View {
    @ObservedObject private var timer = TimerManager.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let fraction = timer.phase == .finished ? 0 : timer.fractionRemaining(at: context.date)
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.4)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(TimerColors.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: fraction)
            }
            .padding(4.2)
        }
    }
}
