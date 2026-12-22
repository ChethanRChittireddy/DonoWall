import SwiftUI

extension Notification.Name {
    static let displaySettings = Notification.Name("DonoWall.displaySettings")
}

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard
    @Published var notifyMentions = UserDefaults.standard.bool(forKey:"notifyMentions") { didSet { store.set(notifyMentions,forKey:"notifyMentions") } }
    @Published var liveAlerts = UserDefaults.standard.stringArray(forKey:"liveAlerts") ?? [] { didSet { store.set(liveAlerts,forKey:"liveAlerts") } }
    @Published var videoHover = UserDefaults.standard.bool(forKey:"videoHover") { didSet { store.set(videoHover,forKey:"videoHover") } }
    @Published private var minimalSetting: Bool { didSet { save(minimalSetting,"minimal") } }
    var minimal: Bool {
        get { overlay || minimalSetting }
        set {
            if overlay { overlay = false }
            if minimalSetting != newValue { minimalSetting = newValue }
        }
    }
    @Published var overlay = false {
        didSet { NotificationCenter.default.post(name:.displaySettings,object:"minimal") }
    }
    @Published var translucentOverlay = UserDefaults.standard.bool(forKey:"translucentOverlay") {
        didSet { store.set(translucentOverlay,forKey:"translucentOverlay") }
    }
    @Published var overlayOpacity: Double { didSet { store.set(overlayOpacity,forKey:"overlayOpacity") } }
    @Published var minimalComposer = UserDefaults.standard.bool(forKey:"minimalComposer") {
        didSet { store.set(minimalComposer,forKey:"minimalComposer") }
    }
    var showsComposer: Bool { !overlay && (!minimal || minimalComposer) }
    @Published var theme: AppearanceMode {
        didSet {
            store.set(theme.rawValue,forKey:"appearance")
            NSApp.appearance = theme.appearance
            refreshPalette()
        }
    }
    @Published var lightTheme: ChatTheme {
        didSet { store.set(lightTheme.rawValue,forKey:"lightTheme"); refreshPalette() }
    }
    @Published var darkTheme: ChatTheme {
        didSet { store.set(darkTheme.rawValue,forKey:"darkTheme"); refreshPalette() }
    }
    @Published private(set) var palette = ChatTheme.dark.palette
    private var currentTheme: ChatTheme?
    func refreshPalette() {
        let next = theme.isLight ? lightTheme : darkTheme
        guard next != currentTheme else { return }
        currentTheme = next
        palette = next.palette
        NotificationCenter.default.post(name:.displaySettings,object:"palette")
    }
    @Published var historyEnabled: Bool { didSet { save(historyEnabled, "historyEnabled") } }
    @Published var floating: Bool { didSet { store.set(floating, forKey:"floating") } }
    @Published var pauseHover: Bool { didSet { save(pauseHover, "pauseHover") } }
    @Published var alternatingBackgrounds: Bool { didSet { save(alternatingBackgrounds, "alternatingBackgrounds") } }
    @Published var timestamps: Bool { didSet { save(timestamps, "timestamps") } }
    private var fonts: [CGFloat:[Int:NSFont]] = [:]
    @Published var fontFamily: String {
        didSet { fonts.removeAll(); save(fontFamily,"fontFamily") }
    }
    func chatFont(ofSize size:CGFloat,weight:NSFont.Weight = .regular) -> NSFont {
        guard !fontFamily.isEmpty else { return .systemFont(ofSize:size,weight:weight) }
        let level = weight == .semibold ? 8 : weight == .medium ? 6 : 5
        if let cached = fonts[size]?[level] { return cached }
        let font = NSFontManager.shared.font(withFamily:fontFamily,traits:[],weight:level,size:size)
            ?? .systemFont(ofSize:size,weight:weight)
        fonts[size,default:[:]][level] = font
        return font
    }
    @Published var fontSize: Int { didSet { save(fontSize, "fontSize") } }
    @Published var spacing: Int { didSet { save(spacing, "spacing") } }
    @Published var favorites: [String] { didSet { store.set(favorites, forKey:"favorites") } }
    @Published var muted: [String] { didSet { store.set(muted, forKey:"muted") } }
    @Published private(set) var rules: ReadingRules
    func setRules(_ rules: ReadingRules) {
        self.rules = rules
        store.set(rules.values, forKey:"readingRules")
        NotificationCenter.default.post(name:.displaySettings, object:"rules")
    }
    @Published var recentEmotes = UserDefaults.standard.stringArray(forKey:"recentEmotes") ?? []
    func used(_ name:String) {
        guard !CommandLine.arguments.contains("--smoke-test") else { return }
        recentEmotes = [name] + recentEmotes.filter { $0 != name }.prefix(29)
        store.set(recentEmotes,forKey:"recentEmotes")
    }
    func favorite(_ name: String) {
        if favorites.contains(name) { favorites.removeAll { $0 == name } }
        else { favorites.append(name) }
    }
    @Published var settingsFocused = false
    @Published var section = 0
    @Published var size: Int { didSet { save(size, "scalePercent") } }
    @Published var hover: Bool { didSet { save(hover, "hover") } }
    @Published var click: Bool { didSet { save(click, "click") } }
    @Published var animate: Bool { didSet { save(animate, "animate") } }
    @Published var badges: Bool { didSet { save(badges, "badges") } }
    enum Swipe: String { case chats, reply, off }
    @Published var showEmotePicker: Bool { didSet { store.set(showEmotePicker,forKey:"showEmotePicker") } }
    @Published var swipe: Swipe { didSet { store.set(swipe.rawValue,forKey:"chatSwipe") } }
    init() {
        store.register(defaults: ["fontSize":15, "spacing":4, "scalePercent":100,"hover":true,"click":true,"animate":true,"badges":true,"swipe":true])
        fontFamily = store.string(forKey:"fontFamily") ?? ""
        fontSize = min(21,max(12,store.integer(forKey:"fontSize")))
        spacing = min(12,max(0,store.integer(forKey:"spacing")))
        pauseHover = store.bool(forKey:"pauseHover")
        alternatingBackgrounds = store.bool(forKey:"alternatingBackgrounds")
        timestamps = store.bool(forKey:"timestamps")
        rules = ReadingRules(store.stringArray(forKey:"readingRules") ?? [])
        favorites = store.stringArray(forKey:"favorites") ?? []
        muted = store.stringArray(forKey:"muted") ?? []
        historyEnabled = store.bool(forKey:"historyEnabled")
        floating = store.bool(forKey:"floating")
        minimalSetting = store.bool(forKey:"minimal")
        overlayOpacity = min(0.95,max(0.25,store.object(forKey:"overlayOpacity") as? Double ?? 0.65))
        theme = AppearanceMode(rawValue:store.string(forKey:"appearance") ?? "") ?? .dark
        lightTheme = ChatTheme(rawValue:store.string(forKey:"lightTheme") ?? "") ?? .light
        darkTheme = ChatTheme(rawValue:store.string(forKey:"darkTheme") ?? "") ?? .dark
        size = min(150, max(75, store.integer(forKey: "scalePercent")))
        hover = store.bool(forKey: "hover")
        click = store.bool(forKey: "click")
        animate = store.bool(forKey: "animate")
        badges = store.bool(forKey: "badges")
        showEmotePicker = store.object(forKey:"showEmotePicker") as? Bool ?? true
        swipe = Swipe(rawValue:store.string(forKey:"chatSwipe") ?? "") ?? (store.bool(forKey:"swipe") ? .chats : .off)
    }
    private func save(_ value: Any, _ key: String) {
        store.set(value, forKey: key)
        NotificationCenter.default.post(name: .displaySettings, object: key)
    }
}

