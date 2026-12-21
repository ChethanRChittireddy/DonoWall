import SwiftUI
import AppKit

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
                Button("Find in chat…") { tabs.sheet = .find }.keyboardShortcut("f")
                Button("Previous chat") { tabs.cycle(-1) }.keyboardShortcut("[", modifiers:[.command,.shift])
                Button("Next chat") { tabs.cycle(1) }.keyboardShortcut("]", modifiers:[.command,.shift])
                Button("Pause or resume replay") {
                    let tab = tabs.all[0]
                    tab.paused.toggle()
                    tab.transcript?.syncClock()
                }.keyboardShortcut("p")
                Divider()
                Button("Toggle Minimal Mode") { Preferences.shared.minimal.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        Settings { PreferencesView() }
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
        if !CommandLine.arguments.contains("--smoke-test") { Accounts.shared.restore() }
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
    @Published var slowSeconds = 0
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
        catalogTask = Task { [weak self] in
            async let room = Catalog.fetch(id)
            var set = await Catalog.globals.value
            set.merge(await room)
            if let badges = await Accounts.shared.selected(self?.senderID)?.badges(id) { set.merge(badges) }
            guard !Task.isCancelled, let self else { return }
            catalog = set
            transcript?.apply(set)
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
    @Published var status = "Starting replay"
    weak var transcript: Transcript?
}

struct ChatPane: View {
    @ObservedObject var controls: Controls
    @ObservedObject var accounts = Accounts.shared
    @ObservedObject var prefs = Preferences.shared
    var body: some View {
        VStack(spacing: 0) {
            TranscriptHost(controls: controls)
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
                    .padding(14)
                }
            if controls.channel != nil {
                VStack(spacing: 0) {
                    if let sender = accounts.selected(controls.senderID) {
                        Divider()
                        Composer(tab: controls, account: sender).id(sender.id)
                    }
                }
                .frame(height: prefs.minimal ? 0 : nil)
                .clipped().disabled(prefs.minimal).accessibilityHidden(prefs.minimal)
            }
        }
        .onChange(of: accounts.soleSender?.id,initial:true) { _,_ in
            controls.useDefaultSender(accounts.soleSender)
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
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        if let transcript = scroll.documentView as? Transcript {
            transcript.stop()
            transcript.cancelHistory()
            transcript.controls.guest.stop()
        }
    }
}
