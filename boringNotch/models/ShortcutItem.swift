//
//  ShortcutItem.swift
//  boringNotch
//
//  User-configured Apple Shortcuts, surfaced as tiles in the opened notch.
//

import CoreServices
import Defaults
import OSLog
import SwiftUI

/// Preset tile colours, picked to sit in the same family as the cards in
/// Shortcuts.app rather than the raw system palette, which reads harsher on the
/// notch's black background.
enum ShortcutTint: String, Codable, CaseIterable, Identifiable, Defaults.Serializable {
    case accent
    case red, orange, yellow, lime, green, mint, teal
    case skyBlue, blue, indigo, purple, magenta, pink
    case brown, taupe, slate, gray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .accent: return .effectiveAccent
        case .red: return Color(hex: "F2645F")
        case .orange: return Color(hex: "F0894F")
        case .yellow: return Color(hex: "F2C230")
        case .lime: return Color(hex: "A8C93A")
        case .green: return Color(hex: "3BB85C")
        case .mint: return Color(hex: "38C7A8")
        case .teal: return Color(hex: "1FADA8")
        case .skyBlue: return Color(hex: "35A9E8")
        case .blue: return Color(hex: "2A87E0")
        case .indigo: return Color(hex: "5A63D6")
        case .purple: return Color(hex: "8A5CD6")
        case .magenta: return Color(hex: "B060D6")
        case .pink: return Color(hex: "EE6A8C")
        case .brown: return Color(hex: "A98262")
        case .taupe: return Color(hex: "BFAE92")
        case .slate: return Color(hex: "8C98A6")
        case .gray: return Color(hex: "8E8E93")
        }
    }

    var title: String {
        switch self {
        case .accent: return "Accent"
        case .skyBlue: return "Sky Blue"
        default: return rawValue.capitalized
        }
    }
}

/// How a tile's face is painted.
enum ShortcutTileStyle: String, Codable, CaseIterable, Identifiable, Defaults.Serializable {
    /// Shortcuts.app's look: a saturated diagonal gradient.
    case gradient
    /// Flat, fully saturated.
    case filled
    /// Translucent tinted panel — quietest against album art.
    case glass
    /// Dark face, coloured border and glyph.
    case outline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gradient: return "Gradient"
        case .filled: return "Filled"
        case .glass: return "Glass"
        case .outline: return "Outline"
        }
    }
}

struct ShortcutItem: Codable, Hashable, Identifiable, Defaults.Serializable {
    var id: UUID = UUID()
    /// Must match the shortcut's name in Shortcuts.app — this is what gets run.
    var name: String
    /// Label shown in the notch. Falls back to `name` when blank.
    var label: String = ""
    var symbol: String = "bolt.fill"
    var tint: ShortcutTint = .accent
    /// Overrides `tint` when set. Stored as "RRGGBB".
    var colorHex: String? = nil
    var style: ShortcutTileStyle = .gradient
    var showsLabel: Bool = true
    /// Show what the shortcut outputs on the tile, turning it into a small
    /// status display ("Online", "47 °C") instead of only a launcher.
    var showsResult: Bool = false
    /// Run the shortcut on its own this often to keep the result current.
    /// 0 means only when the tile is clicked.
    var refreshMinutes: Int = 0

    static let refreshChoices: [Int] = [0, 1, 5, 15, 30, 60]

    var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    var color: Color {
        if let colorHex, let custom = Color(hexOrNil: colorHex) { return custom }
        return tint.color
    }

