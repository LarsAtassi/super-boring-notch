//
//  ClaudeAPIMode.swift
//  boringNotch
//
//  Switches Claude Code between the user's Claude plan and an API key, from
//  the notch's settings. The key stays in the macOS Keychain: Claude Code's
//  `apiKeyHelper` asks this app for it over localhost, so API mode only works
//  while the app runs. Quitting the app takes the helper out again, which
//  sends Claude Code back to the plan.
//

import AppKit
import Defaults
import Foundation
import Security
import UniformTypeIdentifiers

extension Defaults.Keys {
    /// Bill Claude Code to the API key instead of the Claude plan.
    static let claudeAPIMode = Key<Bool>("claudeAPIMode", default: false)
    static let claudeAPIBaseURL = Key<String>("claudeAPIBaseURL", default: ClaudeAPIMode.defaultBaseURL)
    /// Security-scoped bookmark to ~/.claude/settings.json, granted once by
    /// the user in an open panel. The sandbox allows nothing else there.
    static let claudeSettingsBookmark = Key<Data?>("claudeSettingsBookmark", default: nil)
    /// Random secret in the helper command. Stops any other local process,
    /// or a web page, from asking the listener for the key.
    static let claudeAPIHelperToken = Key<String>("claudeAPIHelperToken", default: "")
    /// The base URL this app wrote into settings.json, so turning API mode
    /// off removes only its own value, never one the user set themselves.
    static let claudeAPIWrittenBaseURL = Key<String?>("claudeAPIWrittenBaseURL", default: nil)
}

/// Used on the main thread only, like ClaudeCodeManager.
final class ClaudeAPIMode: ObservableObject {
    static let shared = ClaudeAPIMode()
    static let defaultBaseURL = "https://api.anthropic.com"

    /// The connected settings file, "~"-abbreviated, or nil.
    @Published private(set) var settingsFilePath: String?
    @Published private(set) var hasKey = false
    /// Whether the helper is in settings.json right now.
    @Published private(set) var isActive = false
    @Published private(set) var lastError: String?

    /// Claude Code bills the API key right now: show cost, not plan limits.
    var isBillingAPI: Bool { Defaults[.claudeAPIMode] && isActive }

    private init() {
        hasKey = ClaudeKeychain.exists()
        settingsFilePath = try? withSettingsFile { Self.abbreviated($0.path) }
    }

