import SwiftUI

struct ReadingRules {
    let values: [String]
    let ignored: Set<String>
    let blocked: [String]
    let highlighted: [String]
    let watch: String
    init(_ input: [String]) {
        let fields = Array((input + Array(repeating:"",count:4)).prefix(4))
        values = fields
        func words(_ field: String) -> [String] {
            field.split(separator:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        }
        ignored = Set(words(fields[0]).map { String($0.drop(while: { $0 == "@" })) })
        blocked = words(fields[1])
        highlighted = words(fields[2])
        watch = words(fields[3]).first.map { String($0.drop(while: { $0 == "@" })) } ?? ""
    }
    func hides(_ message: ChatMessage) -> Bool {
        ignored.contains(message.login) || blocked.contains { message.body.localizedCaseInsensitiveContains($0) }
    }
    func highlights(_ body: String) -> Bool {
        highlighted.contains { body.localizedCaseInsensitiveContains($0) }
    }
}

struct FiltersView: View {
    @ObservedObject private var prefs = Preferences.shared
    @LocalState private var fields = Preferences.shared.rules.values
    var body: some View {
        Form {
            Section("Local filters") {
                TextField("Ignore usernames",text:$fields[0],prompt:Text("bot1, bot2"))
                TextField("Hide phrases",text:$fields[1])
                TextField("Highlight phrases",text:$fields[2])
                Text("Separate entries with commas. Hidden messages are removed from this session. Clearing a filter affects future messages.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Mentions") {
                TextField("Guest username",text:$fields[3],prompt:Text("Optional"))
                Text("Watch @mentions while reading as a guest. Signed-in chats use the selected account.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Apply changes") { prefs.setRules(ReadingRules(fields)) }
                .disabled(fields == prefs.rules.values).keyboardShortcut(.defaultAction)
        }.formStyle(.grouped)
    }
}

@MainActor
final class Mentions: ObservableObject {
    static let shared = Mentions()
    struct Item: Identifiable {
        let id = UUID()
        let channel: String
        let message: ChatMessage
        let date = Date()
        var unread: Bool
    }
    @Published private(set) var items = [Item]()

    func receive(_ message: ChatMessage, in tab: Controls, overrideLogin: String? = nil) {
        guard let channel = tab.channel, !message.remoteId.isEmpty,
              (message.body.contains("@") || !message.parentLogin.isEmpty), !Preferences.shared.muted.contains(channel),
              let login = overrideLogin ?? tab.watchedLogin, login != message.login else { return }
        let text = message.body as NSString
        let reply = message.parentLogin == login
        guard reply || Row.mentionPattern.matches(in:message.body,range:NSRange(location:0,length:text.length)).contains(where: {
            guard text.substring(with:$0.range(at:1)).lowercased() == login else { return false }
            let prefix = text.substring(to:$0.range.location).split(separator:" ",omittingEmptySubsequences:false).last ?? ""
            return !prefix.contains("://")
        }) else { return }
        var next = Array(items.prefix(99))
        let unread = !tab.active || !tab.following || !NSApp.isActive
        if unread && Preferences.shared.notifyMentions && overrideLogin == nil {
            let action = reply ? " replied in #" : " mentioned you in #"
            ViewerAlerts.shared.send(message.author + action + channel,body:message.body,channel:channel,message:message.remoteId)
        }
        next.insert(Item(channel:channel,message:message,unread:unread),at:0)
        items = next
    }

    func discard(_ channel: String?, where matches: (ChatMessage) -> Bool = { _ in true }) {
        let kept = items.filter { $0.channel != channel || !matches($0.message) }
        if kept.count != items.count { items = kept }
    }
    func read(_ id: UUID) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].unread = false }
    }
    func hasUnread(_ channel: String?) -> Bool {
        items.contains { $0.unread && $0.channel == channel }
    }
}

struct MentionsView: View {
    @ObservedObject var tabs: Tabs
    @ObservedObject private var inbox = Mentions.shared
    @Environment(\.dismiss) private var dismiss
    private func show(_ item: Mentions.Item) {
        guard let tab = tabs.all.first(where: { $0.channel == item.channel }) else { return }
        inbox.read(item.id)
        tabs.select(tab)
        dismiss()
        DispatchQueue.main.async { tab.transcript?.revealRemote(item.message.remoteId) }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text("Mentions").font(.headline)
                Spacer()
                if let first = inbox.items.last(where: \.unread) {
                    Button("First unread") { show(first) }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            Divider()
            if inbox.items.isEmpty {
                ContentUnavailableView("No mentions yet",systemImage:"at",description:Text("Choose a guest username in Settings → Filters or use a connected account."))
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(inbox.items) { item in
                            Button { show(item) } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    HStack {
                                        if item.unread { Circle().fill(.tint).frame(width:6,height:6) }
                                        Text(item.message.author).fontWeight(.medium)
                                        Text("#" + item.channel).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(item.date,style:.time).font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1)
                                    Text(item.message.body).lineLimit(2).multilineTextAlignment(.leading)
                                }.padding(12).contentShape(Rectangle())
                            }.buttonStyle(.plain).background(HandCursor())
                            Divider()
                        }
                    }
                }
            }
        }.frame(minWidth:280,idealWidth:420).frame(height:320)
    }
}