struct PreferencesView: View {
    @ObservedObject var prefs = Preferences.shared
    private let sections = [
        (0, "Chat", "bubble.left.and.bubble.right"),
        (3, "Appearance", "circle.lefthalf.filled"),
        (6, "Themes", "paintpalette"),
        (5, "Notifications", "bell"),
        (4, "Filters", "line.3.horizontal.decrease.circle"),
        (2, "Emotes", "face.smiling"),
        (1, "Connections", "person.crop.circle.badge.checkmark")
    ]
    @LocalState private var hover: Int?

    var body: some View {
        // The pane heading is the only visible title, even when Settings reopens.
        if #available(macOS 15, *) {
            panes.toolbar(removing:.title)
        } else {
            panes
        }
    }

    private var panes: some View {
        HStack(spacing:0) {
            VStack(spacing:3) {
                ForEach(sections,id: \.0) { id, title, symbol in
                    let selected = prefs.section == id
                    Button { prefs.section = id } label: {
                        HStack(spacing:9) {
                            Image(systemName:symbol).foregroundStyle(selected ? .primary : .secondary)
                                .frame(width:19)
                            Text(title).fontWeight(selected ? .medium : .regular)
                            Spacer(minLength:0)
                        }
                        .padding(.horizontal,10).frame(height:32)
                        .background(.primary.opacity(selected ? 0.11 : hover == id ? 0.05 : 0),in:RoundedRectangle(cornerRadius:8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).background(HandCursor())
                    .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
                    .onHover { hover = $0 ? id : nil }
                }
                Spacer(minLength:0)
            }
            .padding(.horizontal,9).padding(.top,48).frame(width:166)
            .background(SettingsSidebar(floating:prefs.overlay || prefs.floating))
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Text(sections.first { $0.0 == prefs.section }?.1 ?? "Chat")
                    .font(.system(size:19,weight:.semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal,21).frame(height:44)
                    .background(WindowButtonGuide(leading:28.5))
                detail.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .scrollContentBackground(.hidden)
            }
        }
        .ignoresSafeArea(.container,edges:.top)
        .frame(width:636,height:536)
        .toolbarBackground(.hidden,for:.windowToolbar)
    }

    @ViewBuilder private var detail: some View {
            switch prefs.section {
            case 1: ConnectionsView()
            case 5: Form { AlertSettings() }.formStyle(.grouped)
            case 6: PaletteSettings(prefs:prefs)
            case 3:
                Form {
                    ThemeSettings(prefs:prefs)
                    Section("Messages") {
                        ChatFontPicker(prefs:prefs)
                        PointSetting(title:"Text size",value:$prefs.fontSize,range:12...21)
                        PointSetting(title:"Message spacing",value:$prefs.spacing,range:0...12)
                        Toggle("Alternating message backgrounds",isOn:$prefs.alternatingBackgrounds)
                        Toggle("Show timestamps",isOn:$prefs.timestamps)
                        Toggle("Show badges beside names", isOn: $prefs.badges)
                    }
                }.formStyle(.grouped)
            case 4: FiltersView()
            case 2:
                Form {
                    Section("Emote size") {
                        Picker("Scale", selection: $prefs.size) {
                            ForEach([75,100,125,150], id: \.self) { Text("\($0)%").tag($0) }
                        }.pickerStyle(.segmented)
                    }
                    Section("Composer") {
                        Toggle(isOn:$prefs.showEmotePicker) {
                            Text("Show emote picker button")
                            Text("Press ⌘/ in the message field to browse emotes.")
                        }
                    }
                    if !prefs.favorites.isEmpty {
                        Section("Favorites") {
                            ForEach(prefs.favorites,id:\.self) { name in
                                HStack { Text(name); Spacer(); Button("Remove") { prefs.favorite(name) } }
                            }
                        }
                    }
                    Section("Playback and previews") {
                        Toggle("Animate emotes", isOn: $prefs.animate)
                        Toggle("Show name and source on hover", isOn: $prefs.hover)
                        Toggle("Open larger preview on click", isOn: $prefs.click)
                    }
                }.formStyle(.grouped)
            default:
                Form {
                    Section("Window") {
                        Toggle(isOn:$prefs.minimal) {
                            Text("Minimal mode")
                            Text("⇧⌘M restores controls. Option-drag to move.")
                        }
                        Toggle("Show composer in Minimal mode",isOn:$prefs.minimalComposer)
                        Toggle("Keep chat on top", isOn: $prefs.floating)
                    }
                    Section("Reading") {
                        Toggle(isOn:$prefs.videoHover) {
                            Text("Preview video links on hover")
                            Text("Contacts Twitch, YouTube or Vimeo when you linger over a link.")
                        }
                        Toggle("Pause scrolling on hover", isOn:$prefs.pauseHover)
                        Picker("Trackpad swipe",selection:$prefs.swipe) {
                            Text("Switch chats").tag(Preferences.Swipe.chats)
                            Text("Swipe right to reply").tag(Preferences.Swipe.reply)
                            Text("Off").tag(Preferences.Swipe.off)
                        }
                        Toggle(isOn:$prefs.historyEnabled) {
                            Text("Load earlier messages on join")
                            Text("Shares the channel name with recent-messages.robotty.de to load up to 50 messages.")
                        }
                    }
                }.formStyle(.grouped)
            }
    }
}

private struct SettingsSidebar: NSViewRepresentable {
    let floating: Bool
    final class Sidebar: NSVisualEffectView {
        var floating = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                DispatchQueue.main.async { Preferences.shared.settingsFocused = false }
            }
            let events = [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                          NSWindow.didResignKeyNotification]
            for event in events {
                NotificationCenter.default.removeObserver(self,name:event,object:nil)
                if let window {
                    NotificationCenter.default.addObserver(self,selector:#selector(configureTitleBar),name:event,object:window)
                }
            }
            window?.level = floating ? .floating : .normal
            window?.isMovableByWindowBackground = true
            configureTitleBar()
        }

        @objc func configureTitleBar() {
            DispatchQueue.main.async { [weak self] in
                // SwiftUI installs the Settings title bar after the view attaches.
                guard let window = self?.window else { return }
                if Preferences.shared.settingsFocused != window.isKeyWindow {
                    Preferences.shared.settingsFocused = window.isKeyWindow
                }
                if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.titlebarSeparatorStyle = .none
            }
        }
    }
    func makeNSView(context:Context) -> Sidebar {
        let view = Sidebar()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }
    func updateNSView(_ view:Sidebar,context:Context) {
        guard view.floating != floating else { return }
        view.floating = floating
        view.window?.level = floating ? .floating : .normal
        if view.window?.isKeyWindow == true { view.window?.orderFront(nil) }
    }
}