    // Decoded leniently: items saved before these fields existed are missing the
    // keys entirely, and the synthesised initialiser would reject them outright.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "bolt.fill"
        // `try?` rather than `try` on the enums: a present-but-unrecognised value
        // (a hand-edited plist, or a tint removed in a later version) would
        // otherwise throw, and because these are stored as one array in Defaults
        // a single bad field would take every shortcut down with it. Falling back
        // to a default loses one attribute instead of the whole list.
        tint = (try? c.decodeIfPresent(ShortcutTint.self, forKey: .tint)) ?? .accent
        colorHex = (try? c.decodeIfPresent(String.self, forKey: .colorHex)) ?? nil
        style = (try? c.decodeIfPresent(ShortcutTileStyle.self, forKey: .style)) ?? .gradient
        showsLabel = (try? c.decodeIfPresent(Bool.self, forKey: .showsLabel)) ?? true
        showsResult = (try? c.decodeIfPresent(Bool.self, forKey: .showsResult)) ?? false
        refreshMinutes = max(0, (try? c.decodeIfPresent(Int.self, forKey: .refreshMinutes)) ?? 0)
    }

    init(
        id: UUID = UUID(),
        name: String,
        label: String = "",
        symbol: String = "bolt.fill",
        tint: ShortcutTint = .accent,
        colorHex: String? = nil,
        style: ShortcutTileStyle = .gradient,
        showsLabel: Bool = true,
        showsResult: Bool = false,
        refreshMinutes: Int = 0
    ) {
        self.id = id
        self.name = name
        self.label = label
        self.symbol = symbol
        self.tint = tint
        self.colorHex = colorHex
        self.style = style
        self.showsLabel = showsLabel
        self.showsResult = showsResult
        self.refreshMinutes = refreshMinutes
    }
}

// MARK: - Hex colour helpers

extension Color {
    init(hex: String) {
        self = Color(hexOrNil: hex) ?? .gray
    }

    init?(hexOrNil hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }

    /// Mixes toward black. Preserves hue and saturation, unlike lowering
    /// opacity over a dark background.
    func darkened(by amount: Double) -> Color {
        blended(with: .black, amount: amount)
    }

    /// Mixes toward white.
    func lightened(by amount: Double) -> Color {
        blended(with: .white, amount: amount)
    }

    private func blended(with other: Color, amount: Double) -> Color {
        let t = min(max(amount, 0), 1)
        guard t > 0,
              let a = NSColor(self).usingColorSpace(.sRGB),
              let b = NSColor(other).usingColorSpace(.sRGB) else { return self }
        return Color(
            .sRGB,
            red: Double(a.redComponent) * (1 - t) + Double(b.redComponent) * t,
            green: Double(a.greenComponent) * (1 - t) + Double(b.greenComponent) * t,
            blue: Double(a.blueComponent) * (1 - t) + Double(b.blueComponent) * t,
            opacity: Double(a.alphaComponent)
        )
    }

