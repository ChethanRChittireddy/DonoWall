import SwiftUI
import Security

@MainActor
final class Account: ObservableObject, Identifiable {
    let id: String
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    private let transport: Transport
    init(id: String = UUID().uuidString, transport: Transport? = nil) {
        let session = URLSession(configuration: .ephemeral)
        self.transport = transport ?? { request in
            let (data,response) = try await session.data(for:request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        self.id = id
        if let saved = UserDefaults.standard.string(forKey: "client." + id) { client = saved }
    }
    @Published private(set) var login = ""
    @Published var client = ProcessInfo.processInfo.environment["TWITCH_CLIENT_ID"] ?? (Bundle.main.object(forInfoDictionaryKey:"TwitchClientID") as? String) ?? UserDefaults.standard.string(forKey: "TwitchClientID") ?? ""
    @Published var status = ""
    @Published var code = ""
    @Published var connecting = false
    private var access = ""
    private(set) var user = ""
    private var task: Task<Void, Never>?
    private let scopes = TwitchLogin.scopes
    @Published private(set) var permissions = Set<String>()
    private var key: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.donowall.prototype.twitch",
        kSecAttrAccount as String: id
    ] }
    struct Tokens: Codable {
        let access_token: String
        let refresh_token: String
    }
    enum Failure: Error { case denied, storage, expired, rejected(String) }

    func restore() -> Bool {
        guard !client.isEmpty, login.isEmpty, !connecting else { return false }
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let tokens = try? JSONDecoder().decode(Tokens.self, from: data) else { return false }
        connecting = true
        task = Task { await establish(tokens, saved:true) }
        return true
    }

