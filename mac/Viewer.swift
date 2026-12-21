import SwiftUI

struct RoomModes: Equatable {
    var slow = 0
    var followers = -1
    var subscribers = false
    var emotes = false
    var unique = false

    mutating func apply(_ tags: Substring) {
        for pair in tags.split(separator:";") {
            let parts = pair.split(separator:"=",maxSplits:1)
            guard parts.count == 2, let n = Int(parts[1]) else { continue }
            switch parts[0] {
            case "slow": slow = min(120,max(0,n))
            case "followers-only": followers = n
            case "subs-only": subscribers = n == 1
            case "emote-only": emotes = n == 1
            case "r9k": unique = n == 1
            default: break
            }
        }
    }

    var restricted: Bool { followers >= 0 || subscribers || emotes || unique || slow > 0 }

    var headerSymbol: String? {
        guard restricted else { return nil }
        if subscribers || followers >= 0 { return "lock" }
        if emotes { return "face.smiling" }
        if unique { return "text.bubble" }
        return "timer"
    }

    var requirements: [String] {
        var rules = [String]()
        if subscribers { rules.append("Subscribers only") }
        if followers >= 0 { rules.append(followers == 0 ? "Followers only" : followRequirement) }
        if emotes { rules.append("Emotes only") }
        if slow > 0 { rules.append("Slow mode · " + Duration.seconds(slow).formatted(.units(allowed:[.minutes,.seconds],width:.wide))) }
        if unique { rules.append("Unique chat") }
        return rules
    }

    var followRequirement: String {
        guard followers > 0 else { return "Follow this channel to chat." }
        let duration = Duration.seconds(Int64(followers) * 60).formatted(
            .units(allowed:[.days,.hours,.minutes],width:.wide))
        return "Follow this channel for at least " + duration + " to chat."
    }
}

struct RoomRequirements: View {
    let modes: RoomModes
    private func rule(_ icon:String, _ title:String, _ detail:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:9) {
            Image(systemName:icon).foregroundStyle(.secondary).frame(width:16).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.accessibilityElement(children:.combine)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if modes.followers >= 0 { rule("heart","Followers only",modes.followRequirement) }
            if modes.subscribers { rule("star","Subscribers only","Subscribe to this channel to chat.") }
            if modes.emotes { rule("face.smiling","Emotes only","Send Twitch emotes without text.") }
            if modes.slow > 0 {
                let duration = Duration.seconds(modes.slow).formatted(.units(allowed:[.minutes,.seconds],width:.wide))
                rule("timer","Slow mode","Wait " + duration + " between messages.")
            }
            if modes.unique { rule("text.bubble","Unique chat","Avoid repeating the same message.") }
        }
    }
}

struct RoomModeButton: View {
    let modes: RoomModes
    @LocalState private var showing = false
    @LocalState private var hovered = false
    var body: some View {
        if let symbol = modes.headerSymbol {
            Button { showing.toggle() } label: {
                Image(systemName:symbol).font(.system(size:12,weight:.medium))
                    .foregroundStyle(showing || hovered ? .primary : .secondary)
                    .frame(width:20,height:26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).background(HandCursor())
            .onHover { hovered = $0 }
            .help(modes.requirements.joined(separator:"\n"))
            .accessibilityLabel("Chat restrictions")
            .accessibilityValue(modes.requirements.joined(separator:", "))
            .popover(isPresented:$showing,arrowEdge:.bottom) {
                RoomRequirements(modes:modes).padding(14).frame(width:238,alignment:.leading)
            }
        }
    }
}

struct LiveChannel: Decodable {
    let user_login: String
    let game_name: String
    let viewer_count: Int
}

struct TwitchProfile: Decodable {
    let id: String
    let login: String
    let profile_image_url: String
}

private struct Page<Entry:Decodable>: Decodable {
    struct Cursor: Decodable { let cursor: String? }
    let data: [Entry]
    let pagination: Cursor?
}

extension Account {
    private func pages<T:Decodable>(_ path: String, limit: Int = 20) async throws -> [T] {
        var cursor = ""
        var items = [T]()
        for _ in 0..<limit {
            try Task.checkCancellation()
            let page = try JSONDecoder().decode(Page<T>.self,from:try await helix(path + cursor))
            items += page.data
            guard let next = page.pagination?.cursor, !next.isEmpty,
                  let encoded = next.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else { break }
            cursor = "&after=" + encoded
        }
        return items
    }

    func availableEmotes(_ room: String) async throws -> Catalog {
        struct Entry: Decodable { let name: String; let id: String }
        let entries: [Entry] = try await pages("chat/emotes/user?user_id=" + user + "&broadcaster_id=" + room)
        var result = Catalog()
        for entry in entries where !entry.name.isEmpty && !entry.id.isEmpty &&
            entry.id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }) {
            result.words[entry.name] = .twitch(entry.id)
        }
        return result
    }

    func followed() async throws -> [LiveChannel] {
        try await pages("streams/followed?first=100&user_id=" + user)
    }

    func profiles(_ query: String) async throws -> [TwitchProfile] {
        try await pages("users?" + query,limit:1)
    }

    func searchChannels(_ login: String) async throws -> [String] {
        struct Result: Decodable { let broadcaster_login: String }
        let matches: [Result] = try await pages("search/channels?first=8&query=" + login,limit:1)
        return matches.compactMap { Tabs.login($0.broadcaster_login) }
    }
}

