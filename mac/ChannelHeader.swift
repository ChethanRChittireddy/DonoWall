import SwiftUI

struct ChannelInfo: Decodable {
    struct Stream: Decodable {
        struct Game: Decodable { let displayName: String? }
        let title: String?
        let viewersCount: Int?
        let createdAt: Date?
        let game: Game?

        static func uptime(from start:Date, at now:Date) -> String? {
            guard start <= now else { return nil }
            let minutes = Int(now.timeIntervalSince(start)/60)
            if minutes == 0 { return "<1m" }
            if minutes < 60 { return "\(minutes)m" }
            return "\(minutes/60)h \(minutes%60)m"
        }

        var liveSince: String? {
            guard let createdAt, createdAt <= Date() else { return nil }
            let day = Calendar.current.isDateInToday(createdAt) ? Date.FormatStyle.DateStyle.omitted : .abbreviated
            return "Live since " + createdAt.formatted(date:day,time:.shortened)
        }
    }
    struct Rules: Decodable {
        let followersOnlyDurationMinutes: Int?
        let slowModeDurationSeconds: Int?
        let isSubscribersOnlyModeEnabled: Bool?
        let isEmoteOnlyModeEnabled: Bool?
    }
    let displayName: String
    let logo: URL?
    let stream: Stream?
    let chatSettings: Rules?

    static func fetch(_ login: String, byID: Bool = false) async -> ChannelInfo? {
        guard let name = await Tabs.login(login),
              let url = URL(string: "https://api.ivr.fi/v2/twitch/user?" + (byID ? "id=" : "login=") + name),
              let (data,response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions.insert(.withFractionalSeconds)
            if let date = formatter.date(from: text) { return date }
            throw URLError(.cannotParseResponse)
        }
        return try? decoder.decode([ChannelInfo].self,from:data).first
    }
}

struct ChannelIdentity: View {
    static let height: CGFloat = 38
    private var info: ChannelInfo? { tab.channelInfo }
    private var stale: Bool { tab.infoStale }
    @LocalState private var details = false

    @ObservedObject private var inbox = Mentions.shared
    @ObservedObject private var pictures = ChannelAvatars.shared
    @ObservedObject var tab: Controls
    @ObservedObject var tabs: Tabs
    let wide: Bool
    private var sharedActions: Bool { tabs.split == nil || secondary == wide }
    @ObservedObject private var prefs = Preferences.shared
    @Environment(\.openSettings) private var openSettings
    @LocalState private var switching = false
    var secondary: Bool { tab === tabs.split }
    var login: String { tab.channel ?? "" }

    private var modes: RoomModes {
        guard tab.roomID == nil else { return tab.modes }
        guard !stale, let settings = info?.chatSettings else { return tab.modes }
        return RoomModes(slow:settings.slowModeDurationSeconds ?? 0,
                         followers:settings.followersOnlyDurationMinutes ?? -1,
                         subscribers:settings.isSubscribersOnlyModeEnabled ?? false,
                         emotes:settings.isEmoteOnlyModeEnabled ?? false)
    }

