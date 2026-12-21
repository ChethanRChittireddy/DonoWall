import Foundation

@MainActor
final class Guest {
    private var task: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?

    func stop() {
        task?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        task = nil
    }

    func connect(_ tab: Controls) {
        guard let channel = tab.channel else { return }
        stop()
        tab.status = "Connecting…"
        task = Task { [weak self, weak tab] in
            var failures = 0
            while !Task.isCancelled, tab != nil {
                let socket = URLSession.shared.webSocketTask(with: URL(string: "wss://irc-ws.chat.twitch.tv:443")!)
                self?.socket = socket
                socket.resume()
                var connectedAt: ContinuousClock.Instant?
                // Scope the deadline and socket to a single connection attempt.
                let deadline = Task { [weak tab] in
                    try? await Task.sleep(for: .seconds(12))
                    guard !Task.isCancelled, tab?.status == "Connecting…" else { return }
                    socket.cancel(with: .goingAway, reason: nil)
                }
                let heartbeat = Task {
                    do {
                        while !Task.isCancelled {
                            try await Task.sleep(for: .seconds(45))
                            let timeout = Task {
                                try await Task.sleep(for: .seconds(15))
                                socket.cancel(with: .goingAway, reason: nil)
                            }
                            socket.sendPing { error in
                                timeout.cancel()
                                if error != nil { socket.cancel(with: .goingAway, reason: nil) }
                            }
                        }
                    } catch {
                        if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) }
                    }
                }
                defer {
                    heartbeat.cancel()
                    deadline.cancel()
                    socket.cancel(with: .goingAway, reason: nil)
                }
                do {
                    try await socket.send(.string("CAP REQ :twitch.tv/tags twitch.tv/commands"))
                    try await socket.send(.string("NICK justinfan\(Int.random(in: 10000...999999))"))
                    try await socket.send(.string("JOIN #\(channel)"))
                    while !Task.isCancelled {
                        let packet = try await socket.receive()
                        guard !Task.isCancelled, let tab else { return }
                        guard case .string(let text) = packet else { continue }
                        for line in text.components(separatedBy: "\r\n") {
                            guard !Task.isCancelled else { return }
                            if line.hasPrefix("PING ") {
                                try await socket.send(.string("PONG " + line.dropFirst(5)))
                                continue
                            }
                            if line == ":tmi.twitch.tv RECONNECT" { throw URLError(.networkConnectionLost) }
                            guard let event = parseChat(line: line, channel: channel) else { continue }
                            switch event {
                            case .joined:
                                if line.hasPrefix("@"), let tags = line.split(separator:" ",maxSplits:1).first {
                                    for pair in tags.dropFirst().split(separator:";") {
                                        if pair.hasPrefix("room-id=") {
                                            let id = String(pair.dropFirst(8))
                                            if id != tab.roomID { tab.loadCatalog(id) }
                                        } else if pair.hasPrefix("slow="), let seconds = Int(pair.dropFirst(5)) {
                                            tab.slowSeconds = max(0,seconds)
                                        }
                                    }
                                }
                                if tab.status != "Connected" {
                                    tab.status = "Connected"
                                    connectedAt = ContinuousClock.now
                                    tab.transcript?.joinedChannel()
                                }
                            case .unavailable: tab.status = "Channel unavailable"; return
                            default: tab.transcript?.enqueue(event)
                            }
                        }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if let connectedAt, connectedAt.duration(to: .now) >= .seconds(30) { failures = 0 }
                    let wait = Self.retryDelay(failures)
                    failures = min(failures + 1, 6)
                    tab?.status = "Reconnecting in \(wait)s…"
                    heartbeat.cancel()
                    deadline.cancel()
                    socket.cancel(with: .goingAway, reason: nil)
                    do { try await Task.sleep(for: .seconds(Double(wait) + Double.random(in: 0...0.5))) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    tab?.status = "Connecting…"
                }
            }
        }
    }

    static func retryDelay(_ failures: Int) -> Int {
        min(60, 1 << min(6, max(0, failures)))
    }
}
