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
    @Published var all = [Controls]()
    @Published var index = 0
    // Empty windows have no transcript, socket or tab in the switcher.
    private lazy var emptySelection = Controls()
    var current: Controls { all.indices.contains(index) ? all[index] : emptySelection }
    weak var focusedPane: Controls?

    var focusedChat: Controls {
        if let split, focusedPane === split { return split }
        return current
    }

    func closeCurrentChat() {
        close(focusedChat)
    }

    static func login(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://www.twitch.tv/", "https://twitch.tv/", "twitch.tv/", "#"] {
            if value.hasPrefix(prefix) { value.removeFirst(prefix.count); break }
        }
        if value.hasSuffix("/") { value.removeLast() }
        return value.range(of: "^[a-z0-9_]{1,25}$", options: .regularExpression) == nil ? nil : value
    }

    var welcoming: Bool { all.isEmpty }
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

    init(replay:Bool = CommandLine.arguments.contains("--smoke-test")) {
        if testing {
            if replay { all.append(Controls()) }
        } else {
            recent = defaults.stringArray(forKey: "recentChannels") ?? []
            for name in defaults.stringArray(forKey: "openChannels") ?? [] {
                if let channel = Self.login(name) { all.append(Controls(channel: channel)) }
            }
            // Previous builds stored a tab offset including Replay at position zero.
            let legacy = min(all.count, max(1,defaults.integer(forKey:"currentTab")))
            index = all.firstIndex { $0.channel == defaults.string(forKey:"selectedChannel") } ?? max(0,legacy-1)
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
        guard !testing else { return }
        let open = all.compactMap(\.channel)
        ChannelAvatars.shared.retain(recent:recent,open:open)
        defaults.set(open, forKey: "openChannels")
        defaults.set(current.channel,forKey:"selectedChannel")
        defaults.removeObject(forKey:"currentTab")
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
        if all.count == 1 { select(tab) }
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
        let next = current === tab ? (split ?? groups.last(where: { $0 !== tab })) : current
        tab.active = false
        Mentions.shared.discard(tab.channel)
        tab.guest.stop()
        tab.catalogTask?.cancel()
        detach(tab)
        index = 0
        all.removeAll { $0 === tab }
        if let next { select(next) }
        else {
            focusedPane = nil
            update()
        }
    }
}

// AppKit can reposition the standard buttons independently of SwiftUI layout.
// Only the actual primary header supplies a centerline, including in split view.
struct WindowButtonGuide: NSViewRepresentable {
    var leading: CGFloat? = nil

    final class Guide: NSView {
        var leading: CGFloat?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification,
                         NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didExitFullScreenNotification] {
                center.removeObserver(self,name:name,object:nil)
                if let window {
                    center.addObserver(self,selector:#selector(align),name:name,object:window)
                }
            }
            DispatchQueue.main.async { [weak self] in self?.align() }
        }

        override func layout() {
            super.layout()
            align()
        }

        @objc func align() {
            guard let window, window.isVisible, !window.styleMask.contains(.fullScreen),
                  bounds.height > 0, let close = window.standardWindowButton(.closeButton),
                  !close.isHidden else { return }
            let y = convert(bounds,to:nil).midY
            let current = close.convert(close.bounds,to:nil)
            let dx = leading.map { $0 - current.midX } ?? 0
            guard abs(current.midY - y) > 0.25 || abs(dx) > 0.25 else { return }
            for kind in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
                guard let button = window.standardWindowButton(kind), let parent = button.superview else { continue }
                let x = button.convert(button.bounds,to:nil).midX + dx
                let target = parent.convert(NSPoint(x:x,y:y),from:nil)
                button.setFrameOrigin(NSPoint(x:target.x-button.frame.width/2,y:target.y-button.frame.height/2))
            }
        }
    }
    func makeNSView(context:Context) -> Guide { Guide() }
    func updateNSView(_ view:Guide,context:Context) { view.leading = leading }
}

