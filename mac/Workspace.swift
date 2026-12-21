import SwiftUI
// Explicit wrapper for Command Line Tools SDKs without the SwiftUI macro plugin.
typealias LocalState<T> = SwiftUI.State<T>

@MainActor
final class Tabs: ObservableObject {
    enum Sheet: String, Identifiable {
        case channel, commands, secondary, find, findSecondary, mentions
        var id: String { rawValue }
    }
    @Published var sheet: Sheet?
    @Published var all = [Controls()]
    @Published var index = 0
    var current: Controls { all[index] }
    weak var focusedPane: Controls?

    func closeCurrentChat() {
        if let split, focusedPane === split { close(split) }
        else { close(current) }
    }

    static func login(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://www.twitch.tv/", "https://twitch.tv/", "twitch.tv/", "#"] {
            if value.hasPrefix(prefix) { value.removeFirst(prefix.count); break }
        }
        if value.hasSuffix("/") { value.removeLast() }
        return value.range(of: "^[a-z0-9_]{1,25}$", options: .regularExpression) == nil ? nil : value
    }

    @Published private(set) var welcoming = false
    private var sleeping = false
    func sleepChanged(_ asleep: Bool) {
        guard asleep != sleeping else { return }
        sleeping = asleep
        for tab in all {
            if asleep { tab.transcript?.closeCard() }
            guard tab.channel != nil, tab.status != "Channel unavailable" else { continue }
            if asleep {
                tab.guest.stop()
                tab.status = "Sleeping"
            } else if tab.transcript != nil {
                tab.guest.connect(tab)
            }
        }
        update()
    }

    // A chat belongs to one workspace. Both panes keep their live transcript.
    @Published private var pairs: [UUID:Controls] = [:]
    var split: Controls? { pairs[current.id] }
    func companion(_ tab:Controls) -> Controls? { pairs[tab.id] }
    var groups: [Controls] {
        let secondary = Set(pairs.values.map(\.id))
        return all.filter { !secondary.contains($0.id) }
    }
    var headerTabs: [Controls] {
        groups.filter { $0.channel != nil || $0 === current || companion($0) != nil }
    }

    private func detach(_ tab:Controls) {
        pairs = pairs.filter { $0.key != tab.id && $0.value !== tab }
    }
    @Published var recent: [String] = []
    private let defaults = UserDefaults.standard
    private let testing = CommandLine.arguments.contains("--smoke-test")

    init() {
        if !testing {
            welcoming = defaults.object(forKey:"openChannels") == nil
            recent = defaults.stringArray(forKey: "recentChannels") ?? []
            for name in defaults.stringArray(forKey: "openChannels") ?? [] {
                if let channel = Self.login(name) { all.append(Controls(channel: channel)) }
            }
            index = min(all.count-1, max(0, defaults.integer(forKey: "currentTab")))
            let saved = defaults.dictionary(forKey:"chatPairs") as? [String:String]
                ?? defaults.string(forKey:"splitTitle").map { [current.title:$0] } ?? [:]
            var used = Set<UUID>()
            for first in all {
                guard let name = saved[first.title], let second = all.first(where:{ $0.title == name }),
                      second !== first, !used.contains(first.id), !used.contains(second.id) else { continue }
                pairs[first.id] = second
                used.formUnion([first.id,second.id])
            }
        }
        update()
    }

    func update() {
        for tab in all {
            tab.focusComposer = { [weak self,weak tab] in if tab?.active == true { self?.focusedPane = tab } }
            tab.switchBy = { [weak self] delta in self?.cycle(delta) }
            let active = !sleeping && !welcoming && (tab === current || tab === split)
            if tab.active != active { tab.active = active }
        }
        guard !testing, !welcoming else { return }
        let open = all.compactMap(\.channel)
        ChannelAvatars.shared.retain(recent:recent,open:open)
        defaults.set(open, forKey: "openChannels")
        defaults.set(index, forKey: "currentTab")
        var saved = [String:String]()
        for tab in all { saved[tab.title] = companion(tab)?.title }
        defaults.set(saved,forKey:"chatPairs")
        defaults.set(recent, forKey: "recentChannels")
    }

    func cycle(_ delta: Int) {
        let choices = headerTabs
        guard let i = choices.firstIndex(where:{ $0 === current }), choices.count > 1 else { return }
        select(choices[(i+delta+choices.count) % choices.count])
    }

    func select(_ tab: Controls) {
        guard let next = all.firstIndex(where: { $0 === tab }) else { return }
        welcoming = false
        focusedPane = tab
        if let first = all.first(where:{ pairs[$0.id] === tab }) {
            pairs[first.id] = nil
            pairs[tab.id] = first
        }
        index = next
        update()
    }

    func pin(_ tab: Controls?) {
        focusedPane = current
        pairs[current.id] = nil
        if let tab, tab !== current {
            detach(tab)
            pairs[current.id] = tab
        }
        update()
    }

    func display(_ tab: Controls, secondary: Bool) {
        if welcoming { select(tab) }
        else if secondary && tab !== current { pin(tab) }
        else if secondary, let second = split { select(second) }
        else { select(tab) }
    }

    func open(_ login: String, secondary: Bool = false) {
        guard let name = Self.login(login) else { return }
        recent = [name] + recent.filter { $0 != name }.prefix(11)
        if let tab = all.first(where: { $0.channel == name }) { display(tab,secondary:secondary); return }
        let tab = Controls(channel: name)
        all.append(tab)
        display(tab,secondary:secondary)
    }

    func close(_ tab: Controls) {
        guard tab.channel != nil else { return }
        let next = current === tab ? (split ?? groups.last(where: { $0 !== tab && $0.channel != nil }) ?? all[0]) : current
        tab.active = false
        Mentions.shared.discard(tab.channel)
        tab.guest.stop()
        tab.catalogTask?.cancel()
        detach(tab)
        index = 0
        all.removeAll { $0 === tab }
        select(next)
    }
}