    private var name: String { info?.displayName ?? tab.channel ?? "Replay" }
    private var live: Bool { info?.stream != nil && !stale }
    var body: some View {
        HStack(spacing: 8) {
            Group {
                if !secondary && tabs.headerTabs.count > 1 {
                    TabStrip(tabs:tabs,showAll:{ switching = true }) { identity }
                } else {
                    identity.padding(.trailing,tab.channel == nil ? 0 : 26)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .modifier(TabClose(tab:tab,tabs:tabs))
                }
            }
            .popover(isPresented:$switching, arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:4) {
                    Text("Chats").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal,8)
                    ScrollView {
                        VStack(spacing:2) {
                            ForEach(secondary ? tabs.all : tabs.groups) { other in
                                HStack(spacing:2) {
                                    Button {
                                        switching = false
                                        tabs.display(other, secondary:secondary)
                                    } label: {
                                        HStack {
                                            ChatThumbnail(tab:other,size:18)
                                            if let pair = tabs.companion(other) { ChatThumbnail(tab:pair,size:18).padding(.leading,-12) }
                                            Text(other.channel ?? "Replay").lineLimit(1)
                                            Spacer()
                                            if inbox.hasUnread(other.channel) || inbox.hasUnread(tabs.companion(other)?.channel) { Circle().fill(.tint).frame(width:6,height:6) }
                                            if tab === other { Image(systemName:"checkmark").foregroundStyle(.tint) }
                                        }.padding(7).contentShape(Rectangle())
                                    }.buttonStyle(.plain).background(HandCursor())
                                }.padding(.trailing,26)
                                    .modifier(TabClose(tab:other,tabs:tabs,onClose:{ switching = false }))
                            }
                        }
                    }.frame(height:CGFloat(min(6,tabs.all.count))*34)
                    if !tabs.recent.isEmpty {
                        Menu("Recent channels") {
                            ForEach(tabs.recent,id:\.self) { name in
                                Button { switching = false; tabs.open(name,secondary:secondary) } label: {
                                    if let photo = pictures.images[name] {
                                        Label { Text(name) } icon: { Image(nsImage:photo) }
                                    } else { Text(name) }
                                }
                            }
                            Divider()
                            Button("Clear recent channels") { tabs.recent = []; tabs.update() }
                        }.menuStyle(.borderlessButton)
                    }
                }.frame(width:205).padding(10)
            }
            if tab.channel != nil && modes.restricted {
                RoomModeButton(modes:modes)
            }
            if sharedActions && inbox.items.contains(where: \.unread) {
                Button { tabs.sheet = .mentions } label: { Image(systemName:"at.circle.fill").foregroundStyle(.tint) }
                    .background(HandCursor()).help("Unread mentions")
            }
            if tab.channel == nil {
                Button {
                    tab.paused.toggle()
                    tab.transcript?.syncClock()
                } label: {
                    Image(systemName:tab.paused ? "play.fill" : "pause.fill")
                        .frame(width:24,height:26).contentShape(Rectangle())
                }.background(HandCursor()).help(tab.paused ? "Resume replay (⌘P)" : "Pause replay")
            }
            if sharedActions {
                Button { tabs.sheet = .channel } label: {
                    Image(systemName:"plus").frame(width:24,height:26).contentShape(Rectangle())
                }.background(HandCursor()).help("Open channel (⌘T)")
                Menu {
                    if let other = tabs.split {
                        Menu(tabs.current.title) { PaneCommands(tab:tabs.current,tabs:tabs) }
                        Menu(other.title) { PaneCommands(tab:other,tabs:tabs) }
                        Divider()
                        Button("Swap panes") { tabs.select(other) }
                        Button("Change second chat…") { tabs.sheet = .secondary }
                        Button("Close split") { tabs.pin(nil) }
                    } else {
                        PaneCommands(tab:tab,tabs:tabs)
                        if tabs.all.count > 1 {
                            Menu("Split with") {
                                ForEach(tabs.all.filter { $0 !== tab }) { other in
                                    Button(other.title) { tabs.pin(other) }
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Mentions…") { tabs.sheet = .mentions }
                    Button("Commands…") { tabs.sheet = .commands }
                    Toggle("Minimal mode",isOn:$prefs.minimal)
                    Button("Settings…") { openSettings() }
                } label: {
                    Image(systemName:"ellipsis").frame(width:24,height:26)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().background(HandCursor()).help("More")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading,14).padding(.trailing,12)
        .frame(height:Self.height)
        .task(id:login) {
            guard !login.isEmpty else { return }
            while !Task.isCancelled {
                let latest = await ChannelInfo.fetch(login)
                guard !Task.isCancelled else { return }
                if let latest { tab.channelInfo = latest }
                tab.infoStale = latest == nil
                try? await Task.sleep(for:.seconds(60))
            }
        }
    }

    private var identity: some View {
        HStack(spacing:6) {
            if tab.channel != nil { avatar }
            Button { switching.toggle() } label: {
                HStack(spacing: 5) {
                    VStack(alignment:.leading,spacing:0) {
                        Text(name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                        if tab.channel != nil {
                            HStack(spacing:3) {
                                ProviderIcon(name:"Twitch",size:11)
                                if tab.status == "Connected" { audience }
                                else { Text(tab.status).lineLimit(1).font(.caption2).foregroundStyle(.secondary) }
                            }.frame(height:12)
                        }
                    }
                    if secondary || tabs.headerTabs.count <= 1 {
                        Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                    }
                }.frame(minHeight:26).contentShape(Rectangle())
            }.contextMenu { PaneCommands(tab:tab,tabs:tabs) }
            .background(HandCursor()).help(channelHint).accessibilityLabel("Switch chats, " + name)
            .accessibilityValue(channelHint)
        }
    }

    private var channelHint: String {
        guard live, let stream = info?.stream else { return "Switch chats" }
        return [stream.liveSince,stream.viewersCount.map { $0.formatted() + " viewers" },"Switch chats"]
            .compactMap { $0 }.joined(separator:" · ")
    }

    @ViewBuilder private var audience: some View {
        if live, let stream = info?.stream {
            let viewers = stream.viewersCount?.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
            ViewThatFits(in:.horizontal) {
                if let start = stream.createdAt, let elapsed = ChannelInfo.Stream.uptime(from:start,at:Date()) {
                    Text([viewers,elapsed].compactMap { $0 }.joined(separator:" · ")).fixedSize()
                }
                Text(viewers ?? "Live")
            }
            .font(.system(size:10,weight:.medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        } else if stale || info != nil && !live {
            Text(stale ? "Unavailable" : "Offline").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var avatar: some View {
        Button { details.toggle() } label: {
                ChatThumbnail(tab:tab,size:25)
                .overlay(alignment: .bottomTrailing) {
                    if live { Circle().fill(.red).frame(width: 9,height: 9).overlay(Circle().stroke(.black,lineWidth:1)) }
                }
        }
        .buttonStyle(.plain)
        .background(HandCursor())
        .help("Channel details")
        .popover(isPresented: $details) {
            VStack(alignment:.leading,spacing:10) {
                HStack { ProviderIcon(name:"Twitch"); Text(name).font(.headline); Spacer(); Text("Twitch").foregroundStyle(.secondary) }
                if stale { Text("Unable to refresh stream details.") }
                else if let stream = info?.stream {
                    Text(stream.title ?? "Live on Twitch").fixedSize(horizontal:false,vertical:true)
                    if let category = stream.game?.displayName { Text(category).foregroundStyle(.secondary) }
                    if let count = stream.viewersCount { Label("\(count.formatted()) viewers",systemImage:"eye") }
                    if let start = stream.createdAt, start < Date() {
                        if let since = stream.liveSince { Label(since,systemImage:"clock") }
                        HStack { Text("Live for"); Text(start,style:.timer).monospacedDigit() }.foregroundStyle(.secondary)
                    }
                } else if info != nil { Text("Offline") }
                if modes.restricted {
                    Divider()
                    RoomRequirements(modes:modes)
                }
                Divider()
                Link("Open on Twitch",destination: URL(string:"https://www.twitch.tv/" + login)!)
            }.padding(16).frame(width:265,alignment:.leading)
        }
    }
}


private struct PaneCommands: View {
    @ObservedObject var tab: Controls
    @ObservedObject var tabs: Tabs
    @ObservedObject private var prefs = Preferences.shared
    var body: some View {
        Button("Find in chat…") { tabs.sheet = tab === tabs.split ? .findSecondary : .find }
        if let channel = tab.channel {
            SenderMenu(tab:tab)
            Toggle("Notify When Live",isOn:Binding(get:{ prefs.liveAlerts.contains(channel) },set:{ enabled in
                if !enabled { prefs.liveAlerts.removeAll { $0 == channel }; return }
                Task {
                    guard prefs.liveAlerts.count < 10 else {
                        tab.notice = "Remove a live alert in Settings → Notifications before adding another."
                        return
                    }
                    guard await ViewerAlerts.shared.enable() else {
                        tab.notice = "Allow DonoWall notifications in System Settings."
                        return
                    }
                    if !prefs.liveAlerts.contains(channel) { prefs.liveAlerts.append(channel) }
                }
            }))
            Button(prefs.muted.contains(channel) ? "Unmute mentions" : "Mute mentions") {
                if prefs.muted.contains(channel) { prefs.muted.removeAll { $0 == channel } }
                else { prefs.muted.append(channel); Mentions.shared.discard(channel) }
            }
            if tab.status != "Connected" {
                Text(tab.status)
                Button("Reconnect") { tab.guest.connect(tab) }
            }
            Button("Close chat") { tabs.close(tab) }
        } else {
            Text(tab.paused ? "Paused" : tab.status)
            Button(tab.paused ? "Resume replay" : "Pause replay") { tab.paused.toggle(); tab.transcript?.syncClock() }
            Picker("Messages per second",selection:$tab.rate) {
                ForEach([2,20,100,500],id:\.self) { Text(String($0)).tag($0) }
            }
        }
    }
}