    private func store(_ tokens: Tokens) throws {
        let values = [kSecValueData as String: try JSONEncoder().encode(tokens)]
        var result = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            var attributes = key.merging(values) { _, b in b }
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            result = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw Failure.storage }
    }

    private func post(_ path: String, _ values: [String:String]) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://id.twitch.tv/oauth2/" + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics
        request.httpBody = Data(values.map { k,v in k+"="+(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator:"&").utf8)
        let (data, status) = try await transport(request)
        if status >= 500 || status == 429 { throw URLError(.resourceUnavailable) }
        try Task.checkCancellation()
        return data
    }

    @Published private(set) var browser: TwitchLogin?

    func connect() {
        client = client.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !connecting, !client.isEmpty else { return }
        let flow = TwitchLogin()
        browser = flow
        connecting = true
        status = "Approve on Twitch. DonoWall will finish signing in automatically."
        task = Task {
            try? await Task.sleep(for:.seconds(300))
            guard !Task.isCancelled else { return }
            cancel()
            status = "Sign-in expired. Try again."
        }
        do {
            try flow.start(client:client) { [weak self] url in
                if !NSWorkspace.shared.open(url) {
                    self?.cancel()
                    self?.status = "Couldn’t open the browser. Try a device code."
                }
            } complete: { [weak self, weak flow] value in
                guard let self, let flow, self.browser === flow else { return }
                guard let value else {
                    self.cancel()
                    self.status = "Sign-in didn’t finish. Try again or use a device code."
                    return
                }
                self.task?.cancel()
                self.browser = nil
                self.status = "Checking Twitch account…"
                self.task = Task {
                    do {
                        let data = try await self.post("token",["client_id":self.client,"code":value,
                            "grant_type":"authorization_code","redirect_uri":TwitchLogin.redirect,"code_verifier":flow.verifier])
                        await self.establish(try JSONDecoder().decode(Tokens.self,from:data))
                    } catch {
                        guard !Task.isCancelled else { return }
                        self.cancel()
                        self.status = "Couldn’t verify the sign-in. Try again."
                    }
                }
            }
        } catch {
            cancel()
            status = "Browser return unavailable. Try a device code."
        }
    }

    func connectDevice() {
        guard !connecting, !client.isEmpty else { return }
        connecting = true
        status = "Requesting a code…"
        task = Task {
            do {
                let data = try await post("device", ["client_id":client, "scopes":scopes])
                guard let d = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                      let uri = d["verification_uri"] as? String, let url = URL(string: uri),
                      url.scheme == "https", ["www.twitch.tv","twitch.tv","id.twitch.tv"].contains(url.host ?? ""),
                      let value = d["user_code"] as? String, let device = d["device_code"] as? String else { throw Failure.denied }
                code = value
                status = "Confirm the code on Twitch to enable sending."
                NSWorkspace.shared.open(url)
                let expiry = Date().addingTimeInterval(d["expires_in"] as? Double ?? 600)
                var interval = max(5, d["interval"] as? Int ?? 5)
                while Date() < expiry {
                    try await Task.sleep(for: .seconds(interval))
                    let reply = try await post("token", ["client_id":client, "scopes":scopes,
                        "device_code":device,"grant_type":"urn:ietf:params:oauth:grant-type:device_code"])
                    if let tokens = try? JSONDecoder().decode(Tokens.self, from: reply) {
                        code = ""
                        await establish(tokens)
                        return
                    }
                    let error = try JSONSerialization.jsonObject(with:reply) as? [String:Any]
                    let message = error?["message"] as? String ?? error?["error"] as? String
                    if message == "slow_down" { interval += 5 }
                    else if message != "authorization_pending" { throw Failure.denied }
                }
                throw Failure.expired
            } catch {
                if !Task.isCancelled { cancel(); status = "Unable to connect. Check the public client ID and try again." }
            }
        }
    }

    struct Identity {
        let name: String
        let userID: String
        let lifetime: Int
        let granted: Set<String>
    }

    func validate(_ token: String) async throws -> Identity? {
        var request = URLRequest(url: URL(string:"https://id.twitch.tv/oauth2/validate")!)
        request.setValue("OAuth " + token, forHTTPHeaderField:"Authorization")
        let (data, status) = try await transport(request)
        try Task.checkCancellation()
        if status == 401 { return nil }
        if status >= 500 || status == 429 { throw URLError(.resourceUnavailable) }
        guard status == 200,
              let info = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              info["client_id"] as? String == client,
              let name = info["login"] as? String, !name.isEmpty,
              let id = info["user_id"] as? String, !id.isEmpty, user.isEmpty || user == id,
              let granted = info["scopes"] as? [String], granted.contains("user:write:chat") else { throw Failure.denied }
        let lifetime = info["expires_in"] as? Int ?? 3600
        return lifetime < 90 ? nil : Identity(name:name,userID:id,lifetime:lifetime,granted:Set(granted))
    }

    private func refresh(_ tokens: Tokens) async throws -> Tokens {
        let data = try await post("token", ["client_id":client, "grant_type":"refresh_token",
                                            "refresh_token":tokens.refresh_token])
        let next = try JSONDecoder().decode(Tokens.self, from:data)
        guard !next.access_token.isEmpty, !next.refresh_token.isEmpty else { throw Failure.expired }
        return next
    }

    private func establish(_ initial: Tokens, saved: Bool = false) async {
        var needsSave = !saved
        var tokens = initial
        var refreshed = false
        var failures = 0
        while !Task.isCancelled {
            do {
                guard let identity = try await validate(tokens.access_token) else {
                    guard !refreshed else { throw Failure.expired }
                    tokens = try await refresh(tokens)
                    try store(tokens)
                    needsSave = false
                    refreshed = true
                    continue
                }
                failures = 0
                refreshed = false
                let id = identity.userID
                let accounts = Accounts.shared
                if accounts.adding === self, let existing = accounts.saved.first(where: { $0.user == id }) {
                    guard existing.client == client else {
                        cancel()
                        status = "Sign out of the other Twitch application first."
                        return
                    }
                    try existing.store(tokens)
                    existing.cancel()
                    existing.access = tokens.access_token
                    existing.permissions = identity.granted
                    existing.task = Task { await existing.establish(tokens,saved:true) }
                    accounts.requestingTab?.choose(existing)
                    cancel()
                    status = "Updated access for " + identity.name
                    accounts.changed(existing)
                    return
                }
                if needsSave { try store(tokens); needsSave = false }
                UserDefaults.standard.set(client, forKey: "client." + self.id)
                UserDefaults.standard.set(client, forKey: "TwitchClientID")
                access = tokens.access_token
                user = id
                if permissions != identity.granted { permissions = identity.granted }
                login = identity.name
                connecting = false
                status = ""
                accounts.changed(self)
                refreshAvatar()
                try await Task.sleep(for: .seconds(min(3500,identity.lifetime-60)))
            } catch is URLError {
                guard !Task.isCancelled else { return }
                access = ""
                connecting = true
                status = "Twitch unavailable. Retrying automatically…"
                Accounts.shared.changed(self)
                try? await Task.sleep(for: .seconds(Guest.retryDelay(failures)))
                failures = min(failures+1,6)
            } catch {
                guard !Task.isCancelled else { return }
                cancel()
                login = ""; access = ""; user = ""; connecting = false
                status = "Session unavailable. Check Keychain and reconnect."
                Accounts.shared.changed(self)
                return
            }
        }
    }

    func cancel() {
        if Accounts.shared.adding === self { Accounts.shared.requestingTab = nil }
        browser?.stop(); browser = nil
        avatarTask?.cancel(); avatarTask = nil
        task?.cancel(); task = nil; connecting = false; code = ""; status = ""
    }

    func signOut() -> Bool {
        cancel()
        pictures.retain(recent:[],open:[])
        let result = SecItemDelete(key as CFDictionary)
        login = ""; access = ""; user = ""
        if result != errSecSuccess && result != errSecItemNotFound { status = "Could not remove saved credentials from Keychain."
            Accounts.shared.changed(self)
            return false
        }
        UserDefaults.standard.removeObject(forKey: "client." + id)
        return true
    }

    func helix(_ path: String, body: [String:String]? = nil) async throws -> Data {
        guard !access.isEmpty else { throw Failure.expired }
        var request = URLRequest(url: URL(string: "https://api.twitch.tv/helix/" + path)!)
        request.setValue("Bearer " + access, forHTTPHeaderField:"Authorization")
        request.setValue(client, forHTTPHeaderField:"Client-Id")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data,status) = try await transport(request)
        try Task.checkCancellation()
        if body != nil && (400..<500).contains(status) {
            let messages = [401:"Reconnect Twitch in Settings to send.",403:"Twitch blocked this send. Check the channel rules.",429:"Sending too quickly. Wait a moment before retrying.",422:"Shorten your message and try again."]
            throw Failure.rejected(messages[status] ?? "Twitch rejected this message. Review it before retrying.")
        }
        guard status == 200 else { throw Failure.denied }
        return data
    }

    // Keep the request alive across composer, tab and popover reconstruction.
    private var avatarTask: Task<Void,Never>?
    lazy var pictures = ChannelAvatars(file:URL.cachesDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DonoWall",isDirectory:true)
        .appendingPathComponent("sender-" + (UUID(uuidString:id)?.uuidString ?? "session") + ".plist"))

    private func refreshAvatar() {
        let identity = user
        pictures.retain(recent:[identity],open:[])
        avatarTask?.cancel()
        avatarTask = Task { [weak self] in
            guard let self, let url = await profileImage(),
                  !Task.isCancelled, user == identity else { return }
            pictures.refresh(identity,url:url)
        }
    }

    private func profileImage() async -> URL? {
        guard let data = try? await helix("users"), !Task.isCancelled,
              let response = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let profile = (response["data"] as? [[String:Any]])?.first,
              profile["id"] as? String == user,
              let path = profile["profile_image_url"] as? String,
              let url = URL(string:path), url.scheme == "https", url.host == "static-cdn.jtvnw.net" else { return nil }
        return url
    }

    func badges(_ id: String) async -> Catalog? {
        guard let data = try? await helix("chat/badges?broadcaster_id=" + id) else { return nil }
        return Catalog.parse(data, provider: 3)
    }

    private var sending = Set<String>()
    func send(_ message: String, room: String, parent: String?) async throws -> String? {
        guard sending.insert(room).inserted else { throw Failure.denied }
        defer { sending.remove(room) }
        var payload = ["broadcaster_id":room,"sender_id":user,"message":message]
        payload["reply_parent_message_id"] = parent
        let data = try await helix("chat/messages", body:payload)
        guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let result = (object["data"] as? [[String:Any]])?.first else { throw Failure.denied }
        if result["is_sent"] as? Bool == true { return nil }
        return (result["drop_reason"] as? [String:Any])?["message"] as? String ?? "Twitch declined this message."
    }
}

