//
//  TimerManager.swift
//  boringNotch
//
//  One countdown timer, started from the opened notch and shown in the closed
//  one while it runs.
//

import AppKit
import Defaults
import SwiftUI

extension Defaults.Keys {
    /// Show the timer as a panel in the Home grid.
    static let showTimerPanel = Key<Bool>("showTimerPanel", default: false)
    /// Play a sound when the timer runs out.
    static let timerSound = Key<Bool>("timerSound", default: true)
    /// What the panel's custom duration was last set to, in minutes.
    static let timerDraftMinutes = Key<Int>("timerDraftMinutes", default: 25)
}

@MainActor
final class TimerManager: ObservableObject {
    static let shared = TimerManager()

    enum Phase: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        /// Ran out and not yet dismissed.
        case finished
    }

    @Published private(set) var phase: Phase = .idle
    /// The full length of the current timer, for the progress ring.
    @Published private(set) var total: TimeInterval = 0
    /// The countdown is an hour or more and needs the wider slot in the
    /// closed notch. Published, because nothing else re-lays the closed notch
    /// out at the moment a long timer drops below the hour.
    @Published private(set) var showsHours = false

    private static let hourThreshold: TimeInterval = 3599

    static let minuteRange: ClosedRange<Int> = 1...180
    static let quickStarts: [Int] = [5, 10, 15, 30, 60]

    /// How long "time's up" stays in the closed notch if nobody dismisses it.
    private static let finishedLinger: Duration = .seconds(60)
    private static let alarmRepeats = 3

    private var task: Task<Void, Never>?

    private init() {}

    /// Running, paused or just finished: the closed notch should show it.
    var isActive: Bool { phase != .idle }

    func start(minutes: Int) {
        let seconds = TimeInterval(minutes.clamped(to: Self.minuteRange) * 60)
        total = seconds
        run(for: seconds)
    }

    func pause() {
        guard case .running(let end) = phase else { return }
        task?.cancel()
        phase = .paused(remaining: max(0, end.timeIntervalSinceNow))
    }

    func resume() {
        guard case .paused(let remaining) = phase else { return }
        run(for: remaining)
    }

    /// Adds time to a running or paused timer.
    func add(seconds: TimeInterval) {
        switch phase {
        case .running(let end):
            total += seconds
            run(for: max(0, end.timeIntervalSinceNow) + seconds)
        case .paused(let remaining):
            total += seconds
            phase = .paused(remaining: remaining + seconds)
            showsHours = remaining + seconds > Self.hourThreshold
        case .idle, .finished:
            break
        }
    }

    /// Stops the timer, or dismisses one that has run out.
    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
        showsHours = false
    }

    func remaining(at now: Date) -> TimeInterval {
        switch phase {
        case .running(let end): return max(0, end.timeIntervalSince(now))
        case .paused(let remaining): return remaining
        case .idle, .finished: return 0
        }
    }

    /// 1 when just started, 0 when out of time.
    func fractionRemaining(at now: Date) -> Double {
        guard total > 0 else { return 0 }
        return min(max(remaining(at: now) / total, 0), 1)
    }

    private func run(for seconds: TimeInterval) {
        task?.cancel()
        phase = .running(end: Date().addingTimeInterval(seconds))
        showsHours = seconds > Self.hourThreshold
        task = Task { [weak self] in
            // The continuous clock keeps counting while the Mac sleeps, so a
            // timer that ran out during sleep fires on wake instead of late.
            var left = seconds
            if left > Self.hourThreshold {
                try? await Task.sleep(for: .seconds(left - Self.hourThreshold), clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.showsHours = false
                left = Self.hourThreshold
            }
            try? await Task.sleep(for: .seconds(left), clock: .continuous)
            guard !Task.isCancelled else { return }
            await self?.finish()
        }
    }

    private func finish() async {
        phase = .finished
        showsHours = false
        for _ in 0..<Self.alarmRepeats {
            guard !Task.isCancelled, phase == .finished else { return }
            if Defaults[.timerSound] { NSSound(named: "Glass")?.play() }
            try? await Task.sleep(for: .seconds(1.6))
        }
        try? await Task.sleep(for: Self.finishedLinger)
        guard !Task.isCancelled, phase == .finished else { return }
        phase = .idle
    }

    /// "4:59", "12:34", "1:05:00".
    static func text(_ interval: TimeInterval) -> String {
        // Rounded up, so a fresh 5-minute timer reads 5:00 and the display
        // reaches 0:00 at the moment it rings rather than a second early.
        let seconds = max(0, Int(interval.rounded(.up)))
        let (h, m, s) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Width the countdown needs in the closed notch.
    var closedTextWidth: CGFloat {
        showsHours ? 50 : 36
    }
}

enum TimerColors {
    /// The orange iOS and macOS use for timers.
    static let accent = Color(red: 1.0, green: 0.62, blue: 0.04)
}