    // MARK: - Key

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if ClaudeKeychain.save(trimmed) {
            hasKey = true
            lastError = nil
        } else {
            lastError = "Couldn't save the key to the Keychain."
        }
    }

    func removeKey() {
        ClaudeKeychain.delete()
        hasKey = false
        // Nothing left to hand out: back to the plan.
        if Defaults[.claudeAPIMode] { Defaults[.claudeAPIMode] = false }
        detach()
    }

    // MARK: - Helper endpoint

    /// The key for Claude Code's apiKeyHelper, or nil to refuse. Never logged.
    func keyForHelper(headers: [String: String]) -> String? {
        guard Defaults[.claudeAPIMode], isActive else { return nil }
        // A web page could reach localhost through DNS rebinding, but then the
        // Host header would be its own name, not the loopback address.
        let host = headers["host"] ?? ""
        guard host == "127.0.0.1:7777" || host == "localhost:7777" else { return nil }
        let token = Defaults[.claudeAPIHelperToken]
        guard !token.isEmpty, let given = headers["x-notch-token"],
              Self.constantTimeEquals(given, token)
        else { return nil }
        return ClaudeKeychain.load()
    }

    private var helperCommand: String {
        "curl -s -m 2 -H 'X-Notch-Token: \(Defaults[.claudeAPIHelperToken])' http://127.0.0.1:7777/api-key"
    }

    /// Recognises our helper even after the token changed.
    private static func isOurHelper(_ value: Any?) -> Bool {
        (value as? String)?.contains("127.0.0.1:7777/api-key") == true
    }

    // MARK: - Switching Claude Code over

    /// Turns API mode on or off, from settings or the notch alike. If switching
    /// on fails (no key, no file access, ...) it stays off; `lastError` says why.
    func setEnabled(_ on: Bool) {
        Defaults[.claudeAPIMode] = on
        if on, apply() { return }
        if on { Defaults[.claudeAPIMode] = false }
        detach()
    }

    /// Puts the helper (and a custom base URL) into settings.json. Returns
    /// whether API mode is now in effect; on failure `lastError` says why.
    @discardableResult
    func apply() -> Bool {
        lastError = nil
        guard hasKey else { return fail("Save an API key first.") }
        guard let baseURL = Self.validatedBaseURL(Defaults[.claudeAPIBaseURL]) else {
            return fail("The API URL must start with https:// (or http://localhost).")
        }
        if Defaults[.claudeAPIHelperToken].isEmpty {
            Defaults[.claudeAPIHelperToken] = Self.randomToken()
        }
        let command = helperCommand
        let written = Defaults[.claudeAPIWrittenBaseURL]

        do {
            try editSettings { json in
                if let existing = json["apiKeyHelper"], !Self.isOurHelper(existing) {
                    throw APIModeError.foreignHelper
                }
                json["apiKeyHelper"] = command

                var env = json["env"] as? [String: Any] ?? [:]
                let current = env["ANTHROPIC_BASE_URL"] as? String
                if let current, current != written, current != baseURL {
                    throw APIModeError.foreignBaseURL
                }
                if baseURL == Self.defaultBaseURL {
                    if current != nil, current == written { env.removeValue(forKey: "ANTHROPIC_BASE_URL") }
                } else {
                    env["ANTHROPIC_BASE_URL"] = baseURL
                }
                Self.setEnv(env, in: &json)
            }
        } catch {
            return fail(error)
        }

        Defaults[.claudeAPIWrittenBaseURL] = baseURL == Self.defaultBaseURL ? nil : baseURL
        isActive = true
        // Plan limits stop arriving under API billing; don't keep showing old ones.
        ClaudeCodeManager.shared.clearUsage()
        return true
    }

    /// Takes the helper (and our base URL) out of settings.json again. Safe to
    /// call any time: it only writes when there is something of ours to remove.
    func detach() {
        defer { isActive = false }
        guard Defaults[.claudeSettingsBookmark] != nil else { return }
        let written = Defaults[.claudeAPIWrittenBaseURL]
        do {
            try editSettings { json in
                if Self.isOurHelper(json["apiKeyHelper"]) {
                    json.removeValue(forKey: "apiKeyHelper")
                }
                if var env = json["env"] as? [String: Any], let written,
                   env["ANTHROPIC_BASE_URL"] as? String == written {
                    env.removeValue(forKey: "ANTHROPIC_BASE_URL")
                    Self.setEnv(env, in: &json)
                }
            }
            Defaults[.claudeAPIWrittenBaseURL] = nil
        } catch {
            lastError = "Couldn't switch Claude Code back to your plan: \(Self.describe(error))"
        }
    }

    // MARK: - Settings file

    /// Asks the user to pick ~/.claude/settings.json, which grants the sandbox
    /// access to that one file (not the folder: transcripts stay private).
    func chooseSettingsFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose Claude Code's settings file, ~/.claude/settings.json, so the notch can switch it between your plan and your API key."
        panel.prompt = "Allow Access"
        panel.directoryURL = URL(fileURLWithPath: Self.realHome).appendingPathComponent(".claude")
        panel.showsHiddenFiles = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard url.lastPathComponent == "settings.json" else {
            lastError = "That isn't settings.json."
            return
        }
        do {
            Defaults[.claudeSettingsBookmark] = try url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
            )
            settingsFilePath = Self.abbreviated(url.path)
            lastError = nil
        } catch {
            lastError = "Couldn't keep access to that file: \(error.localizedDescription)"
        }
    }

    private func withSettingsFile<T>(_ body: (URL) throws -> T) throws -> T {
        guard let bookmark = Defaults[.claudeSettingsBookmark] else { throw APIModeError.notConnected }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: bookmark, options: .withSecurityScope,
            relativeTo: nil, bookmarkDataIsStale: &stale
        )
        guard url.startAccessingSecurityScopedResource() else { throw APIModeError.noAccess }
        defer { url.stopAccessingSecurityScopedResource() }
        if stale, let fresh = try? url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
        ) {
            Defaults[.claudeSettingsBookmark] = fresh
        }
        return try body(url)
    }

    /// Reads settings.json, applies `change`, and writes it back only if
    /// something actually changed. Never writes a file it couldn't parse.
    private func editSettings(_ change: (inout [String: Any]) throws -> Void) throws {
        try withSettingsFile { url in
            let data = try Data(contentsOf: url)
            var json: [String: Any] = [:]
            if !data.isEmpty {
                guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw APIModeError.unreadable
                }
                json = parsed
            }
            let before = NSDictionary(dictionary: json)
            try change(&json)
            guard !before.isEqual(to: json) else { return }

            let out = try JSONSerialization.data(
                withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            // In place, not atomically: an atomic write creates a temporary file
            // next to it, and the sandbox only grants this one file.
            try out.write(to: url)
        }
    }

    /// Stores `env`, or drops the key when it's empty. Assigning an optional
    /// to an [String: Any] would store a boxed nil instead of removing it.
    private static func setEnv(_ env: [String: Any], in json: inout [String: Any]) {
        if env.isEmpty {
            json.removeValue(forKey: "env")
        } else {
            json["env"] = env
        }
    }

    // MARK: - Helpers

    private enum APIModeError: LocalizedError {
        case notConnected, noAccess, unreadable, foreignHelper, foreignBaseURL

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Choose Claude Code's settings.json first."
            case .noAccess: return "No access to settings.json any more. Choose it again."
            case .unreadable: return "settings.json isn't valid JSON, so it was left untouched."
            case .foreignHelper: return "settings.json already has its own apiKeyHelper. Remove it first."
            case .foreignBaseURL: return "settings.json already sets its own ANTHROPIC_BASE_URL. Remove it first."
            }
        }
    }

    private func fail(_ message: String) -> Bool {
        lastError = message
        isActive = false
        return false
    }

    private func fail(_ error: Error) -> Bool {
        fail(Self.describe(error))
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// https anywhere, plain http only to this Mac. Trailing slash dropped.
    static func validatedBaseURL(_ text: String) -> String? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultBaseURL }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let host = url.host, !host.isEmpty else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return trimmed
        case "http" where host == "localhost" || host == "127.0.0.1": return trimmed
        default: return nil
        }
    }

    /// The sandbox points NSHomeDirectory() into the app's container.
    private static var realHome: String {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }

    private static func abbreviated(_ path: String) -> String {
        path.hasPrefix(realHome) ? "~" + path.dropFirst(realHome.count) : path
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The API key in the login Keychain, readable only by this app.
enum ClaudeKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.superboringnotch.claude-api",
        kSecAttrAccount as String: "api-key",
    ]

    static func save(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "Super Boring Notch – Claude API key"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Without reading the secret, so it never triggers a Keychain prompt.
    static func exists() -> Bool {
        var search = query
        search[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(search as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
