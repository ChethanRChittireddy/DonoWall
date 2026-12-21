import AppKit
import CryptoKit
import Network

// A login lives only until the first valid callback, cancellation or timeout.
@MainActor
final class TwitchLogin {
    static let scopes = "user:write:chat user:read:emotes user:read:follows"
    static let redirect = "http://localhost:53682/authorize"
    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return encode(Data((0..<32).map { _ in UInt8.random(in:0...255,using:&generator) }))
    }
    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    private let state = random()
    let verifier = random()
    private var listener: NWListener?
    private var completion: ((String?) -> Void)?
    private var connections = Set<ObjectIdentifier>()

    func authorization(client: String) -> URL {
        var url = URLComponents(string:"https://id.twitch.tv/oauth2/authorize")!
        let challenge = Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        url.queryItems = ["client_id":client,"redirect_uri":Self.redirect,"response_type":"code",
                          "scope":Self.scopes,"state":state,"code_challenge":challenge,
                          "code_challenge_method":"S256","force_verify":"true"].map { URLQueryItem(name:$0,value:$1) }
        return url.url!
    }

    enum Result: Equatable { case rejected, denied, approved(String) }
    func parse(_ input: String) -> Result {
        guard input.hasPrefix(Self.redirect + "?"), input.utf8.count <= 4096,
              let url = URLComponents(string:input), url.fragment == nil, let items = url.queryItems else { return .rejected }
        func single(_ name:String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard single("state") == state else { return .rejected }
        if single("error") != nil { return .denied }
        guard let code = single("code"), !code.isEmpty else { return .rejected }
        return .approved(code)
    }

    func start(client:String, ready:@escaping (URL) -> Void, complete:@escaping (String?) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:53682)
        let server = try NWListener(using:parameters)
        listener = server
        completion = complete
        server.stateUpdateHandler = { [weak self] status in
            Task { @MainActor in
                guard let self, self.listener != nil else { return }
                switch status {
                case .ready: ready(self.authorization(client:client))
                case .failed, .waiting: self.finish(nil)
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self] socket in
            Task { @MainActor in
                guard let self, self.listener != nil, self.connections.count < 8 else { socket.cancel(); return }
                let key = ObjectIdentifier(socket)
                self.connections.insert(key)
                socket.start(queue:.main)
                self.receive(socket,Data())
                DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak self] in
                    socket.cancel()
                    self?.connections.remove(key)
                }
            }
        }
        server.start(queue:.main)
    }

    private func receive(_ socket:NWConnection, _ previous:Data) {
        socket.receive(minimumIncompleteLength:1,maximumLength:8192-previous.count) { [weak self] piece,_,done,error in
            Task { @MainActor in
                guard let self, self.listener != nil, let piece, error == nil else { socket.cancel(); return }
                let data = previous + piece
                let text = String(decoding:data,as:UTF8.self)
                guard text.contains("\r\n\r\n") else {
                    if done || data.count >= 8192 { socket.cancel() } else { self.receive(socket,data) }
                    return
                }
                let lines = text.components(separatedBy:"\r\n")
                let parts = lines[0].split(separator:" ")
                guard parts.count == 3, parts[0] == "GET", lines.contains(where: { $0.lowercased() == "host: localhost:53682" }),
                      self.accept("http://localhost:53682" + parts[1]) else { socket.cancel(); return }
                let body = "Return to DonoWall to check your Twitch connection. You can close this tab."
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n" + body
                socket.send(content:Data(response.utf8),completion:.contentProcessed { _ in socket.cancel() })
            }
        }
    }

    func accept(_ input:String) -> Bool {
        guard completion != nil else { return false }
        switch parse(input) {
        case .rejected: return false
        case .denied: finish(nil)
        case .approved(let code): finish(code)
        }
        return true
    }

    private func finish(_ code:String?) {
        let callback = completion
        stop()
        callback?(code)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        completion = nil
    }
}
