import SwiftUI

struct DonoWallCommands: Commands {
    @ObservedObject var tabs: Tabs
    @ObservedObject private var prefs = Preferences.shared
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Channel…") { tabs.sheet = .channel }.keyboardShortcut("t")
            Menu("Open Recent Channel") {
                ForEach(tabs.recent, id: \.self) { channel in
                    Button("#" + channel) { tabs.open(channel) }
                }
                Divider()
                Button("Clear Recent Channels") { tabs.recent = []; tabs.update() }
            }.disabled(tabs.recent.isEmpty)
        }
        CommandGroup(replacing: .saveItem) {
            if !prefs.settingsFocused && tabs.sheet == nil {
                Button("Close Chat") { tabs.closeCurrentChat() }
                    .keyboardShortcut("w").disabled(tabs.welcoming)
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
            } else {
                Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
            }
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Chat…") {
                tabs.sheet = tabs.focusedChat === tabs.split ? .findSecondary : .find
            }.keyboardShortcut("f").disabled(tabs.welcoming)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Minimal Mode", isOn: $prefs.minimal)
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(tabs.welcoming || prefs.overlay)
            Toggle("Overlay Mode", isOn: $prefs.overlay)
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(tabs.welcoming)
            Toggle("Keep Chat on Top", isOn: $prefs.floating).disabled(prefs.overlay)
            Divider()
            Button("Increase Text Size") { prefs.fontSize += 1 }
                .keyboardShortcut("+").disabled(prefs.fontSize >= 21)
            Button("Decrease Text Size") { prefs.fontSize -= 1 }
                .keyboardShortcut("-").disabled(prefs.fontSize <= 12)
            Button("Actual Size") { prefs.fontSize = 15 }.keyboardShortcut("0")
            Divider()
            Toggle("Show Timestamps", isOn: $prefs.timestamps)
            Toggle("Show Badges", isOn: $prefs.badges)
            Toggle("Alternating Message Backgrounds", isOn: $prefs.alternatingBackgrounds)
            Divider()
            Picker("Appearance", selection: $prefs.theme) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }.pickerStyle(.menu)
            Button("Themes…") { prefs.section = 6; openSettings() }
        }
        CommandGroup(replacing: .help) {
            Button("DonoWall Guide") { openProject("blob/main/GUIDE.md") }
                .keyboardShortcut("?", modifiers: .command)
            Button("Report an Issue…") { openProject("issues/new") }
            Divider()
            Button("DonoWall on GitHub") { openProject("") }
        }
        CommandMenu("Chat") {
            Button("Command Palette…") { tabs.sheet = .commands }.keyboardShortcut("k")
            Button("Mentions…") { tabs.sheet = .mentions }.keyboardShortcut("i", modifiers:[.command,.shift])
            Button("Jump to Latest") { tabs.focusedChat.transcript?.jump() }.disabled(tabs.welcoming)
            Divider()
            Button("Previous Chat") { tabs.cycle(-1) }.keyboardShortcut("[", modifiers:[.command,.shift]).disabled(tabs.headerTabs.count < 2)
            Button("Next Chat") { tabs.cycle(1) }.keyboardShortcut("]", modifiers:[.command,.shift]).disabled(tabs.headerTabs.count < 2)
            Menu("Switch to Chat") {
                ForEach(tabs.headerTabs) { tab in
                    Button(tab.title) { tabs.select(tab) }
                }
            }.disabled(tabs.headerTabs.count < 2)
            Divider()
            Button(tabs.split == nil ? "Split with Channel…" : "Change Second Chat…") {
                tabs.sheet = .secondary
            }.disabled(tabs.welcoming)
            Button("Swap Panes") { if let other = tabs.split { tabs.select(other) } }.disabled(tabs.split == nil)
            Button("Close Split") { tabs.pin(nil) }.disabled(tabs.split == nil)
            Divider()
            Button("Reconnect Channel") {
                let chat = tabs.focusedChat
                if chat.channel != nil { chat.guest.connect(chat) }
            }.disabled(tabs.current.channel == nil)
            Button("Connections…") { prefs.section = 1; openSettings() }
        }
    }

    private func openProject(_ path: String) {
        if let url = URL(string: "https://github.com/ChethanRChittireddy/DonoWall/" + path) {
            NSWorkspace.shared.open(url)
        }
    }
}
