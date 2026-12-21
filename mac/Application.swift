import SwiftUI
import AppKit
import UserNotifications

@main
struct DonoWall: App {
    @StateObject private var tabs = Tabs()
    @NSApplicationDelegateAdaptor(Launch.self) var launch
    var body: some Scene {
        Window("DonoWall", id: "main") {
            Workspace(tabs:tabs).preferredColorScheme(.dark)
        }
        .defaultSize(width: 640, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu("Chat") {
                Button("Commands…") { tabs.sheet = .commands }.keyboardShortcut("k")
                Button("Open channel…") { tabs.sheet = .channel }.keyboardShortcut("t")
                Button("Mentions…") { tabs.sheet = .mentions }.keyboardShortcut("i", modifiers:[.command,.shift])
                Button("Find in chat…") { tabs.sheet = .find }.keyboardShortcut("f").disabled(tabs.welcoming)
                Button("Previous chat") { tabs.cycle(-1) }.keyboardShortcut("[", modifiers:[.command,.shift]).disabled(tabs.headerTabs.count < 2)
                Button("Next chat") { tabs.cycle(1) }.keyboardShortcut("]", modifiers:[.command,.shift]).disabled(tabs.headerTabs.count < 2)
                Divider()
                Button("Toggle Minimal Mode") { Preferences.shared.minimal.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        Settings { PreferencesView() }.windowStyle(.hiddenTitleBar)
    }
}

class Launch: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--smoke-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                if !NSApp.windows.contains(where: { $0.isVisible }) {
                    print("FAIL no visible test window")
                    exit(1)
                }
            }
        }
        if !CommandLine.arguments.contains("--smoke-test") {
            UNUserNotificationCenter.current().delegate = ViewerAlerts.shared
            Accounts.shared.restore()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class Controls: ObservableObject, Identifiable {
    let id = UUID()
    let guest = Guest()
    @Published var channelInfo: ChannelInfo? {
        didSet { if let channel { ChannelAvatars.shared.refresh(channel,url:channelInfo?.logo) } }
    }
    @Published var infoStale = false
    var focusComposer: (() -> Void)?
    var switchBy: ((Int) -> Void)?
    var roomID: String?
    @Published private(set) var senderID: String?
    var watchedLogin: String? {
        let login = Accounts.shared.selected(senderID)?.login.lowercased() ?? Preferences.shared.rules.watch
        return login.isEmpty ? nil : login
    }
    @Published var modes = RoomModes()
    @Published var notice = ""
    @Published var emoteLoadFailed = false
    @Published var reply: ChatMessage?
    private(set) var senderGeneration = 0
    private var hasSenderChoice = false
    func useDefaultSender(_ account: Account?) {
        guard !hasSenderChoice, let account else { return }
        choose(account)
    }
    func choose(_ account: Account?) {
        guard let channel else { return }
        if Accounts.shared.requestingTab === self { Accounts.shared.requestingTab = nil }
        guard !hasSenderChoice || senderID != account?.id else { return }
        hasSenderChoice = true
        senderGeneration += 1
        insertMention = nil
        reply = nil
        Mentions.shared.discard(channel)
        senderID = account?.id
        UserDefaults.standard.set(senderID ?? "", forKey: "sender." + channel)
    }
    @Published var catalog = Catalog()
    var catalogTask: Task<Void, Never>?
    let channel: String?
    var title: String { channel.map { "#" + $0 } ?? "Replay" }
    func loadCatalog(_ id: String) {
        guard id.utf8.count <= 24, !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
        roomID = id
        catalogTask?.cancel()
        catalog = Catalog()
        emoteLoadFailed = false
        catalogTask = Task { [weak self] in
            async let room = Catalog.fetch(id)
            var set = await Catalog.globals.value
            set.merge(await room)
            if let badges = await Accounts.shared.selected(self?.senderID)?.badges(id) { set.merge(badges) }
            guard !Task.isCancelled, let self else { return }
            catalog = set
            transcript?.apply(set)
            guard let account = Accounts.shared.selected(senderID), account.permissions.contains("user:read:emotes") else { return }
            do {
                let available = try await account.availableEmotes(id)
                guard !Task.isCancelled, senderID == account.id else { return }
                set.merge(available)
                catalog = set
            } catch { if !Task.isCancelled { emoteLoadFailed = true } }
        }
    }

    var active = true {
        didSet { transcript?.syncClock() }
    }
    init(channel: String? = nil) {
        self.channel = channel
        if let channel {
            status = "Connecting…"
            if let stored = UserDefaults.standard.string(forKey: "sender." + channel) {
                hasSenderChoice = true
                senderID = stored.isEmpty ? nil : stored
            }
        }
    }
    @Published var insertMention: String?
    @Published var hasMessages = false
    @Published var rate = 2
    @Published var paused = false
    @Published var following = true
    @Published var hasEarlierRows = false
    @Published var status = "Starting replay"
    weak var transcript: Transcript?
}

struct ChatPane: View {
    @ObservedObject var controls: Controls
    @ObservedObject var accounts = Accounts.shared
    @ObservedObject var prefs = Preferences.shared
    @LocalState private var composerHeight: CGFloat = 42
    private var inset: CGFloat {
        !prefs.minimal && controls.channel != nil && accounts.selected(controls.senderID) != nil ? composerHeight : 0
    }
    private var edgeColor: Color { Color(nsColor:Transcript.background) }

    var body: some View {
        VStack(spacing: 0) {
            TranscriptHost(controls:controls,composerInset:inset)
                .overlay(alignment:.top) {
                    if !prefs.minimal && controls.hasEarlierRows {
                        LinearGradient(colors:[edgeColor.opacity(0.9),edgeColor.opacity(0)],startPoint:.top,endPoint:.bottom)
                            .frame(height:13).allowsHitTesting(false)
                    }
                }
                .overlay {
                    if let channel = controls.channel, !controls.hasMessages {
                        VStack(spacing: 12) {
                            Text("#" + channel).font(.headline)
                            Text(controls.status == "Connected" ? "Waiting for new messages…" : controls.status).foregroundStyle(.secondary)
                            if controls.status != "Connecting…" && controls.status != "Connected" {
                                Button("Reconnect") { controls.guest.connect(controls) }
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    VStack(spacing:8) {
                        if !controls.following {
                            if #available(macOS 26.0, *) {
                                jumpButton.buttonStyle(.glass)
                            } else {
                                jumpButton.buttonStyle(.borderedProminent)
                            }
                        }
                        if controls.channel != nil && !prefs.minimal && accounts.selected(controls.senderID) == nil {
                            SenderButton(tab:controls)
                        }
                    }
                    .padding(14).padding(.bottom,inset)
                }
                .overlay(alignment:.bottom) {
                    if controls.channel != nil, let sender = accounts.selected(controls.senderID) {
                        Composer(tab:controls,account:sender).id(sender.id)
                            .background {
                                LinearGradient(stops:[
                                    .init(color:edgeColor.opacity(0),location:0),
                                    .init(color:edgeColor.opacity(0.76),location:0.34),
                                    .init(color:edgeColor,location:1)
                                ],startPoint:.top,endPoint:.bottom).allowsHitTesting(false)
                            }
                            .onGeometryChange(for:CGFloat.self) { ceil($0.size.height) } action: { composerHeight = $0 }
                            .opacity(prefs.minimal ? 0 : 1).allowsHitTesting(!prefs.minimal)
                            .disabled(prefs.minimal).accessibilityHidden(prefs.minimal)
                    }
                }
            if !controls.notice.isEmpty && !prefs.minimal {
                HStack {
                    Text(controls.notice).font(.caption).lineLimit(3)
                    Spacer()
                    Button { controls.notice = "" } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(8).background(.thinMaterial)
            }
        }
        .onChange(of: accounts.soleSender?.id,initial:true) { _,_ in
            controls.useDefaultSender(accounts.soleSender)
        }
        .onChange(of: accounts.selected(controls.senderID)?.permissions) { _,_ in
            if let id = controls.roomID { controls.loadCatalog(id) }
        }
        .onChange(of: accounts.selected(controls.senderID)?.id) { _,_ in
            controls.insertMention = nil
            controls.reply = nil
            Mentions.shared.discard(controls.channel)
            controls.transcript?.needsDisplay = true
            if let id = controls.roomID { controls.loadCatalog(id) }
        }
    }

    private var jumpButton: some View {
        Button { controls.transcript?.jump() } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .background(HandCursor())
        .help("Jump to latest")
        .accessibilityLabel("Jump to latest")
    }
}

struct TranscriptHost: NSViewRepresentable {
    let controls: Controls
    let composerInset: CGFloat
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ChatScrollView()
        scroll.hasVerticalScroller = true
        scroll.verticalScrollElasticity = .automatic
        scroll.backgroundColor = Transcript.background
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        let transcript = Transcript(controls)
        controls.transcript = transcript
        scroll.documentView = transcript
        transcript.install(scroll)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? Transcript)?.setComposerInset(composerInset)
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        if let transcript = scroll.documentView as? Transcript {
            transcript.stop()
            transcript.cancelHistory()
            transcript.controls.guest.stop()
        }
    }
}