private struct WindowControls: NSViewRepresentable {
    let tabs: Tabs
    let minimal: Bool
    let floating: Bool
    final class Host: NSView {
        weak var tabs: Tabs?
        var monitor: Any?
        var minimal = false
        var floating = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            NotificationCenter.default.removeObserver(self,name:NSWindow.didResizeNotification,object:nil)
            NotificationCenter.default.removeObserver(self,name:NSWindow.didExitFullScreenNotification,object:nil)
            guard let window else { return }
            for name in [NSWindow.didResizeNotification,NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self,selector:#selector(scheduleAlignment),name:name,object:window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.keyDown]) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, let tabs = self.tabs, tabs.sheet == nil else { return event }
                if event.type == .leftMouseDown, let pane = tabs.split {
                    let location = event.locationInWindow
                    let size = window.contentView?.bounds.size ?? .zero
                    let second = size.width >= 620 ? location.x > size.width/2 : location.y < size.height/2
                    tabs.focusedPane = second ? pane : tabs.current
                } else if event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "w",
                          event.modifierFlags.intersection([.command,.option,.shift,.control]) == .command {
                    if !event.isARepeat { tabs.closeCurrentChat() }
                    return nil
                }
                return event
            }
            apply()
        }
        @objc private func scheduleAlignment() {
            // AppKit lays out the title bar separately from the SwiftUI header.
            DispatchQueue.main.async { [weak self] in self?.alignButtons() }
        }

        private func alignButtons() {
            guard !minimal, tabs?.welcoming == false, let window,
                  !window.styleMask.contains(.fullScreen), let content = window.contentView else { return }
            let center = content.convert(content.bounds,to:nil).maxY - ChannelIdentity.height/2
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind), let parent = button.superview else { continue }
                let y = parent.convert(NSPoint(x:0,y:center),from:nil).y - button.frame.height/2
                if abs(button.frame.minY-y) > 0.01 {
                    button.setFrameOrigin(NSPoint(x:button.frame.minX,y:y))
                }
            }
        }

        func apply() {
            guard let window else { return }
            if !CommandLine.arguments.contains("--smoke-test") {
                window.level = floating ? .floating : .normal
            }
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = minimal
            }
            scheduleAlignment()
        }
    }
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) {
        view.tabs = tabs
        view.minimal = minimal
        view.floating = floating
        view.apply()
    }
}