    /// "RRGGBB", or nil if the colour has no sRGB representation.
    var hexString: String? {
        guard let components = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int((components.redComponent * 255).rounded())
        let g = Int((components.greenComponent * 255).rounded())
        let b = Int((components.blueComponent * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }
}

extension Defaults.Keys {
    static let shortcutItems = Key<[ShortcutItem]>("shortcutItems", default: [])
    static let showShortcutsPanel = Key<Bool>("showShortcutsPanel", default: false)
    static let showMusicPanel = Key<Bool>("showMusicPanel", default: true)
    /// Close the notch after firing a shortcut, so it behaves like a launcher.
    static let closeNotchAfterShortcut = Key<Bool>("closeNotchAfterShortcut", default: true)
    /// Tile size in the notch's shortcut grid.
    static let shortcutTileHeight = Key<CGFloat>("shortcutTileHeight", default: 62)
}

enum ShortcutsRunner {
    private static let log = Logger(subsystem: "com.superboringnotch", category: "shortcuts")

    /// The faceless helper Apple ships for running shortcuts. Its own scripting
    /// dictionary spells out the distinction: "To run a shortcut in the
    /// background, without opening the Shortcuts app, tell 'Shortcuts Events'
    /// instead of 'Shortcuts'."
    private static let eventsBundleID = "com.apple.shortcuts.events"

    /// AppleScript error numbers that mean the shortcut never started. Only
    /// these are worth retrying through the URL scheme — re-running one that
    /// failed partway would repeat whatever it had already done.
    ///
    /// A timeout (-1712) is deliberately not here: it means the shortcut is
    /// still running, and starting it a second time would be worse than
    /// reporting nothing.
    private static let neverRanCodes: Set<Int> = [
        -600,   // helper not running and could not be launched
        -609,   // connection invalid
        -1708,  // event not handled
        -1728,  // no shortcut by that name
        -1743,  // the user declined the Automation prompt
        -10660, // launch services refused
        -10810
    ]

    /// NSAppleScript must not be used from two threads at once, and with
    /// tiles refreshing in the background two runs can now overlap. Everything
    /// that talks to Shortcuts Events goes through this one queue.
    private static let queue = DispatchQueue(label: "com.superboringnotch.shortcuts", qos: .userInitiated)

    /// How long a clicked tile waits for its shortcut before letting the next
    /// one through. The shortcut itself carries on regardless.
    static let tapTimeout = 20
    /// The same for a tile refreshing its result in the background.
    static let refreshTimeout = 30

    enum Outcome: Equatable {
        /// Ran to the end. The text is what it output, if it output any.
        case finished(output: String?)
        /// The AppleScript error number.
        case failed(code: Int)
    }

    /// Runs a shortcut without bringing Shortcuts.app to the front.
    ///
    /// The obvious route, `shortcuts://run-shortcut`, is an *open*, so
    /// LaunchServices activates the Shortcuts UI every single time and a
    /// one-tap tile becomes a detour through another app. Shortcuts Events
    /// executes the same shortcut with no window and no activation.
    ///
    /// Spawning `/usr/bin/shortcuts` remains impossible here: a child process
    /// inherits this app's sandbox and cannot reach the Shortcuts database.
    @MainActor
    static func run(_ item: ShortcutItem) {
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        Task {
            guard case .failed(let code) = await execute(name, timeout: tapTimeout) else { return }
            guard neverRanCodes.contains(code) else {
                // The shortcut ran and failed on its own terms. Running it
                // again through the URL scheme would just repeat the damage.
                log.error("shortcut \(name, privacy: .public) failed: \(code)")
                return
            }
            // Either Automation was declined or the name does not resolve. The
            // URL scheme needs no permission and shows the user an error, so
            // fall back to the old behaviour rather than failing silently.
            log.notice("falling back to the URL scheme for \(name, privacy: .public) (\(code))")
            openViaURLScheme(name)
        }
    }

    /// Runs a shortcut in the background and reports what it output.
    ///
    /// `run shortcut` does not return until the shortcut finishes, which can
    /// be many seconds, so this never blocks the caller's thread. `timeout`
    /// bounds the wait, not the shortcut: one that takes longer keeps running
    /// and its output is simply not collected.
    nonisolated static func execute(_ name: String, timeout seconds: Int? = nil) async -> Outcome {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: executeOnQueue(name, timeout: seconds))
            }
        }
    }

    private nonisolated static func executeOnQueue(_ name: String, timeout seconds: Int?) -> Outcome {
        // The name is interpolated into an AppleScript string literal, so the
        // two characters that can break out of one have to be escaped.
        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var source = "tell application id \"\(eventsBundleID)\" to run shortcut \"\(escaped)\""
        if let seconds {
            source = "with timeout of \(max(1, seconds)) seconds\n\(source)\nend timeout"
        }

        guard let script = NSAppleScript(source: source) else { return .failed(code: -1) }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            return .failed(code: (error[NSAppleScript.errorNumber] as? Int) ?? -1)
        }
        return .finished(output: text(from: result))
    }

    /// A shortcut can output text, a number, a list, or nothing at all.
    private nonisolated static func text(from descriptor: NSAppleEventDescriptor) -> String? {
        switch descriptor.descriptorType {
        case typeNull, typeType:
            // No output; `typeType` is AppleScript's "missing value".
            return nil
        case typeAEList:
            guard descriptor.numberOfItems > 0 else { return nil }
            let parts = (1...descriptor.numberOfItems).compactMap { index in
                descriptor.atIndex(index).flatMap(text(from:))
            }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        default:
            let string = descriptor.stringValue
                ?? descriptor.coerce(toDescriptorType: typeUnicodeText)?.stringValue
            let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// The original route: works everywhere and needs no permission, but always
    /// brings Shortcuts.app forward.
    @MainActor
    private static func openViaURLScheme(_ name: String) {
        guard let url = runURL(for: name) else { return }
        NSWorkspace.shared.open(url)
    }

    static func runURL(for name: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Encode the name by hand rather than via URLQueryItem. URLComponents
        // leaves "+" literal, and a receiver that treats the query as form-encoded
        // would read that as a space — so a shortcut named "Focus +1" would fail to
        // match. Escaping everything outside the unreserved set avoids the whole
        // class of problem.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            return nil
        }
        return URL(string: "shortcuts://run-shortcut?name=\(encoded)")
    }

    /// Opens Shortcuts.app so the user can look up or create a shortcut.
    @MainActor
    static func openShortcutsApp() {
        guard let url = URL(string: "shortcuts://") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The user's shortcuts by name, for the settings picker.
    ///
    /// Asks Shortcuts Events, the same helper `run` uses. `/usr/bin/shortcuts
    /// list` is not an option: a child process inherits this app's sandbox and
    /// cannot reach the Shortcuts database, so it always came back empty.
    ///
    /// Returns an empty array when Automation access was declined — callers
    /// must keep manual name entry available.
    nonisolated static func installedShortcuts() async -> [String] {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: installedShortcutsOnQueue()) }
        }
    }

    private nonisolated static func installedShortcutsOnQueue() -> [String] {
        let source = "tell application id \"\(eventsBundleID)\" to get name of every shortcut"
        guard let script = NSAppleScript(source: source) else { return [] }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? -1
            log.notice("could not list shortcuts (\(code))")
            return []
        }

        // AppleScript lists are 1-indexed. With no shortcuts at all the result
        // is an empty list, and the loop below simply does not run.
        var names: [String] = []
        if result.numberOfItems > 0 {
            for index in 1...result.numberOfItems {
                guard let name = result.atIndex(index)?.stringValue?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    !name.isEmpty else { continue }
                names.append(name)
            }
        }

        // Shortcuts allows two shortcuts with the same name; the picker keys
        // its rows by name, so collapse them.
        return Array(Set(names))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// Glyphs offered in the picker, grouped the way Shortcuts.app groups its own.
