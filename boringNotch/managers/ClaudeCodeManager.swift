// 
// ClaudeCodeManager.swift
//
// Created by L-R-A


import AppKit
import Combine
import Defaults
import Foundation
import Network

extension Defaults.Keys {
    /// Listen for Claude Code hook events on localhost. Off by default: it opens
    /// a local port. hooks must be configured in ~/.claude/settings.json
    static let claudeIntegration = Key<Bool>("claudeIntegration", default: false)
    /// Show Claude in its own tab of the opened notch, beside Home and Shelf.
    static let showClaudeTab = Key<Bool>("showClaudeTab", default: true)
    /// Also show Claude as a panel in the Home grid. Off by default: in a full
    /// row it wraps the grid onto a second row and squeezes the other panels.
    static let showClaudePanel = Key<Bool>("showClaudePanel", default: false)
    /// Ring a bell when a session starts waiting for the user.
    static let claudeInputSound = Key<Bool>("claudeInputSound", default: true)
    /// Play a sound when Claude finishes a turn.
    static let claudeFinishedSound = Key<Bool>("claudeFinishedSound", default: true)
    /// Only play the finish sound for turns that ran at least this long, in
    /// seconds. 0 plays it after every turn.
    static let claudeFinishedSoundMinSeconds = Key<Int>("claudeFinishedSoundMinSeconds", default: 0)
    /// Show a checkmark in the closed notch when Claude finishes a turn.
    static let claudeFinishedCue = Key<Bool>("claudeFinishedCue", default: true)
    /// Show the dancing crab in the closed notch while Claude works.
    static let claudeLiveActivity = Key<Bool>("claudeLiveActivity", default: true)
    /// Keep a per-session history of the agents since the last prompt, and
    /// make sessions clickable to show it.
    static let claudeSessionHistory = Key<Bool>("claudeSessionHistory", default: true)
    /// While music plays, show the crab beside the music bars (off: music only).
    static let claudeBesideMusic = Key<Bool>("claudeBesideMusic", default: true)
}

final class ClaudeCodeManager: ObservableObject {
    static let shared = ClaudeCodeManager()

    @Published private(set) var sessions: [String: ClaudeSession] = [:]
    @Published private(set) var isListening = false
    /// Plan limits from the status line. Nil until the first one arrives.
    @Published private(set) var usage: ClaudeUsage?

    private var settingObserver: AnyCancellable?

    /// Summed cost of the open sessions, or nil when none has reported any.
    /// Only meaningful for API billing; plan users see limits instead.
    var totalSessionCost: Double? {
        let costs = sessions.values.compactMap(\.costUSD)
        return costs.isEmpty ? nil : costs.reduce(0, +)
    }

    static func formatCost(_ cost: Double) -> String {
        String(format: "$%.2f", cost)
    }

    /// Sessions blocked until the user answers: a permission prompt, a
    /// question, or Claude sitting idle at the prompt.
    var sessionsNeedingInput: Int {
        sessions.values.filter { $0.status == .waitingForInput && !$0.inputAcknowledged }.count
    }

    /// Sessions that finished a turn recently and haven't been looked at yet.
    var sessionsJustFinished: Int {
        sessions.values.filter { $0.status == .idle && $0.finishedAt != nil }.count
    }

    /// How long the "done" checkmark stays when nobody clicks it.
    private static let finishedCueDuration: TimeInterval = 120

    /// Notification types that mean Claude is blocked on the user. A fallback:
    /// PermissionRequest and PreToolUse(AskUserQuestion) already ring
    /// instantly. idle_prompt is left out on purpose: it arrives ~60 s after
    /// every finished reply, so it would ring when nothing is actually needed.
    private static let inputNotificationTypes: Set<String> = [
        "permission_prompt", "elicitation_dialog",
    ]

    /// Agents working right now across every session.
    var activeAgentCount: Int {
        sessions.values.reduce(0) { $0 + $1.activeAgentCount }
    }

    var activeSessions: [ClaudeSession] {
        sessions.values.sorted { $0.startedAt < $1.startedAt }
    }

    private let port: NWEndpoint.Port = 7777
    private var listener: NWListener?
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private init() {}