@MainActor
final class Accounts: ObservableObject {
    static let shared = Accounts()
    @Published var saved: [Account] = []
    @Published var adding = Account()
    weak var requestingTab: Controls?
    private let defaults = UserDefaults.standard
    private let storage = "DonoWall.sessions"

    func beginConnection(for tab: Controls?) {
        Preferences.shared.section = 1
        guard !adding.connecting else { return }
        requestingTab = adding.client.isEmpty ? nil : tab
        adding.connect()
    }

    func restore() {
        let ids = defaults.stringArray(forKey: storage) ?? ["session"]
        for id in ids {
            let account = Account(id: id)
            if account.restore() { saved.append(account) }
        }
    }

    func changed(_ account: Account) {
        if adding === account, !account.login.isEmpty {
            saved.append(account)
            adding = Account()
            persist()
            requestingTab?.choose(account)
            requestingTab = nil
        }
        objectWillChange.send()
    }

    func remove(_ account: Account) {
        guard account.signOut() else { return }
        for (key,value) in defaults.dictionaryRepresentation() where key.hasPrefix("sender.") && value as? String == account.id {
            defaults.set("",forKey:key)
        }
        saved.removeAll { $0 === account }
        persist()
    }

    private func persist() {
        defaults.set(saved.map(\.id), forKey: storage)
    }

    var soleSender: Account? {
        guard saved.count == 1, let first = saved.first, !first.login.isEmpty else { return nil }
        return first
    }

    func selected(_ id: String?) -> Account? {
        saved.first { $0.id == id && !$0.login.isEmpty }
    }
}

private struct AccountPhoto: View {
    @ObservedObject var account: Account
    @ObservedObject private var pictures: ChannelAvatars
    let size: CGFloat

    init(account:Account,size:CGFloat) {
        self.account = account
        self.pictures = account.pictures
        self.size = size
    }

