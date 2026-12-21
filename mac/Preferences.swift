import SwiftUI

extension Notification.Name {
    static let displaySettings = Notification.Name("DonoWall.displaySettings")
}

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard
    @Published var minimal: Bool { didSet { save(minimal, "minimal") } }
    @Published var historyEnabled: Bool { didSet { save(historyEnabled, "historyEnabled") } }
    @Published var floating: Bool { didSet { store.set(floating, forKey:"floating") } }
    @Published var pauseHover: Bool { didSet { save(pauseHover, "pauseHover") } }
    @Published var timestamps: Bool { didSet { save(timestamps, "timestamps") } }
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
    func favorite(_ name: String) {
        if favorites.contains(name) { favorites.removeAll { $0 == name } }
        else { favorites.append(name) }
    }
    @Published var section = 0
    @Published var size: Int { didSet { save(size, "scalePercent") } }
    @Published var hover: Bool { didSet { save(hover, "hover") } }
    @Published var click: Bool { didSet { save(click, "click") } }
    @Published var animate: Bool { didSet { save(animate, "animate") } }
    @Published var badges: Bool { didSet { save(badges, "badges") } }
    @Published var swipe: Bool { didSet { save(swipe, "swipe") } }
    init() {
        store.register(defaults: ["fontSize":15, "spacing":4, "scalePercent":100,"hover":true,"click":true,"animate":true,"badges":true,"swipe":true])
        fontSize = min(21,max(12,store.integer(forKey:"fontSize")))
        spacing = min(12,max(0,store.integer(forKey:"spacing")))
        pauseHover = store.bool(forKey:"pauseHover")
        timestamps = store.bool(forKey:"timestamps")
        rules = ReadingRules(store.stringArray(forKey:"readingRules") ?? [])
        favorites = store.stringArray(forKey:"favorites") ?? []
        muted = store.stringArray(forKey:"muted") ?? []
        historyEnabled = store.bool(forKey:"historyEnabled")
        floating = store.bool(forKey:"floating")
        minimal = store.bool(forKey:"minimal")
        size = min(150, max(75, store.integer(forKey: "scalePercent")))
        hover = store.bool(forKey: "hover")
        click = store.bool(forKey: "click")
        animate = store.bool(forKey: "animate")
        badges = store.bool(forKey: "badges")
        swipe = store.bool(forKey: "swipe")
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
        (3, "Appearance", "textformat.size"),
        (4, "Filters", "line.3.horizontal.decrease.circle"),
        (2, "Emotes", "face.smiling"),
        (1, "Twitch", "")
    ]
    @LocalState private var hover: Int?

    var body: some View {
        HStack(spacing:0) {
            VStack(spacing:3) {
                ForEach(sections,id: \.0) { id, title, symbol in
                    let selected = prefs.section == id
                    Button { prefs.section = id } label: {
                        HStack(spacing:9) {
                            Group {
                                if id == 1 { ProviderIcon(name:"Twitch",size:16) }
                                else { Image(systemName:symbol).foregroundStyle(selected ? .primary : .secondary) }
                            }.frame(width:19)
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
            .padding(.horizontal,9).padding(.top,44).frame(width:162)
            .background(SettingsSidebar())
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Text(sections.first { $0.0 == prefs.section }?.1 ?? "Chat")
                    .font(.system(size:19,weight:.semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal,21).padding(.top,20)
                detail.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .scrollContentBackground(.hidden)
            }
        }
        .ignoresSafeArea(.container,edges:.top)
        .frame(width:636,height:panelHeight)
    }

    private var panelHeight: CGFloat {
        switch prefs.section {
        case 1: return 232
        case 3: return 266
        case 4: return 470
        case 2: return 350
        default: return 395
        }
    }

    @ViewBuilder private var detail: some View {
            switch prefs.section {
            case 1: AccountView()
            case 3:
                Form {
                    Section("Messages") {
                        Stepper("Text size   \(prefs.fontSize) pt", value:$prefs.fontSize, in:12...21)
                        Stepper("Message spacing   \(prefs.spacing) pt", value:$prefs.spacing, in:0...12)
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
                        Toggle("Keep chat on top", isOn: $prefs.floating)
                    }
                    Section("Reading") {
                        Toggle("Pause scrolling on hover", isOn:$prefs.pauseHover)
                        Toggle("Swipe between chats", isOn: $prefs.swipe)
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
    final class Sidebar: NSVisualEffectView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
        }
    }
    func makeNSView(context:Context) -> Sidebar {
        let view = Sidebar()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }
    func updateNSView(_ view:Sidebar,context:Context) {}
}