    // Lifecycle
    func start() {
        guard listener == nil else { return }

        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true  // never reachable from the network
        parameters.allowLocalEndpointReuse = true  // quick relaunch doesn't hit "address in use"

        do {
            let listener = try NWListener(using: parameters, on: port)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.isListening = true
                    print("[Claude] Claude listener ready")
                case .failed(let error):
                    print("[Claude] Claude listener failed: \(error)")
                    self?.stop()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            // Main queue: payloads are tiny, and @Published must change on main.
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            print("[Claude] Could not start Claude listener: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isListening = false
        // No more events will arrive, so anything still listed would be stale.
        sessions.removeAll()
    }

    /// Starts or stops the listener to match the setting.
    func setEnabled(_ enabled: Bool) {
        if enabled {
            start()
            // API mode needs this listener to hand Claude Code the key.
            if Defaults[.claudeAPIMode] { ClaudeAPIMode.shared.apply() }
        } else {
            // Without the listener the helper would fail every request:
            // send Claude Code back to the plan first.
            ClaudeAPIMode.shared.detach()
            stop()
        }
    }

    /// Plan limits from before switching to API billing would be stale.
    func clearUsage() {
        usage = nil
    }

    /// Follows the setting from now on. Called once at launch. Because it
    /// observes the stored value, the toggle in Settings → Claude and the panel
    /// toggle in Settings → Layout both work, whichever one is flipped.
    func activate() {
        guard settingObserver == nil else { return }
        settingObserver = Defaults.publisher(.claudeIntegration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                self?.setEnabled(change.newValue)
            }
    }

    // Routing
    /// Returns the text to send back, or nil for an empty reply.
    private func handle(_ request: HTTPRequest) -> String? {
        switch request.path {
        case "/event":
            do {
                let event = try decoder.decode(ClaudeHookEvent.self, from: request.body)
                apply(event)
                // Remember where the session runs, so the bell can take you there.
                if let origin = ClaudeTerminalOrigin(
                    bundleID: request.headers["x-claude-app"],
                    tty: request.headers["x-claude-tty"]
                ), sessions[event.sessionId] != nil, sessions[event.sessionId]?.origin != origin {
                    sessions[event.sessionId]?.origin = origin
                }
            } catch {
                print("[Claude] Bad hook payload: \(error)")
            }
            return nil
        case "/api-key":
            // Claude Code's apiKeyHelper. Refused unless API mode is on and
            // the request carries the helper's token. The key is never logged.
            return ClaudeAPIMode.shared.keyForHelper(headers: request.headers)
        case "/usage":
            do {
                let payload = try decoder.decode(ClaudeStatusLinePayload.self, from: request.body)
                applyUsage(payload)
                // Claude Code shows whatever the status line command prints,
                // and the command is just curl, so this reply is the status line.
                return statusLineText(model: payload.model?.displayName, cost: payload.cost?.totalCostUsd)
            } catch {
                print("[Claude] Bad status line payload: \(error)")
                return nil
            }
        default:
            print("[Claude] Unknown path \(request.path)")
            return nil
        }
    }

    // Events

    private func apply(_ event: ClaudeHookEvent) {
        print("[Claude] \(event.hookEventName) \(event.sessionId)")

        switch event.hookEventName {
        case "SessionStart":
            update(event) { $0.status = .idle }

        case "SessionEnd":
            sessions.removeValue(forKey: event.sessionId)

        case "UserPromptSubmit":
            update(event) { session in
                session.status = .working
                session.currentPrompt = event.prompt.map(Self.clipped)
                session.currentPromptAt = Date()
                session.finishedAt = nil
                // A new prompt starts a new turn: the history begins again.
                session.turnHistory = Self.historyEnabled ? [ClaudeAgentRecord(
                    id: "main",
                    name: "Main agent",
                    model: session.model,
                    summary: nil,
                    task: session.currentPrompt,
                    askedBy: .user,
                    startedAt: Date()
                )] : []
            }

        case "Stop":
            // The main agent finished its turn. Subagents are left alone:
            // background ones can outlive the turn and report their own stop.
            // Only a turn that was actually running counts as finished: a
            // session first seen through this Stop, or a repeat, stays quiet.
            let wasBusy = sessions[event.sessionId].map { $0.status != .idle } ?? false
            // A session first seen mid-turn has no prompt time; when the app
            // first saw it is the best lower bound.
            let turnStart = sessions[event.sessionId].map { $0.currentPromptAt ?? $0.startedAt }
            let finishedAt = Date()
            update(event) { session in
                session.status = .idle
                session.pendingSpawns.removeAll() // calls that never started
                Self.finishRecord("main", in: &session)
                if wasBusy && Defaults[.claudeFinishedCue] { session.finishedAt = finishedAt }
            }
            if wasBusy {
                playFinishedSound(turnStart: turnStart, finishedAt: finishedAt)
                scheduleFinishedClear(event.sessionId, finishedAt: finishedAt)
            }

        case "SubagentStart":
            guard let agentId = event.agentId else { return update(event) { _ in } }
            let type = event.agentType ?? "agent"
            update(event) { session in
                let spawn = Self.takeSpawn(for: type, from: &session.pendingSpawns)
                let subagent = ClaudeSubagent(
                    type: type,
                    summary: spawn?.summary,
                    task: spawn?.task,
                    model: spawn?.model,
                    askedBy: spawn?.askedBy ?? .mainAgent
                )
                session.subagents[agentId] = subagent
                if Self.historyEnabled, session.turnHistory.count < Self.historyLimit {
                    session.turnHistory.append(ClaudeAgentRecord(
                        id: agentId,
                        name: subagent.type,
                        model: subagent.model,
                        summary: subagent.summary,
                        task: subagent.task,
                        askedBy: subagent.askedBy,
                        startedAt: subagent.startedAt
                    ))
                }
            }

        case "SubagentStop":
            guard let agentId = event.agentId else { return update(event) { _ in } }
            update(event) { session in
                session.subagents.removeValue(forKey: agentId)
                Self.finishRecord(agentId, in: &session)
            }

        case "Notification":
            // Late, but the only signal for some waits (e.g. MCP elicitation).
            guard let type = event.notificationType, Self.inputNotificationTypes.contains(type) else {
                return update(event) { _ in }
            }
            markWaiting(event)

        case "PermissionRequest":
            // Fires the moment a permission dialog appears.
            markWaiting(event)

        case "PreToolUse":
            // Claude asking you a question: instant, unlike the idle reminder.
            // The hook is matched to AskUserQuestion, but check anyway.
            if event.toolName == "AskUserQuestion" {
                markWaiting(event)
            } else if event.toolName == "Agent" || event.toolName == "Task" {
                // A subagent is about to start: note what it was asked, and by
                // whom. agent_id is set when the call comes from a subagent.
                update(event) { session in
                    let askedBy: ClaudeAsker
                    if let caller = event.agentId {
                        askedBy = .subagent(type: session.subagents[caller]?.type ?? event.agentType ?? "subagent")
                    } else {
                        askedBy = .mainAgent
                    }
                    session.pendingSpawns.append(ClaudePendingSpawn(
                        subagentType: event.toolInput?.subagentType,
                        summary: event.toolInput?.description,
                        task: event.toolInput?.prompt.map(Self.clipped),
                        model: event.toolInput?.model,
                        askedBy: askedBy
                    ))
                }
            } else {
                update(event) { _ in }
            }

        case "PostToolUse", "PostToolUseFailure":
            // A tool finished, so whatever permission it waited on was answered.
            update(event) { session in
                if session.status == .waitingForInput { session.status = .working }
            }

        default:
            // A session that began before the app launched never sent
            // SessionStart. Create it from whatever event arrives first.
            update(event) { _ in }
        }
    }

    private static var historyEnabled: Bool { Defaults[.claudeSessionHistory] }

    /// Called when history is switched off: nothing recorded should linger.
    func clearHistory() {
        for id in sessions.keys where sessions[id]?.turnHistory.isEmpty == false {
            sessions[id]?.turnHistory.removeAll()
        }
    }

    /// Plenty for one turn; keeps a runaway agent loop from growing forever.
    private static let historyLimit = 100

    private static func finishRecord(_ id: String, in session: inout ClaudeSession) {
        if let index = session.turnHistory.lastIndex(where: { $0.id == id && $0.endedAt == nil }) {
            session.turnHistory[index].endedAt = Date()
        }
    }

    /// Prompts can be long; the notch only ever shows a few lines.
    private static func clipped(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 600 ? String(trimmed.prefix(600)) + "…" : trimmed
    }

    /// The pending Agent call this subagent came from: the first with the same
    /// type, or one that named no type (the default general-purpose agent).
    private static func takeSpawn(for type: String, from pending: inout [ClaudePendingSpawn]) -> ClaudePendingSpawn? {
        let index = pending.firstIndex { $0.subagentType == type }
            ?? pending.firstIndex { $0.subagentType == nil && type == "general-purpose" }
        guard let index else { return nil }
        return pending.remove(at: index)
    }

    /// Everyone working right now: each session's main agent while it answers
    /// a prompt, then its subagents, oldest first.
    var activeAgents: [ClaudeAgentInfo] {
        sessions.values.sorted { $0.startedAt < $1.startedAt }.flatMap { session -> [ClaudeAgentInfo] in
            var agents: [ClaudeAgentInfo] = []
            if session.status == .working {
                agents.append(ClaudeAgentInfo(
                    id: session.id,
                    sessionID: session.id,
                    projectName: session.projectName,
                    name: "Main agent",
                    model: session.model,
                    summary: nil,
                    task: session.currentPrompt,
                    askedBy: .user,
                    startedAt: session.currentPromptAt ?? session.lastActivity
                ))
            }
            agents += session.subagents
                .sorted { $0.value.startedAt < $1.value.startedAt }
                .map { id, subagent in
                    ClaudeAgentInfo(
                        id: id,
                        sessionID: session.id,
                        projectName: session.projectName,
                        name: subagent.type,
                        model: subagent.model,
                        summary: subagent.summary,
                        task: subagent.task,
                        askedBy: subagent.askedBy,
                        startedAt: subagent.startedAt
                    )
                }
            return agents
        }
    }

    /// Brings forward the terminal of the session that has waited longest,
    /// and stops its bell: the click means you've seen it.
    func focusSessionNeedingInput() {
        let waiting = sessions.values
            .filter { $0.status == .waitingForInput && !$0.inputAcknowledged }
            .sorted { $0.lastActivity < $1.lastActivity }
        // Prefer one we know how to reach; dismiss it either way.
        guard let session = waiting.first(where: { $0.origin != nil }) ?? waiting.first else { return }
        sessions[session.id]?.inputAcknowledged = true
        if let origin = session.origin {
            ClaudeWindowFocus.focus(origin)
        }
    }

    private func markWaiting(_ event: ClaudeHookEvent) {
        let wasWaiting = sessions[event.sessionId]?.status == .waitingForInput
        update(event) { session in
            session.status = .waitingForInput
            session.finishedAt = nil
            // A new wait rings again; a reminder for one you dismissed doesn't.
            if !wasWaiting { session.inputAcknowledged = false }
        }
        // Once per wait, not again for every reminder while still waiting.
        if !wasWaiting { ringBell() }
    }

    private func ringBell() {
        guard Defaults[.claudeInputSound] else { return }
        NSSound(named: "Glass")?.play()
    }

    /// A different sound from the bell, so you can tell "done" from "needs you".
    /// Skipped for turns shorter than the set minimum: a quick answer you
    /// were watching anyway needs no sound.
    private func playFinishedSound(turnStart: Date?, finishedAt: Date) {
        guard Defaults[.claudeFinishedSound] else { return }
        let minimum = TimeInterval(Defaults[.claudeFinishedSoundMinSeconds])
        if minimum > 0 {
            guard let turnStart, finishedAt.timeIntervalSince(turnStart) >= minimum else { return }
        }
        NSSound(named: "Pop")?.play()
    }

    /// Takes the checkmark down after a while, unless a newer finish replaced it.
    private func scheduleFinishedClear(_ sessionID: String, finishedAt: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishedCueDuration) { [weak self] in
            guard let self, self.sessions[sessionID]?.finishedAt == finishedAt else { return }
            self.sessions[sessionID]?.finishedAt = nil
        }
    }

    /// Brings forward the terminal of the session that finished most recently,
    /// and takes its checkmark down.
    func focusFinishedSession() {
        let finished = sessions.values
            .filter { $0.status == .idle && $0.finishedAt != nil }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
        guard let session = finished.first(where: { $0.origin != nil }) ?? finished.first else { return }
        sessions[session.id]?.finishedAt = nil
        if let origin = session.origin {
            ClaudeWindowFocus.focus(origin)
        }
    }

    /// Called when the checkmark is switched off: none should linger.
    func clearFinished() {
        for id in sessions.keys where sessions[id]?.finishedAt != nil {
            sessions[id]?.finishedAt = nil
        }
    }

    // Usage

    private func applyUsage(_ payload: ClaudeStatusLinePayload) {
        // Only sessions the hooks already know about: a status line arriving
        // just after SessionEnd must not bring the session back.
        if let id = payload.sessionId, sessions[id] != nil {
            if let cost = payload.cost?.totalCostUsd, sessions[id]?.costUSD != cost {
                sessions[id]?.costUSD = cost
            }
            if let model = payload.model?.displayName, sessions[id]?.model != model {
                sessions[id]?.model = model
            }
            // The main agent's record may predate the first status line.
            if let model = payload.model?.displayName,
               let index = sessions[id]?.turnHistory.firstIndex(where: { $0.id == "main" && $0.model == nil }) {
                sessions[id]?.turnHistory[index].model = model
            }
        }

        // Under API billing plan limits don't apply. Sessions started before
        // the switch still report them, so ignore them rather than let them
        // bring the limits view back.
        if ClaudeAPIMode.shared.isBillingAPI {
            if usage != nil { usage = nil }
            return
        }

        // Plan limits belong to the account, so any session's status line is
        // current. API-key users get none: keep what's shown instead of blanking it.
        guard let limits = payload.rateLimits else { return }

        var next = usage ?? ClaudeUsage()
        // Each window can be missing on its own; keep the last known value then.
        if let window = ClaudeLimitWindow(limits.fiveHour) { next.fiveHour = window }
        if let window = ClaudeLimitWindow(limits.sevenDay) { next.sevenDay = window }

        // The status line re-runs every few seconds; only redraw on a change.
        if next != usage { usage = next }
    }

    /// e.g. "Opus · 5h 23% · 7d 41%". Uses the stored usage rather than this
    /// payload alone, so a window missing from one update still shows.
    private func statusLineText(model: String?, cost: Double?) -> String {
        let now = Date()
        var parts: [String] = []
        if let model { parts.append(model) }
        // API billing (or no plan limits at all): the cost is what matters.
        if ClaudeAPIMode.shared.isBillingAPI, let cost {
            parts.append(Self.formatCost(cost))
            return parts.joined(separator: " · ")
        }
        if usage == nil, let cost, cost > 0 {
            parts.append(Self.formatCost(cost))
        }
        if let window = usage?.fiveHour {
            parts.append("5h \(Int(window.percentage(at: now).rounded()))%")
        }
        if let window = usage?.sevenDay {
            parts.append("7d \(Int(window.percentage(at: now).rounded()))%")
        }
        return parts.joined(separator: " · ")
    }

    /// Creates the session if needed, stamps activity, then applies `change`.
    private func update(_ event: ClaudeHookEvent, _ change: (inout ClaudeSession) -> Void) {
        var session = sessions[event.sessionId] ?? ClaudeSession(id: event.sessionId, cwd: event.cwd)
        if let cwd = event.cwd { session.cwd = cwd }
        session.lastActivity = Date()
        change(&session)
        sessions[event.sessionId] = session
    }

    // Minimal HTTP
    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }

            if let request = HTTPRequest(parsing: buffer) {
                let response = Self.httpResponse(body: self.handle(request))
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil || buffer.count > 1_000_000 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)   // body not complete yet
            }
        }
    }
}

extension ClaudeCodeManager {
    /// 200 with a plain-text body, or 204 when there is nothing to say.
    fileprivate static func httpResponse(body: String?) -> Data {
        guard let body, !body.isEmpty else {
            return Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8)
        }
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: text/plain; charset=utf-8\r\n"
            + "Content-Length: \(bytes.count)\r\n"
            + "Connection: close\r\n\r\n"
        return Data(head.utf8) + bytes
    }
}

/// Just enough HTTP/1.1 to read one POST from curl.
/// Returns nil until headers and the full body have arrived.
private struct HTTPRequest {
    let path: String
    /// Header names lowercased.
    let headers: [String: String]
    let body: Data

    init?(parsing data: Data) {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8)
        else { return nil }

        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.first?.split(separator: " ") ?? []
        guard requestLine.count >= 2 else { return nil }

        let prefix = "content-length:"
        let contentLength = lines
            .first { $0.lowercased().hasPrefix(prefix) }
            .flatMap { Int($0.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)) } ?? 0

        let bodyStart = headerEnd.upperBound
        guard data.count - bodyStart >= contentLength else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        path = String(requestLine[1])
        self.headers = headers
        body = Data(data[bodyStart ..< bodyStart + contentLength])
    }
}

/// Brings a Claude Code session's terminal to the front.
enum ClaudeWindowFocus {
    static func focus(_ origin: ClaudeTerminalOrigin) {
        guard let tty = origin.tty, let script = script(for: origin.bundleID, tty: tty) else {
            // No tab-level scripting for this app: bringing the app forward is
            // the best available (VS Code, Warp, Ghostty, ...).
            activate(origin.bundleID)
            return
        }
        Task {
            do {
                try await AppleScriptHelper.executeVoid(script)
            } catch {
                // Automation permission denied, or the tab is gone.
                print("[Claude] Could not select the terminal tab: \(error)")
                await MainActor.run { activate(origin.bundleID) }
            }
        }
    }

    private static func activate(_ bundleID: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
    }

    /// `tty` is safe to interpolate: ClaudeTerminalOrigin only accepts /dev/ttysNNN.
    private static func script(for bundleID: String, tty: String) -> String? {
        switch bundleID {
        case "com.apple.Terminal":
            return """
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return
                        end if
                    end repeat
                end repeat
                activate
            end tell
            """
        case "com.googlecode.iterm2":
            return """
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                select w
                                tell t to select
                                tell s to select
                                activate
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
                activate
            end tell
            """
        default:
            return nil
        }
    }
}