    var body: some View {
        Group {
            if let image = pictures.images[account.user] {
                Image(nsImage:image).resizable().scaledToFill()
            } else {
                Circle().fill(.purple.opacity(0.18))
                    .overlay(ProviderIcon(name:"Twitch",size:size * 0.62))
            }
        }
        .frame(width:size,height:size).clipShape(Circle())
        .overlay(Circle().strokeBorder(.primary.opacity(0.16)))
        .accessibilityHidden(true)
    }
}

private struct TwitchAccountRow: View {
    @ObservedObject var account: Account
    @LocalState private var confirming = false

    var body: some View {
        HStack(spacing:13) {
            AccountPhoto(account:account,size:42)
            .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(account.login.isEmpty ? "Twitch account" : account.login).font(.system(size:14,weight:.semibold))
                HStack(spacing:5) {
                    if account.connecting { ProgressView().controlSize(.mini) }
                    else { Circle().fill(account.login.isEmpty ? Color.orange : .green).frame(width:6,height:6) }
                    Text(!account.status.isEmpty ? account.status : account.connecting ? "Connecting…" :
                            account.login.isEmpty ? "Sign in again" : "Connected")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Sign Out…",role:.destructive) { confirming = true }
            } label: {
                Image(systemName:"ellipsis").frame(width:24,height:24).contentShape(Circle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Account options").accessibilityLabel("Account options for " + account.login)
                .background(HandCursor())
        }
        .padding(.horizontal,14).padding(.vertical,13)
        .alert("Sign out of Twitch on this Mac?",isPresented:$confirming) {
            Button("Cancel",role:.cancel) {}
            Button("Sign Out",role:.destructive) { Accounts.shared.remove(account) }
        } message: { Text("Chats using this account will switch to guest mode.") }
    }
}

struct ConnectionsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                TwitchConnections()
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,21).padding(.vertical,12)
        }
    }
}

private struct TwitchConnections: View {
    @ObservedObject var accounts = Accounts.shared
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
                HStack(spacing:7) {
                    ProviderIcon(name:"Twitch",size:16)
                    Text("Twitch").font(.headline).accessibilityAddTraits(.isHeader)
                }
                if !accounts.saved.isEmpty {
                    VStack(spacing:0) {
                        ForEach(accounts.saved) { account in
                            if account.id != accounts.saved.first?.id { Divider().padding(.horizontal,14) }
                            TwitchAccountRow(account:account)
                        }
                    }
                    .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
                    .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(.primary.opacity(0.075)))
                    if accounts.saved.contains(where: { !$0.login.isEmpty && !$0.permissions.isSuperset(of:["user:read:emotes","user:read:follows"]) }) {
                        HStack(spacing:12) {
                            VStack(alignment:.leading,spacing:3) {
                                Text("Twitch emotes and live follows").fontWeight(.medium)
                                Text("Approve your connected account to use both.")
                                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            }
                            Spacer(minLength:0)
                            Button("Enable…") { accounts.adding.connect() }
                                .accessibilityLabel("Enable Twitch emotes and followed channels")
                                .disabled(accounts.adding.connecting)
                        }.padding(.horizontal,3).padding(.vertical,6)
                    }
                } else {
                    Text("Sign in to send messages, use your Twitch emotes and see live channels you follow. Guest reading stays available.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                ConnectView(account:accounts.adding,adding:!accounts.saved.isEmpty).id(accounts.adding.id)
        }
    }
}

private struct ConnectView: View {
    @LocalState private var setup = false
    @ObservedObject var account: Account
    let adding: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            if account.connecting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(account.status).font(.callout)
                }
                if !account.code.isEmpty {
                    HStack {
                        Text(account.code).font(.title.monospaced()).textSelection(.enabled)
                        Button("Copy code") { copyString(account.code) }
                    }
                }
                HStack {
                    if let browser = account.browser {
                        Button("Paste Return Link") {
                            let link = NSPasteboard.general.string(forType:.string) ?? ""
                            if !browser.accept(link.trimmingCharacters(in:.whitespacesAndNewlines)) {
                                account.status = "Copy the full localhost URL from this sign-in’s browser tab."
                            }
                        }.help("If the browser could not return automatically, copy its full localhost address.")
                    }
                    Button("Cancel") { account.cancel() }
                }
            } else {
                HStack(spacing:10) {
                    Group {
                        if adding {
                            Button { account.connect() } label: { Label("Add Account",systemImage:"plus") }
                                .buttonStyle(.bordered)
                        } else {
                            Button("Sign In with Twitch") { account.connect() }
                                .buttonStyle(.borderedProminent).tint(Color(red:0.48,green:0.24,blue:0.88))
                        }
                    }.disabled(account.client.isEmpty)
                    Menu {
                        Button("Use Device Code") { account.connectDevice() }.disabled(account.client.isEmpty)
                        Button("Developer Setup…") { setup = true }
                    } label: { Text("Other Options").font(.callout) }
                        .menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
                }
                if !account.status.isEmpty { Text(account.status).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .padding(.top,5)
        .sheet(isPresented:$setup) {
            VStack(alignment:.leading,spacing:12) {
                Text("Developer Setup").font(.title2.weight(.semibold))
                Text("For custom builds, register a public Twitch application with this redirect URL.")
                HStack {
                    Text(TwitchLogin.redirect).textSelection(.enabled).font(.callout.monospaced())
                    Button("Copy") { copyString(TwitchLogin.redirect) }
                }
                Link("Twitch Developer Console",destination:URL(string:"https://dev.twitch.tv/console/apps")!)
                TextField("Public client ID",text:$account.client).textFieldStyle(.roundedBorder)
                HStack { Spacer(); Button("Done") { setup = false }.keyboardShortcut(.defaultAction) }
            }.frame(width:380).padding(22)
        }
    }
}