struct Workspace: View {
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject var tabs: Tabs
    var body: some View {
        VStack(spacing: 0) {
            if tabs.welcoming { Welcome(tabs:tabs) } else { panes }
        }.frame(minWidth: 300, minHeight: tabs.split == nil ? 320 : 500)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in tabs.sleepChanged(true) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in tabs.sleepChanged(false) }
        .background(WindowControls(tabs:tabs,minimal: prefs.minimal && !tabs.welcoming, floating: prefs.floating))
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $tabs.sheet) { choice in
            sheet(choice)
        }
    }

    private var panes: some View {
        GeometryReader { proxy in
            let split = tabs.split != nil
            let wide = proxy.size.width >= 620
            let w = split && wide ? (proxy.size.width-1)/2 : proxy.size.width
            let h = split && !wide ? (proxy.size.height-1)/2 : proxy.size.height
            ZStack(alignment: .topLeading) {
                ForEach(tabs.all) { tab in
                    let second = tab === tabs.split
                    let visible = tab === tabs.current || second
                    VStack(spacing: 0) {
                        if visible && !prefs.minimal {
                            ChannelIdentity(tab: tab,tabs: tabs,wide:wide)
                                .padding(.leading, second ? 0 : 68)
                            Divider()
                        }
                        ChatPane(controls: tab)
                    }
                    .frame(width: max(1,w),height: max(1,h))
                    .overlay(alignment:.leading) { if second && wide { Divider() } }
                    .offset(x: second && wide ? w+1 : 0, y: second && !wide ? h+1 : 0)
                    .opacity(visible ? 1 : 0).allowsHitTesting(visible).accessibilityHidden(!visible)
                }
            }
        }
    }

    @ViewBuilder private func sheet(_ choice: Tabs.Sheet) -> some View {
        if choice == .mentions { MentionsView(tabs: tabs) }
        else if choice == .find || choice == .findSecondary {
            FindMessages(tab: choice == .findSecondary ? tabs.split ?? tabs.current : tabs.current)
        } else {
            Palette(tabs: tabs, adding: choice != .commands, secondary: choice == .secondary)
        }
    }
}

struct Palette: View {
    @ObservedObject var tabs: Tabs
    @LocalState var adding: Bool
    let secondary: Bool
    @LocalState private var query = ""
    @LocalState private var selected = 0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    struct Action {
        let name: String
        let symbol: String
        let channel: String?
        let hint: String
        let run: () -> Void
        init(_ name: String, _ symbol: String, _ hint: String = "", channel:String? = nil, run: @escaping () -> Void) {
            self.name = name; self.symbol = symbol; self.channel = channel; self.hint = hint; self.run = run
        }
    }
    private var actions: [Action] {
        var choices: [Action] = []
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let login = Tabs.login(term)
        let channels = tabs.all.filter { $0.channel != nil && (term.isEmpty || $0.title.localizedCaseInsensitiveContains(login ?? term)) }
        for tab in channels where tab !== tabs.current || secondary || !term.isEmpty {
            let hint = tab === tabs.current ? "Current" : tab === tabs.split ? "Split" : "Open"
            choices.append(Action(tab.title, "number", hint,channel:tab.channel) { tabs.display(tab, secondary: secondary); dismiss() })
        }
        let recent = tabs.recent.filter { name in
            !tabs.all.contains { $0.channel == name } && (term.isEmpty || name.localizedCaseInsensitiveContains(login ?? term))
        }
        for name in recent.prefix(adding || !term.isEmpty ? 12 : 2) {
            choices.append(Action("#" + name, "clock", "Recent",channel:name) { tabs.open(name, secondary: secondary); dismiss() })
        }
        if let login, !channels.contains(where: { $0.channel == login }), !recent.contains(login) {
            choices.append(Action("Open #" + login, "plus", "Twitch") { tabs.open(login, secondary:secondary); dismiss() })
        }
        if !adding {
            var commands: [Action] = []
            commands.append(Action("Open channel", "plus", "⌘T") { adding = true; query = ""; selected = 0; focused = true })
            commands.append(Action("Mentions", "at", "⇧⌘I") { tabs.sheet = .mentions })
            commands.append(Action("Find in chat", "magnifyingglass", "⌘F") { tabs.sheet = .find })
            if tabs.current.channel != nil {
                commands.append(Action("Switch to Replay", "play.circle") { tabs.select(tabs.all[0]); dismiss() })
            }
            commands.append(Action(Preferences.shared.minimal ? "Exit minimal mode" : "Minimal mode", "rectangle.dashed", "⇧⌘M") {
                dismiss()
                Preferences.shared.minimal.toggle()
            })
            commands.append(Action(Preferences.shared.floating ? "Disable always on top" : "Keep chat on top", "pin") {
                Preferences.shared.floating.toggle()
                dismiss()
            })
            commands.append(Action("Twitch account…", "person.crop.circle") { dismiss(); Preferences.shared.section = 1; openSettings() })
            commands.append(Action("Chat settings…", "gearshape", "⌘,") { dismiss(); Preferences.shared.section = 0; openSettings() })
            for tab in tabs.all where tab !== tabs.current {
                commands.append(Action("Split with " + tab.title, "rectangle.split.2x1") { tabs.pin(tab); dismiss() })
            }
            if tabs.split != nil { commands.append(Action("Close split", "rectangle") { tabs.pin(nil); dismiss() }) }
            commands.append(Action("Jump to latest", "arrow.down") { tabs.current.transcript?.jump(); dismiss() })
            if tabs.current.channel != nil {
                commands.append(Action("Reconnect channel", "arrow.clockwise") { tabs.current.guest.connect(tabs.current); dismiss() })
                commands.append(Action("Close current tab", "xmark") { tabs.close(tabs.current); dismiss() })
            } else {
                commands.append(Action(tabs.current.paused ? "Resume replay" : "Pause replay", "playpause") {
                    tabs.current.paused.toggle(); tabs.current.transcript?.syncClock(); dismiss()
                })
            }
            commands = commands.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }
            if choices.isEmpty || (!term.isEmpty && channels.isEmpty && recent.isEmpty && !term.hasPrefix("#")) {
                choices = commands + choices
            } else if term.isEmpty {
                choices.insert(commands.removeFirst(), at: 0)
                choices += commands
            } else {
                choices += commands
            }
        }
        if let login, let exact = choices.firstIndex(where: { $0.name == "#" + login }) {
            choices.insert(choices.remove(at: exact), at: 0)
        }
        return choices
    }

    var body: some View {
        let items = actions
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: adding ? "number" : "magnifyingglass").foregroundStyle(.secondary)
                TextField(adding ? "Channel name or Twitch URL" : "Search commands or type #channel", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if items.indices.contains(selected) { items[selected].run() } }
                    .onChange(of: query) { selected = 0 }
                    .onKeyPress(.downArrow) { selected = min(selected+1, max(0,items.count-1)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(0,selected-1); return .handled }
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).background(HandCursor()).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Dismiss")
            }.padding(6)
            Divider()
            if items.isEmpty {
                Text(adding && query.isEmpty ? "Enter a Twitch channel to start reading." : "Try a channel name with letters, numbers or underscores.")
                    .foregroundStyle(.secondary).padding(8)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                                Button(action: item.run) {
                                    HStack {
                                        if let login = item.channel {
                                            ChannelPicture(login:login,size:20)
                                        } else {
                                            Image(systemName:item.symbol).foregroundStyle(.secondary).frame(width:20)
                                        }
                                        Text(item.name).lineLimit(1)
                                        Spacer()
                                        if !item.hint.isEmpty { Text(item.hint).font(.caption).foregroundStyle(.secondary).fixedSize() }
                                        Image(systemName:"return").font(.caption).foregroundStyle(.secondary).opacity(i == selected ? 1 : 0)
                                    }.padding(.horizontal,9).frame(height:35).contentShape(Rectangle())
                                }.buttonStyle(.plain).background(HandCursor())
                                    .background(.primary.opacity(i == selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
                                    .onHover { if $0 { selected = i } }
                                    .id(i)
                            }
                        }
                    }.frame(height: CGFloat(min(items.count, 6)) * 37)
                    .onChange(of: selected) { _, i in proxy.scrollTo(i) }
                }
            }
        }.padding(9).frame(minWidth: 280, idealWidth: 420)
            .onAppear { focused = true }
    }
}