/// Any SF Symbol name can still be typed in by hand.
enum ShortcutSymbolLibrary {
    static let groups: [(name: String, symbols: [String])] = [
        ("Suggested", [
            "bolt.fill", "star.fill", "heart.fill", "flame.fill", "sparkles",
            "wand.and.stars", "checkmark.circle.fill", "play.fill", "arrow.clockwise", "power"
        ]),
        ("Apps & Web", [
            "safari.fill", "globe", "envelope.fill", "message.fill", "phone.fill",
            "video.fill", "music.note", "photo.fill", "book.fill", "newspaper.fill",
            "cart.fill", "creditcard.fill", "bag.fill", "gamecontroller.fill"
        ]),
        ("Devices", [
            "desktopcomputer", "laptopcomputer", "iphone", "ipad", "applewatch",
            "airpods", "homepod.fill", "tv.fill", "printer.fill", "externaldrive.fill",
            "server.rack", "terminal.fill", "keyboard", "display"
        ]),
        ("Home & Places", [
            "house.fill", "building.2.fill", "bed.double.fill", "sofa.fill",
            "lightbulb.fill", "lamp.desk.fill", "fan.fill", "thermometer.medium",
            "location.fill", "map.fill", "car.fill", "airplane", "tram.fill", "bicycle"
        ]),
        ("Time & Work", [
            "calendar", "clock.fill", "timer", "alarm.fill", "hourglass",
            "list.bullet", "checklist", "doc.fill", "folder.fill", "tray.fill",
            "paperclip", "chart.bar.fill", "briefcase.fill"
        ]),
        ("Media & Audio", [
            "speaker.wave.2.fill", "speaker.slash.fill", "mic.fill", "mic.slash.fill",
            "headphones", "camera.fill", "wave.3.right", "airplayaudio", "airplayvideo",
            "record.circle", "waveform"
        ]),
        ("System", [
            "wifi", "antenna.radiowaves.left.and.right", "bluetooth", "battery.100",
            "moon.fill", "sun.max.fill", "gear", "slider.horizontal.3", "lock.fill",
            "lock.open.fill", "eye.fill", "eye.slash.fill", "trash.fill", "arrow.down.circle.fill"
        ]),
        ("Health & Life", [
            "figure.walk", "figure.run", "dumbbell.fill", "drop.fill", "cup.and.saucer.fill",
            "fork.knife", "pills.fill", "bandage.fill", "leaf.fill", "pawprint.fill"
        ])
    ]

    static let all: [String] = groups.flatMap(\.symbols)

    static func search(_ query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        return all.filter { $0.contains(trimmed) }
    }
}