struct SenderButton: View {
    @ObservedObject var tab: Controls
    @ObservedObject var accounts = Accounts.shared
    @LocalState private var showing = false
    @Environment(\.openSettings) private var openSettings

    private var connected: [Account] { accounts.saved.filter { !$0.login.isEmpty } }
    private func accountButton(_ account: Account) -> some View {
        Button {
            showing = false
            tab.choose(account)
        } label: {
            HStack {
                AccountPhoto(account:account,size:22)
                Text(account.login).lineLimit(1)
                Spacer()
                if account.id == tab.senderID { Image(systemName:"checkmark").foregroundStyle(.tint) }
            }.padding(6).contentShape(Rectangle())
        }.background(HandCursor())
    }

    @ViewBuilder private var guestAvatar: some View {
        let avatar = Image(systemName:"person.fill")
            .font(.system(size:16,weight:.medium))
            .foregroundStyle(.primary)
            .frame(width:38,height:38)
        if #available(macOS 26.0, *) {
            avatar.glassEffect(.regular.interactive(),in:Circle())
        } else {
            avatar.background(.regularMaterial,in:Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.12)))
        }
    }

    var body: some View {
        let selected = accounts.selected(tab.senderID)
        let label = selected?.login ?? "Guest"
        Button { showing.toggle() } label: {
            Group {
                if let selected {
                    AccountPhoto(account:selected,size:26).frame(width:32,height:32)
                        .modifier(ComposerSurface(shape:Circle()))
                } else {
                    guestAvatar
                }
            }.contentShape(Circle())
        }
        .buttonStyle(.plain).background(HandCursor())
        .help(label + " · Switch account for " + tab.title)
        .accessibilityLabel("Account for " + tab.title + ", " + label)
        .popover(isPresented:$showing,arrowEdge:.top) {
            VStack(alignment:.leading,spacing:2) {
                Text("Send in " + tab.title).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(6)
                ForEach(connected) { account in
                    accountButton(account)
                }
                Button { showing = false; tab.choose(nil) } label: {
                    HStack {
                        Image(systemName:"person.crop.circle").font(.system(size:19)).frame(width:22)
                        Text("Guest").foregroundStyle(.secondary)
                        Text("Read only").font(.caption).foregroundStyle(.tertiary)
                        Spacer()
                        if selected == nil { Image(systemName:"checkmark").foregroundStyle(.tint) }
                    }.padding(6).contentShape(Rectangle())
                }.background(HandCursor())
                Divider()
                Button {
                    showing = false
                    accounts.beginConnection(for:tab)
                    openSettings()
                } label: { Label("Connect Twitch account…",systemImage:"plus").padding(6) }
                    .background(HandCursor())
            }.buttonStyle(.plain).padding(7).frame(width:228)
        }
    }
}

struct SenderMenu: View {
    @ObservedObject var tab: Controls
    @ObservedObject var accounts = Accounts.shared
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let chosen = accounts.selected(tab.senderID)
        Menu {
            Section("Send in " + tab.title) {
                Button { tab.choose(nil) } label: {
                    Label("Guest · Read only", systemImage: chosen == nil ? "checkmark" : "person")
                }
                ForEach(accounts.saved.filter { !$0.login.isEmpty }) { account in
                    Button { tab.choose(account) } label: {
                        Label(account.login, systemImage: account === chosen ? "checkmark" : "person.crop.circle")
                    }
                }
            }
            Divider()
            Button("Connect Twitch account…") {
                accounts.beginConnection(for:tab)
                openSettings()
            }
        } label: {
            Label(chosen?.login ?? "Guest",systemImage:"person.crop.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
         .help("Account for " + tab.title + " · " + (chosen?.login ?? "Guest"))
         .accessibilityLabel("Account for " + tab.title + ", " + (chosen?.login ?? "Guest"))
    }
}

struct InputRecall {
    private var messages = [String]()
    private var offset = 0
    private var saved = ""
    mutating func sent(_ message: String) {
        if messages.last != message { messages.append(message) }
        if messages.count > 50 { messages.removeFirst() }
        offset = 0
        saved = ""
    }
    mutating func move(_ delta: Int, draft: String) -> String {
        if offset == 0 { saved = draft }
        offset = max(0,min(messages.count,offset + delta))
        return offset == 0 ? saved : messages[messages.count - offset]
    }
}

private struct ComposerSurface<S:Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduced
    func body(content:Content) -> some View {
        if reduced {
            content.background(.primary.opacity(0.065),in:shape)
                .overlay(shape.stroke(.primary.opacity(0.12),lineWidth:1).allowsHitTesting(false))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular,in:shape)
        } else {
            content.background(.regularMaterial,in:shape)
                .overlay(shape.stroke(.primary.opacity(0.12),lineWidth:1).allowsHitTesting(false))
        }
    }
}