private struct Welcome: View {
    @ObservedObject var tabs: Tabs
    @ObservedObject private var accounts = Accounts.shared
    @LocalState private var channel = ""
    @FocusState private var focused: Bool
    @Environment(\.openSettings) private var openSettings
    private func join() {
        if let login = Tabs.login(channel) { tabs.open(login) }
    }
    var body: some View {
        VStack(spacing:14) {
            ProviderIcon(name:"Twitch",size:32)
            Text("Open a chat").font(.title.bold())
            TextField("Channel name or Twitch URL",text:$channel)
                .textFieldStyle(.roundedBorder).focused($focused).onSubmit(join)
            if !channel.isEmpty && Tabs.login(channel) == nil {
                Text("Try a channel name like #sideshow.").font(.caption).foregroundStyle(.secondary)
            }
            Button { join(); tabs.current.choose(nil) } label: { Text("Read as guest").frame(maxWidth:.infinity) }
                .buttonStyle(.borderedProminent).disabled(Tabs.login(channel) == nil)
            if let account = accounts.saved.first(where: { !$0.login.isEmpty }) {
                Button {
                    join()
                    tabs.current.choose(account)
                } label: { Text("Join as " + account.login).frame(maxWidth:.infinity) }
                .disabled(Tabs.login(channel) == nil)
            } else {
                Button {
                    if Tabs.login(channel) != nil { join() }
                    accounts.beginConnection(for: tabs.current.channel == nil ? nil : tabs.current)
                    openSettings()
                } label: { Text("Connect Twitch to send messages").frame(maxWidth:.infinity) }
            }
            Button("Try a replay") { tabs.select(tabs.all[0]) }.buttonStyle(.link)
        }.controlSize(.large).frame(maxWidth:300).padding(.horizontal,20)
            .frame(maxWidth:.infinity,maxHeight:.infinity).onAppear { focused = true }
    }
}