private struct WindowControls: NSViewRepresentable {
    let tabs: Tabs
    let minimal: Bool
    let floating: Bool
    let overlay: Bool
    final class Host: NSView {
        weak var tabs: Tabs?
        var monitor: Any?
        var minimal = false
        var floating = false
        var overlay = false
        var savedWindow: (NSColor,Bool,Bool,NSWindow.CollectionBehavior)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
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
        func apply() {
            guard let window else { return }
            if !CommandLine.arguments.contains("--smoke-test") {
                window.level = overlay || floating ? .floating : .normal
            }
            if overlay && savedWindow == nil {
                savedWindow = (window.backgroundColor,window.isOpaque,window.titlebarAppearsTransparent,window.collectionBehavior)
                if window.firstResponder is DraftTextView { window.makeFirstResponder(nil) }
                window.isOpaque = false
                window.backgroundColor = .clear
                window.titlebarAppearsTransparent = true
                var behavior = window.collectionBehavior
                behavior.remove([.fullScreenPrimary,.fullScreenNone,.moveToActiveSpace])
                behavior.formUnion([.fullScreenAuxiliary,.canJoinAllSpaces])
                window.collectionBehavior = behavior
            } else if !overlay, let saved = savedWindow {
                window.backgroundColor = saved.0
                window.isOpaque = saved.1
                window.titlebarAppearsTransparent = saved.2
                window.collectionBehavior = saved.3
                savedWindow = nil
            }
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = minimal
            }
        }
    }
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) {
        view.tabs = tabs
        guard view.minimal != minimal || view.floating != floating || view.overlay != overlay else { return }
        view.minimal = minimal
        view.floating = floating
        view.overlay = overlay
        view.apply()
    }
}