struct Composer: View {
    private struct Cooldown: Equatable { let sent: Date?; let seconds: Int }
    @LocalState private var picker = false
    @LocalState private var remaining = 0
    @LocalState private var lastSent: Date?
    @LocalState private var recall = InputRecall()
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject var tab: Controls
    @ObservedObject var account: Account
    @StateObject private var editor = DraftEditor()
    private var draft: String { editor.text }
    @LocalState private var error = ""
    @LocalState private var busy = false
    private func handle(_ event: NSEvent) -> Bool {
        if busy { return true }
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "/" { picker = true; return true }
        if editor.key(event) { return true }
        switch event.keyCode {
        case 36,76: if !event.isARepeat { send() }
        case 125,126:
            if editor.field?.wraps == true { return false }
            editor.replace(recall.move(event.keyCode == 126 ? 1 : -1,draft:draft))
        case 53:
            guard tab.reply != nil else { return false }
            tab.reply = nil
        default: return false
        }
        return true
    }
    private var suggestions: some View {
        let columns = prefs.badges ? min(3,editor.choices.compactMap { $0.sender?.badges.count }.max() ?? 0) : 0
        return VStack(spacing:1) {
            ForEach(Array(editor.choices.enumerated()),id:\.element.name) { index,choice in
                Button { editor.choose(choice) } label: {
                    HStack(spacing:8) {
                        if let message = choice.sender {
                            SenderLine(badgeColumns:columns,message:message,catalog:tab.catalog).layoutPriority(1)
                            if message.author.lowercased() != message.login {
                                Text(choice.name).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                            }
                            Spacer(minLength:0)
                        } else if let key = choice.image {
                            EmotePlayback(keys:[key]) { frames in
                                if let frame = frames[key] {
                                    Image(decorative:frame,scale:1).resizable().scaledToFit()
                                } else { Image(systemName:"face.smiling").foregroundStyle(.tertiary) }
                            }.frame(width:36,height:24)
                            Text(choice.name).fontWeight(.medium).lineLimit(1)
                            Spacer(minLength:0)
                            ProviderIcon(name:key.provider,size:13).help(key.provider)
                        }
                        Image(systemName:"return").font(.caption).foregroundStyle(.secondary)
                            .opacity(editor.selected == index ? 1 : 0)
                    }
                    .padding(.horizontal,8).frame(height:28).contentShape(Rectangle())
                    .background(Color.accentColor.opacity(editor.selected == index ? 0.17 : 0),in:RoundedRectangle(cornerRadius:7))
                    .background(HandCursor())
                }.buttonStyle(.plain).disabled(busy)
                 .onHover { if $0 { editor.selected = index } }
                 .accessibilityAddTraits(editor.selected == index ? .isSelected : [])
            }
        }.padding(4).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
    }
    private var unavailable: Bool {
        busy || remaining > 0 || account.connecting || tab.roomID == nil || tab.status != "Connected" || draft.count > 500 ||
            draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    private func send() {
        guard !unavailable, tab.active, tab.senderID == account.id, let id = tab.roomID, !account.login.isEmpty else { return }
        busy = true
        let generation = tab.senderGeneration
        let message = draft
        let parent = tab.reply?.remoteId
        Task {
            defer { busy = false }
            do {
                guard tab.senderGeneration == generation, tab.senderID == account.id, tab.active, tab.roomID == id, tab.status == "Connected" else { return }
                guard tab.reply?.remoteId == parent else { error = "Reply target changed. Review your message."; return }
                let reason = try await account.send(message, room: id, parent:parent)
                guard tab.senderGeneration == generation, !account.login.isEmpty else { return }
                if let reason { error = reason }
                else {
                    recall.sent(message)
                    lastSent = Date()
                    remaining = tab.modes.slow
                    if tab.reply?.remoteId == parent { tab.reply = nil }
                    if draft == message { editor.replace("") }
                    error = ""
                }
            } catch Account.Failure.rejected(let reason) {
                self.error = reason
            } catch { self.error = "Delivery unconfirmed. Check chat before retrying." }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if let reply = tab.reply {
                HStack {
                    Image(systemName:"arrowshape.turn.up.left")
                    Text(reply.author).fontWeight(.medium)
                    Text(reply.body).lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button { tab.reply = nil } label: { Image(systemName:"xmark.circle.fill") }
                        .buttonStyle(.plain).help("Cancel reply").disabled(busy)
                }.font(.caption).padding(8).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))
            }
            if account.connecting { Text(account.status).foregroundStyle(.secondary).font(.caption) }
            if !error.isEmpty { Text(error).foregroundStyle(.orange).font(.caption) }
            if draft.count > 500 { Text("Message exceeds 500 characters.").foregroundStyle(.orange) }
            if !editor.choices.isEmpty { suggestions }
            HStack(alignment:.bottom,spacing:6) {
                SenderButton(tab:tab).disabled(busy)
                HStack(alignment:.bottom,spacing:3) {
                    EmotePlayback(keys:Set(editor.images)) { frames in
                        DraftField(editor:editor,tab:tab,frames:frames,busy:busy || !prefs.showsComposer,handle:handle)
                    }
                        .frame(maxWidth:.infinity).frame(height:editor.height)
                        .background(alignment:.leading) {
                            if draft.isEmpty { Text("Message " + tab.title).lineLimit(1).foregroundStyle(Color(nsColor:prefs.palette.body).opacity(0.65)).allowsHitTesting(false) }
                        }
                        .onReceive(tab.$catalog.dropFirst()) { _ in
                            Task { @MainActor in editor.refresh(force:true) }
                        }
                        .onChange(of:tab.reply?.remoteId) { _, id in if id != nil { editor.focus() } }
                        .onChange(of: tab.insertMention) { _, name in
                            guard let name else { return }
                            tab.insertMention = nil
                            if !busy { editor.mention(name) }
                        }
                    if remaining > 0 {
                        Text("\(remaining)s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width:28,height:24).help("Slow mode")
                            .accessibilityLabel("Send in \(remaining) seconds")
                    } else if !draft.isEmpty {
                        Button(action:send) {
                            Image(systemName:"arrow.up.circle.fill").font(.system(size:21)).foregroundStyle(unavailable ? Color.secondary : Color.accentColor).frame(width:24,height:24)
                        }.buttonStyle(.plain).help("Send to " + tab.title).disabled(unavailable)
                    }
                }
                .padding(.leading,11).padding(.trailing,5).padding(.vertical,4)
                .modifier(ComposerSurface(shape:RoundedRectangle(cornerRadius:16,style:.continuous)))
                if prefs.showEmotePicker {
                    Button { picker.toggle() } label: { Image(systemName:"face.smiling").font(.system(size:17)).frame(width:32,height:32).contentShape(Circle()) }
                        .buttonStyle(.plain).modifier(ComposerSurface(shape:Circle())).background(HandCursor()).help("Browse emotes (⌘/)")
                        .accessibilityLabel("Browse emotes").disabled(busy)
                }
            }
            .popover(isPresented:$picker,arrowEdge:.top) {
                EmotePicker(tab:tab) { name in
                    picker = false
                    editor.insertEmote(name)
                }
            }
        }.padding(.horizontal,8).padding(.bottom,6).padding(.top,4)
        .onChange(of:draft) { error = "" }
        .task(id:Cooldown(sent:lastSent,seconds:tab.modes.slow)) {
            guard let lastSent else { return }
            repeat {
                remaining = max(0,Int(ceil(lastSent.addingTimeInterval(Double(tab.modes.slow)).timeIntervalSinceNow)))
                if remaining == 0 { return }
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            } while !Task.isCancelled
        }
    }
}