struct EmotePicker: View {
    @ObservedObject var tab: Controls
    @ObservedObject private var prefs = Preferences.shared
    let choose: (String) -> Void
    @LocalState private var query = ""
    @LocalState private var category = "All"
    @LocalState private var index = 0
    @FocusState private var searching: Bool
    private let columns = 6
    @LocalState private var entries = [String]()
    private func reload() {
        let words = tab.catalog.words
        let options: [String]
        switch category {
        case "Recent": options = prefs.recentEmotes
        case "Favorites": options = prefs.favorites
        default:
            options = words.keys.filter { category == "All" || words[$0]?.provider == category }.sorted()
        }
        entries = options.filter { words[$0] != nil && (query.isEmpty || $0.localizedCaseInsensitiveContains(query)) }
        index = min(index,max(0,entries.count-1))
    }
    var body: some View {
        VStack(spacing:8) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search emotes",text:$query).textFieldStyle(.plain).focused($searching)
                    .onSubmit { if entries.indices.contains(index) { choose(entries[index]) } }
                    .accessibilityLabel("Search emotes")
                    .onKeyPress(.escape) {
                        if !query.isEmpty { query = ""; return .handled }
                        return .ignored
                    }
                    .onKeyPress(keys:[.leftArrow,.rightArrow,.upArrow,.downArrow]) { press in
                        if !press.modifiers.intersection([.command,.option,.shift]).isEmpty { return .ignored }
                        let step = press.key == .downArrow ? columns : press.key == .upArrow ? -columns : press.key == .leftArrow ? -1 : 1
                        index = max(0,min(entries.count-1,index+step))
                        return .handled
                    }
                Menu(category) {
                    ForEach(["All","Recent","Favorites","Twitch","7TV","BetterTTV","FrankerFaceZ"],id:\.self) { name in
                        Button(name) { category = name; index = 0; searching = true }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(38),spacing:4),count:columns),spacing:4) {
                        ForEach(entries.indices,id:\.self) { i in
                            let name = entries[i]
                            if let key = tab.catalog.words[name] {
                                Button { choose(name) } label: {
                                    EmotePlayback(keys:[key]) { frames in
                                        if let image = frames[key] {
                                            Image(decorative:image,scale:1).resizable().scaledToFit()
                                        } else { Text(name).font(.caption2).lineLimit(1) }
                                    }.padding(3).frame(width:38,height:38).contentShape(Rectangle())
                                }.buttonStyle(.plain).id(i)
                                    .background(Color.accentColor.opacity(index == i ? 0.22 : 0),in:RoundedRectangle(cornerRadius:7))
                                    .background(HandCursor()).onHover { if $0 { index = i } }
                                    .accessibilityLabel(name).help(name + " · " + key.provider)
                                    .contextMenu { Button(prefs.favorites.contains(name) ? "Remove Favorite" : "Favorite") { prefs.favorite(name) } }
                            }
                        }
                    }
                }.overlay { if entries.isEmpty { Text("No matching emotes").foregroundStyle(.secondary) } }
                .onChange(of:index) { _,i in proxy.scrollTo(i) }
                .onChange(of:query) { index = 0; reload(); proxy.scrollTo(0) }
                .onChange(of:category) { reload(); proxy.scrollTo(0) }
            }
            Divider()
            HStack {
                if entries.indices.contains(index) {
                    let name = entries[index]
                    ProviderIcon(name:tab.catalog.words[name]?.provider ?? "Twitch",size:14)
                    Text(name).lineLimit(1)
                    Spacer()
                    Button { prefs.favorite(name) } label: { Image(systemName:prefs.favorites.contains(name) ? "star.fill" : "star") }
                        .buttonStyle(.plain).help("Toggle favorite")
                } else { Spacer() }
            }.frame(height:18)
            if tab.emoteLoadFailed { Button("Retry Twitch emotes") { if let room = tab.roomID { tab.loadCatalog(room) } } }
        }.padding(12).frame(width:280,height:306).onAppear { reload(); searching = true }
            .onChange(of:tab.catalog.words) { reload() }
            .onChange(of:prefs.favorites) { if category == "Favorites" { reload() } }
    }
}

@MainActor final class ChannelDirectory: ObservableObject {
    @Published var live = [LiveChannel]()
    @Published var matches = [String]()
    @Published var photos = [String:URL]()
    @Published var status = ""
    @Published var searching = false

    func load(_ account: Account?) async {
        live = []
        photos = [:]
        status = ""
        guard let account else { return }
        guard account.permissions.contains("user:read:follows") else {
            status = "Enable followed channels in Settings → Connections."
            return
        }
        status = "Loading live follows…"
        do {
            let streams = try await account.followed()
            try Task.checkCancellation()
            live = streams
            status = streams.isEmpty ? "No followed channels live" : "Live follows · " + account.login
            for start in stride(from:0,to:streams.count,by:100) {
                let names = streams.dropFirst(start).prefix(100).map(\.user_login)
                await avatars(names,account:account)
                if Task.isCancelled { return }
            }
        } catch { if !Task.isCancelled { status = "Couldn’t load live follows" } }
    }

    private func avatars(_ names:[String],account:Account) async {
        let query = names.compactMap { Tabs.login($0) }.map { "login=" + $0 }.joined(separator:"&")
        guard !query.isEmpty, let people = try? await account.profiles(query), !Task.isCancelled else { return }
        var updated = photos
        for person in people {
            if let url = URL(string:person.profile_image_url), url.scheme == "https", url.host == "static-cdn.jtvnw.net" {
                updated[person.login] = url
            }
        }
        photos = updated
    }

    func search(_ input:String,account: Account?) async {
        matches = []
        searching = false
        guard let account, let login = Tabs.login(input), login.count >= 2 else { return }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        do {
            try await Task.sleep(for:.milliseconds(300))
            let names = try await account.searchChannels(login)
            try Task.checkCancellation()
            matches = names
            await avatars(names,account:account)
        } catch { /* Exact channel opens remain available offline. */ }
    }
}