struct Workspace: View {
    @Environment(\.colorScheme) private var scheme
    private var overlay: Bool { prefs.overlay && !tabs.welcoming }
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject var tabs: Tabs
    var body: some View {
        VStack(spacing: 0) {
            if tabs.welcoming {
                Welcome(tabs:tabs)
                    .overlay(alignment:.top) { WindowButtonGuide().frame(height:ChannelIdentity.height) }
            } else { panes }
        }.frame(minWidth: 300, minHeight: tabs.split == nil ? 320 : 500)
        .onAppear { ViewerAlerts.shared.tabs = tabs }
        .task(id:prefs.liveAlerts) { await ViewerAlerts.shared.monitor(prefs.liveAlerts) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in tabs.sleepChanged(true) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in tabs.sleepChanged(false) }
        .background {
            if overlay {
                OverlaySurface(prefs:prefs).allowsHitTesting(false)
            }
        }
        .background(WindowControls(tabs:tabs,minimal:prefs.minimal && !tabs.welcoming,floating:prefs.floating,overlay:overlay))
        .onChange(of:scheme) { _,_ in if prefs.theme == .auto { prefs.refreshPalette() } }
        .onChange(of:tabs.welcoming) { _,empty in if empty { prefs.overlay = false } }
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
                if split {
                    Rectangle().fill(.separator)
                        .frame(width:wide ? 1 : w,height:wide ? h : 1)
                        .offset(x:wide ? w : 0,y:wide ? 0 : h)
                        .allowsHitTesting(false)
                }
                ForEach(tabs.all) { tab in
                    let second = tab === tabs.split
                    let visible = tab === tabs.current || second
                    VStack(spacing: 0) {
                        if visible && !prefs.minimal {
                            ChannelIdentity(tab: tab,tabs: tabs,wide:wide)
                                .padding(.leading, second ? 0 : 68)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background { ChannelBarSurface(palette: prefs.palette) }
                                .background { if !second { WindowButtonGuide() } }
                        }
                        ChatPane(controls: tab)
                    }
                    .frame(width: max(1,w),height: max(1,h))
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
    @ObservedObject private var accounts = Accounts.shared
    @StateObject private var directory = ChannelDirectory()
    @LocalState private var browseID: String?
    private var browser: Account? {
        guard adding else { return nil }
        return accounts.selected(browseID ?? tabs.current.senderID) ?? accounts.soleSender
    }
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
    private func openChannel(_ login:String,secondary:Bool) {
        tabs.open(login,secondary:secondary)
        // Search and live follows may already know the photo before stream metadata arrives.
        if let url = directory.photos[login] {
            ChannelAvatars.shared.refresh(login,url:url)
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
        if adding {
            let existing = Set(tabs.all.compactMap(\.channel))
            for stream in directory.live where !existing.contains(stream.user_login) &&
                (term.isEmpty || stream.user_login.contains(login ?? term.lowercased())) {
                let name = stream.user_login
                choices.append(Action("#" + name,"dot.radiowaves.left.and.right","Live",channel:name) {
                    openChannel(name,secondary:secondary); dismiss()
                })
            }
        }
        let listed = Set(choices.compactMap(\.channel))
        let recent = tabs.recent.filter { name in
            !listed.contains(name) &&
            !tabs.all.contains { $0.channel == name } && (term.isEmpty || name.localizedCaseInsensitiveContains(login ?? term))
        }
        for name in recent.prefix(adding || !term.isEmpty ? 12 : 2) {
            choices.append(Action("#" + name, "clock", "Recent",channel:name) { openChannel(name, secondary: secondary); dismiss() })
        }
        if let login, !listed.contains(login), !recent.contains(login) {
            choices.append(Action("Open #" + login, "plus", "Twitch", channel:login) { openChannel(login, secondary:secondary); dismiss() })
        }
        if adding, !term.isEmpty {
            for name in directory.matches where !choices.contains(where:{ $0.channel == name }) {
                choices.append(Action("#" + name,"number","Twitch",channel:name) {
                    openChannel(name,secondary:secondary); dismiss()
                })
            }
        }
        if !adding {
            var commands: [Action] = []
            commands.append(Action("Open channel", "plus", "⌘T") { adding = true; query = ""; selected = 0; focused = true })
            commands.append(Action("Mentions", "at", "⇧⌘I") { tabs.sheet = .mentions })
            if !tabs.welcoming {
                commands.append(Action("Find in chat", "magnifyingglass", "⌘F") { tabs.sheet = .find })
            }
            if !tabs.welcoming {
                commands.append(Action(Preferences.shared.overlay ? "Exit overlay mode" : "Overlay mode","rectangle.on.rectangle","⌥⌘O") {
                    dismiss()
                    Preferences.shared.overlay.toggle()
                })
            }
            commands.append(Action("Themes…","paintpalette") { dismiss(); Preferences.shared.section = 6; openSettings() })
            commands.append(Action(Preferences.shared.minimal ? "Exit minimal mode" : "Minimal mode", "rectangle.dashed", "⇧⌘M") {
                dismiss()
                Preferences.shared.minimal.toggle()
            })
            commands.append(Action(Preferences.shared.floating ? "Disable always on top" : "Keep chat on top", "pin") {
                Preferences.shared.floating.toggle()
                dismiss()
            })
            commands.append(Action("Connections…", "person.crop.circle", "Twitch") { dismiss(); Preferences.shared.section = 1; openSettings() })
            commands.append(Action("Chat settings…", "gearshape", "⌘,") { dismiss(); Preferences.shared.section = 0; openSettings() })
            for tab in tabs.all where tab !== tabs.current {
                commands.append(Action("Split with " + tab.title, "rectangle.split.2x1") { tabs.pin(tab); dismiss() })
            }
            if tabs.split != nil { commands.append(Action("Close split", "rectangle") { tabs.pin(nil); dismiss() }) }
            if tabs.current.channel != nil {
                commands.append(Action("Jump to latest", "arrow.down") { tabs.current.transcript?.jump(); dismiss() })
                commands.append(Action("Reconnect channel", "arrow.clockwise") { tabs.current.guest.connect(tabs.current); dismiss() })
                commands.append(Action("Close current tab", "xmark") { tabs.close(tabs.current); dismiss() })
            }
            commands = commands.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.hint.localizedCaseInsensitiveContains(term) }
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

    private func result(_ item:Action,selected:Bool) -> some View {
        let stream = directory.live.first { $0.user_login == item.channel }
        return HStack(spacing:8) {
            if let login = item.channel {
                if let url = directory.photos[login] {
                    AsyncImage(url:ChannelAvatars.smallURL(url)) { image in image.resizable().scaledToFill() }
                        placeholder: { ChannelPicture(login:login,size:22) }
                        .frame(width:22,height:22).clipShape(Circle())
                } else { ChannelPicture(login:login,size:22) }
            } else { Image(systemName:item.symbol).foregroundStyle(.secondary).frame(width:22) }
            VStack(alignment:.leading,spacing:1) {
                Text(item.name).lineLimit(1)
                if let stream, !stream.game_name.isEmpty {
                    Text(stream.game_name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength:0)
            if let stream {
                Circle().fill(.red).frame(width:6,height:6)
                Text(stream.viewer_count.formatted(.number.notation(.compactName))).font(.caption).monospacedDigit()
            } else if !item.hint.isEmpty { Text(item.hint).font(.caption).foregroundStyle(.secondary) }
            Image(systemName:"return").font(.caption).foregroundStyle(.secondary).opacity(selected ? 1 : 0)
        }.padding(.horizontal,8).frame(height:35).contentShape(Rectangle())
    }

    private func searchBar(_ items:[Action]) -> some View {
            HStack {
                Image(systemName: adding ? "number" : "magnifyingglass").foregroundStyle(.secondary)
                TextField(adding ? "Channel name or Twitch URL" : "Search commands or type #channel", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if items.indices.contains(selected) { items[selected].run() } }
                    .onKeyPress(.return,phases:.down) { press in
                        guard items.indices.contains(selected) else { return .ignored }
                        if press.modifiers.contains(.option), let name = items[selected].channel, name != tabs.current.channel {
                            openChannel(name,secondary:true)
                            dismiss()
                        } else { items[selected].run() }
                        return .handled
                    }
                    .onChange(of: query) { selected = 0 }
                    .onKeyPress(.downArrow) { selected = min(selected+1, max(0,items.count-1)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(0,selected-1); return .handled }
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).background(HandCursor()).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Dismiss")
            }.padding(6)
    }

    var body: some View {
        let items = actions
        VStack(alignment: .leading, spacing: 6) {
            searchBar(items)
            Divider()
            if adding && (!directory.status.isEmpty || accounts.saved.count > 1) {
                HStack {
                    Text(directory.status).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    if directory.searching { ProgressView().controlSize(.mini) }
                    if accounts.saved.count > 1 {
                        Menu(browser?.login ?? "Account") {
                            ForEach(accounts.saved.filter { !$0.login.isEmpty }) { account in
                                Button(account.login) { browseID = account.id; selected = 0 }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                }.font(.caption).padding(.horizontal,6)
            }
            if items.isEmpty {
                Text(adding && query.isEmpty ? "Enter a Twitch channel to start reading." : "Try a channel name with letters, numbers or underscores.")
                    .foregroundStyle(.secondary).padding(8)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                                HStack(spacing:0) {
                                    Button(action:item.run) { result(item,selected:i == selected) }
                                        .buttonStyle(.plain).background(HandCursor())
                                    if adding && !secondary && !tabs.welcoming, let name = item.channel, name != tabs.current.channel {
                                        Button { openChannel(name,secondary:true); dismiss() } label: {
                                            Image(systemName:"rectangle.split.2x1").frame(width:26,height:30).contentShape(Rectangle())
                                        }.buttonStyle(.plain).foregroundStyle(.secondary).background(HandCursor())
                                            .opacity(i == selected ? 1 : 0)
                                            .accessibilityLabel("Split with " + name).help("Open in split (⌥Return)")
                                    }
                                }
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
            .task(id:browser?.id) { await directory.load(browser) }
            .task(id:(browser?.id ?? "") + ":" + query) { await directory.search(query,account:browser) }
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
            if !tabs.recent.isEmpty {
                Button("Recent channels…") { tabs.sheet = .channel }.buttonStyle(.link)
            }
        }.controlSize(.large).frame(maxWidth:300).padding(.horizontal,20)
            .frame(maxWidth:.infinity,maxHeight:.infinity).onAppear { focused = true }
    }
}