private struct PointSetting: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing:8) {
                Text("\(value) pt").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Stepper(title,value:$value,in:range).labelsHidden().fixedSize()
                    .accessibilityValue("\(value) points")
            }
        }
    }
}

private struct ChatFontPicker: View {
    @ObservedObject var prefs: Preferences
    @LocalState private var showing = false
    static let families = [""] + NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    var body: some View {
        LabeledContent("Chat font") {
            Button { showing.toggle() } label: {
                HStack(spacing:8) {
                    Text(prefs.fontFamily.isEmpty ? "System" :
                         Self.families.contains(prefs.fontFamily) ? prefs.fontFamily : "System (font unavailable)")
                        .lineLimit(1).truncationMode(.middle)
                    Image(systemName:"chevron.up.chevron.down").font(.caption.weight(.medium))
                }
            }
            .popover(isPresented:$showing) {
                FontSearch(current:prefs.fontFamily) { family in
                    showing = false
                    if prefs.fontFamily != family { prefs.fontFamily = family }
                }
            }
        }
    }
}

private struct FontSearch: View {
    let current: String
    let choose: (String) -> Void
    @LocalState private var query = ""
    @LocalState private var index = 0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private func title(_ family:String) -> String { family.isEmpty ? "System" : family }

    var body: some View {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let results = ChatFontPicker.families.filter { term.isEmpty || title($0).localizedStandardContains(term) }
        VStack(spacing:0) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search fonts",text:$query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if results.indices.contains(index) { choose(results[index]) } }
                    .onKeyPress(.downArrow) { index = min(index+1,max(0,results.count-1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(0,index-1); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                if !query.isEmpty {
                    Button { query = ""; focused = true } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(results.indices,id:\.self) { i in
                            let family = results[i]
                            Button { choose(family) } label: {
                                HStack {
                                    Text(title(family)).lineLimit(1)
                                    Spacer()
                                    if family == current { Image(systemName:"checkmark").foregroundStyle(Color.accentColor) }
                                }
                                .padding(.horizontal,9).frame(height:29)
                                .background(i == index ? Color.accentColor.opacity(0.18) : .clear,in:RoundedRectangle(cornerRadius:6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(i)
                            .accessibilityAddTraits(family == current ? .isSelected : [])
                        }
                    }.padding(6)
                }
                .overlay { if results.isEmpty { Text("No matching fonts").foregroundStyle(.secondary) } }
                .onAppear {
                    focused = true
                    index = results.firstIndex(of:current) ?? 0
                    proxy.scrollTo(index,anchor:.center)
                }
                .onChange(of:query) { index = 0; proxy.scrollTo(0,anchor:.top) }
                .onChange(of:index) { proxy.scrollTo(index) }
            }
        }.frame(width:288,height:300)
    }
}
