import SwiftUI
import UserNotifications
import LinkPresentation

@MainActor final class ViewerAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ViewerAlerts()
    weak var tabs: Tabs?
    private var last = [String:Date]()
    private var streams = [String:String]()
    private var testing: Bool { CommandLine.arguments.contains("--smoke-test") }

    func enable() async -> Bool {
        guard !testing else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) == true
    }

    func send(_ title:String, body:String, channel:String, message:String = "") {
        guard !testing, message.isEmpty || !Preferences.shared.muted.contains(channel) else { return }
        let key = (message.isEmpty ? "live." : "chat.") + channel
        if let recent = last[key], Date().timeIntervalSince(recent) < 10 { return }
        last[key] = Date()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(150))
        content.threadIdentifier = channel
        content.userInfo = ["channel":channel,"message":message]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:key,content:content,trigger:nil)) { _ in }
    }

    func monitor(_ names:[String]) async {
        streams = [:]
        guard !testing, !names.isEmpty else { return }
        while !Task.isCancelled {
            for name in names {
                if Task.isCancelled { return }
                guard let info = await ChannelInfo.fetch(name), !Task.isCancelled else { continue }
                let stamp = info.stream.map { String($0.createdAt?.timeIntervalSince1970 ?? 1) } ?? ""
                if let old = streams[name], !stamp.isEmpty, old != stamp {
                    send(info.displayName + " is live",body:info.stream?.title ?? "Open chat",channel:name)
                }
                streams[name] = stamp
            }
            do { try await Task.sleep(for:.seconds(90)) } catch { return }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner,.list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completion: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let channel = info["channel"] as? String
        let id = info["message"] as? String
        Task { @MainActor in
            defer { completion() }
            guard let channel, let name = Tabs.login(channel), let tabs = self.tabs else { return }
            NSApp.activate(ignoringOtherApps:true)
            tabs.sheet = nil
            tabs.open(name)
            if let id, !id.isEmpty { tabs.current.transcript?.revealRemote(id) }
        }
    }
}

struct AlertSettings: View {
    @ObservedObject private var prefs = Preferences.shared
    @LocalState private var problem = ""
    var body: some View {
        Section("Chat activity") {
            Toggle("Unread mentions and replies", isOn:Binding(get:{ prefs.notifyMentions },set:{ on in
                if !on { prefs.notifyMentions = false; return }
                Task {
                    let enabled = await ViewerAlerts.shared.enable()
                    prefs.notifyMentions = enabled
                    problem = enabled ? "" : "Allow DonoWall notifications in System Settings."
                }
            }))
            if !problem.isEmpty { Text(problem).foregroundStyle(.secondary) }
        }
        Section("When a channel goes live") {
            ForEach(prefs.liveAlerts,id:\.self) { name in
                HStack {
                    ChannelPicture(login:name,size:20)
                    Text(name)
                    Spacer()
                    Button("Remove") { prefs.liveAlerts.removeAll { $0 == name } }
                }
            }
            Text("Choose Notify When Live in a channel’s More menu. DonoWall checks up to 10 channels through api.ivr.fi while open.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

// Keep hover requests opt-in and limited to known video hosts. Other links
// require a deliberate Preview Link action.
struct LinkCard: View {
    let url: URL
    @LocalState private var metadata: LPLinkMetadata?
    @LocalState private var failed = false

    static func supported(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme == "https", url.user == nil,
              url.password == nil, url.port == nil else { return false }
        return ["twitch.tv","www.twitch.tv","clips.twitch.tv","youtu.be","youtube.com","www.youtube.com","m.youtube.com","vimeo.com"].contains(host)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(url.host ?? "").font(.caption).foregroundStyle(.secondary)
            if let metadata {
                NativeLink(metadata:metadata).frame(width:244,height:144)
            } else if failed {
                Text(url.absoluteString).lineLimit(3).textSelection(.enabled)
            } else { ProgressView().controlSize(.small).frame(width:244,height:45) }
        }.padding(10).frame(width:264)
            .task(id:url) {
                let provider = LPMetadataProvider()
                provider.timeout = 6
                do {
                    let value = try await provider.startFetchingMetadata(for:url)
                    if !Task.isCancelled { metadata = value }
                } catch { failed = true }
            }
    }
    private struct NativeLink: NSViewRepresentable {
        let metadata: LPLinkMetadata
        func makeNSView(context:Context) -> LPLinkView { LPLinkView(metadata:metadata) }
        func updateNSView(_ view:LPLinkView,context:Context) {}
    }
}
