//
//  ShortcutResultStore.swift
//  boringNotch
//
//  What the "show result" shortcut tiles last output, and the schedule that
//  keeps those results current.
//

import Combine
import Defaults
import SwiftUI

struct ShortcutResult: Equatable {
    /// The first line of the shortcut's output, or nil if it output nothing.
    var text: String?
    var updatedAt: Date
    /// The last run did not finish. `text` then still holds the last good value.
    var failed: Bool
}

@MainActor
final class ShortcutResultStore: ObservableObject {
    static let shared = ShortcutResultStore()

    @Published private(set) var results: [UUID: ShortcutResult] = [:]
    /// Tiles whose shortcut is running right now.
    @Published private(set) var running: Set<UUID> = []

    /// When each tile was last started, successful or not, so a shortcut that
    /// keeps failing is retried on its schedule rather than every tick.
    private var lastAttempt: [UUID: Date] = [:]
    /// The shortcut name each tile was last run with. A tile pointed at a
    /// different shortcut must not keep showing the old one's value.
    private var attemptName: [UUID: String] = [:]
    private var timer: Timer?
    private var itemsObserver: AnyCancellable?

    /// Longest a result is allowed to get on the tile before it is cut.
    private static let maxLength = 40

    private init() {}

    /// Called once at launch. Does nothing at all, and asks for no permission,
    /// until a tile is set to show its result.
    func activate() {
        guard timer == nil else { return }

        // Checked twice a minute; each tile then runs on its own interval.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // A tile edited in Settings picks its new schedule up straight away,
        // and results of deleted tiles are dropped.
        //
        // Debounced: the name field in Settings saves on every keystroke, and
        // a half-typed name must not be run.
        itemsObserver = Defaults.publisher(.shortcutItems)
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.prune()
                self?.refreshDue()
            }
    }

    private func refreshDue() {
        let now = Date()
        for item in Defaults[.shortcutItems] where item.showsResult && item.refreshMinutes > 0 {
            if let last = lastAttempt[item.id],
               now.timeIntervalSince(last) < TimeInterval(item.refreshMinutes * 60) - 5 {
                continue
            }
            refresh(item)
        }
    }

    private func prune() {
        let items = Defaults[.shortcutItems].filter(\.showsResult)
        // Gone, switched off, or now pointing at a different shortcut.
        let current = Set(items.filter { item in
            attemptName[item.id].map { $0 == Self.name(of: item) } ?? true
        }.map(\.id))

        let kept = results.filter { current.contains($0.key) }
        if kept != results { results = kept }
        lastAttempt = lastAttempt.filter { current.contains($0.key) }
        attemptName = attemptName.filter { current.contains($0.key) }
    }

    private static func name(of item: ShortcutItem) -> String {
        item.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs the tile's shortcut and stores what it outputs. Also what a click
    /// on a result tile does.
    func refresh(_ item: ShortcutItem) {
        let name = Self.name(of: item)
        guard !name.isEmpty, !running.contains(item.id) else { return }

        // A click can arrive before the debounced observer has noticed that
        // the tile now runs a different shortcut.
        if let previous = attemptName[item.id], previous != name {
            results[item.id] = nil
        }

        running.insert(item.id)
        lastAttempt[item.id] = Date()
        attemptName[item.id] = name

        Task {
            let outcome = await ShortcutsRunner.execute(name, timeout: ShortcutsRunner.refreshTimeout)
            running.remove(item.id)
            // Renamed or removed while it ran: this output belongs to nothing.
            guard attemptName[item.id] == name else { return }

            switch outcome {
            case .finished(let output):
                results[item.id] = ShortcutResult(
                    text: output.flatMap(Self.firstLine),
                    updatedAt: Date(),
                    failed: false
                )
            case .failed:
                // Keep showing the last good value, marked as stale.
                var result = results[item.id] ?? ShortcutResult(text: nil, updatedAt: Date(), failed: true)
                result.failed = true
                results[item.id] = result
            }
        }
    }

    /// A tile has room for a few words. The full output is not kept.
    private static func firstLine(_ output: String) -> String? {
        guard let line = output
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        return line.count > maxLength ? String(line.prefix(maxLength - 1)) + "…" : line
    }
}
