// 
// ClaudeCodeManager.swift
//
// Created by L-R-A


import Defaults
import Foundation
import Network

extension Defaults.Keys {
    /// Listen for Claude Code hook events on localhost. Off by default: it opens
    /// a local port. hooks must be configured in ~/.claude/settings.json
    static let claudeIntegration = Key<Bool>("claudeIntegration", default: false)
}

final class ClaudeCodeManager: ObservableObject {
    static let shared = ClaudeCodeManager()

    @Published private(set) var sessions: [String: ClaudeSession] = [:]
    @Published private(set) var isListening = false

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
        enabled ? start() : stop()
    }

    // Routing
    private func handle(_ request: HTTPRequest) {
        switch request.path {
        case "/event":
            do {
                apply(try decoder.decode(ClaudeHookEvent.self, from: request.body))
            } catch {
                print("[Claude] Bad hook payload: \(error)")
            }
        case "/usage":
            break // TODO: decode the status line JSON here
        default:
            print("[Claude] Unknown path \(request.path)")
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

        // case "UserPromptSubmit": update(event) { $0.status = .working }
        // case "Notification":     update(event) { $0.status = .waitingForInput }
        // case "Stop":             update(event) { $0.status = .idle }

        default:
            // A session that began before the app launched never sent
            // SessionStart. Create it from whatever event arrives first.
            update(event) { _ in }
        }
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
                self.handle(request)
                let response = Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil || buffer.count > 1_000_000 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)   // body not complete yet
            }
        }
    }
}

/// Just enough HTTP/1.1 to read one POST from curl.
/// Returns nil until headers and the full body have arrived.
private struct HTTPRequest {
    let path: String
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

        path = String(requestLine[1])
        body = Data(data[bodyStart ..< bodyStart + contentLength])
    }
}