// Exercise the production request path without opening Twitch, Keychain or a socket.
extension Account {
    static func smokeChecks(_ check: (Bool,String) -> Void) async {
        precondition(CommandLine.arguments.contains("--smoke-test"))
        let flow = TwitchLogin()
        let url = flow.authorization(client:"example")
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let state = query.first { $0.name == "state" }?.value ?? ""
        let link = TwitchLogin.redirect + "?code=example&state=" + state
        check(!state.isEmpty && !url.absoluteString.contains(flow.verifier) &&
              query.contains(URLQueryItem(name:"code_challenge_method",value:"S256")), "browser request keeps verifier private")
        check(flow.parse(link) == .approved("example") && TwitchLogin().parse(link) == .rejected &&
              flow.parse(link+"&code=other") == .rejected && flow.parse(link+"x") == .rejected,
              "paste fallback rejects foreign, ambiguous and mismatched login responses")
        var ready = false
        var result: String?
        do {
            try flow.start(client:"example",ready:{ _ in ready = true },complete:{ result = $0 })
            for _ in 0..<60 where !ready { try await Task.sleep(for:.milliseconds(25)) }
            check(ready,"loopback listener ready")
            let request = URLRequest(url:URL(string:link)!,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:3)
            let (_, reply) = try await URLSession.shared.data(for:request)
            check((reply as? HTTPURLResponse)?.statusCode == 200 && result == "example" && !flow.accept(link),
                  "browser callback accepted exactly once on localhost")
        } catch { flow.stop(); check(false,"local browser callback") }
        check(query.contains(URLQueryItem(name:"scope",value:"user:write:chat user:read:emotes user:read:follows")),"only viewer scopes requested")
        var response = 401
        var reply = ""
        var requests = 0
        var sent: [String:String]?
        var pending: CheckedContinuation<Void,Never>?
        var hold = false
        let account = Account { request in
            requests += 1
            if hold { await withCheckedContinuation { pending = $0 } }
            if request.url?.lastPathComponent == "token" {
                if response == 0 { throw URLError(.notConnectedToInternet) }
                return (Data(reply.utf8),response)
            }
            if let body = request.httpBody { sent = try JSONDecoder().decode([String:String].self,from:body) }
            if response == 0 { throw URLError(.timedOut) }
            return (Data(reply.utf8), response)
        }
        account.client = "example"
        do {
            let invalid = try await account.validate("expired")
            check(invalid == nil, "unauthorized session requires renewal")
            response = 503
            do { _ = try await account.validate("temporary"); check(false,"temporary server failure") }
            catch is URLError { check(true,"server failure preserves retry path") }
            response = 200
            reply = #"{"client_id":"other","login":"alice","user_id":"42","scopes":["user:write:chat"]}"#
            do { _ = try await account.validate("wrong"); check(false,"wrong client") }
            catch Failure.denied { check(true,"wrong client rejected") }
            reply = #"{"client_id":"example","login":"alice","user_id":"42","scopes":["user:write:chat"]}"#
            let identity = try await account.validate("test")
            check(identity?.name == "alice", "authorized identity")
            account.user = "42"
            account.access = "test"
            reply = #"{"data":[{"id":"25","name":"Kappa"},{"id":"../invalid","name":"bad"}],"pagination":{}}"#
            let available = try await account.availableEmotes("7")
            check(available.words == ["Kappa":.twitch("25")],"viewer emote codes and safe image identifiers")
            reply = #"{"data":[{"user_login":"miso","game_name":"Chess","viewer_count":42}],"pagination":{}}"#
            let live = try await account.followed()
            check(live.first?.game_name == "Chess" && live.first?.viewer_count == 42,"live follow metadata")
            reply = #"{"data":[{"broadcaster_login":"Miso"}]}"#
            let matches = try await account.searchChannels("mi")
            check(matches == ["miso"],"channel search returns canonical logins")
            response = 429
            do { _ = try await account.send("hello",room:"7",parent:nil); check(false,"rate limit") }
            catch Failure.rejected(let reason) { check(reason.contains("Wait"),"rate limit distinguishes a rejected send") }
            response = 200
            reply = #"{"data":[{"is_sent":false,"drop_reason":{"message":"Slow mode"}}]}"#
            let drop = try await account.send("hello",room:"7",parent:"parent")
            check(drop == "Slow mode" && sent == ["message":"hello","sender_id":"42","broadcaster_id":"7","reply_parent_message_id":"parent"],"reply payload and slow mode rejection")
            response = 0
            let before = requests
            do { _ = try await account.send("hello",room:"7",parent:nil); check(false,"timeout") }
            catch is URLError { check(requests == before+1,"unknown delivery never retries") }
            response = 200
            reply = #"{"data":[{"is_sent":true}]}"#
            let reason = try await account.send("new",room:"8",parent:nil)
            check(reason == nil && sent?["reply_parent_message_id"] == nil,"next channel has no stale parent")
            hold = true
            let outstanding = Task { try await account.send("first",room:"8",parent:nil) }
            while pending == nil { await Task.yield() }
            hold = false
            do { _ = try await account.send("duplicate",room:"8",parent:nil); check(false,"duplicate send") }
            catch Failure.denied { check(requests == before+3,"only one submission per sender and room") }
            pending?.resume()
            _ = try await outstanding.value
            account.access = ""
            do { _ = try await account.send("blocked",room:"8",parent:nil); check(false,"expired session") }
            catch Failure.expired { check(requests == before+3,"no send without credentials") }
            let old = Tokens(access_token:"test",refresh_token:"old")
            response = 0
            do { _ = try await account.refresh(old); check(false,"offline refresh") }
            catch is URLError { check(true,"offline refresh is retryable") }
            response = 200
            reply = #"{"access_token":"fresh","refresh_token":"rotated"}"#
            let new = try await account.refresh(old)
            check(new.access_token == "fresh" && new.refresh_token == "rotated","refresh rotates both tokens")
        } catch { check(false,"unexpected account error") }
    }
}
