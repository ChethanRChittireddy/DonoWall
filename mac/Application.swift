import SwiftUI
import AppKit

@main
struct DonoWall: App {
    @NSApplicationDelegateAdaptor(Launch.self) var launch
    var body: some Scene {
        Window("DonoWall", id: "main") {
            ReplayView().preferredColorScheme(.dark)
        }
        .defaultSize(width: 640, height: 760)
    }
}

class Launch: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class Controls: ObservableObject {
    @Published var rate = 2
    @Published var paused = false
    @Published var following = true
    @Published var status = "Starting replay"
    weak var transcript: Transcript?
}

struct ReplayView: View {
    @StateObject private var controls = Controls()
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "number").foregroundStyle(.mint)
                Text("replay").font(.headline)
                Spacer()
                Picker("Rate", selection: $controls.rate) {
                    ForEach([2, 20, 100, 500], id: \.self) { Text("\($0) msg/s").tag($0) }
                }.labelsHidden().fixedSize()
                Button {
                    controls.paused.toggle()
                    controls.transcript?.syncClock()
                } label: {
                    Label(controls.paused ? "Resume" : "Pause",
                          systemImage: controls.paused ? "play.fill" : "pause.fill")
                        .frame(width: 76)
                }.keyboardShortcut("p", modifiers: .command)
            }.padding(12)
            Divider()
            TranscriptHost(controls: controls)
                .overlay(alignment: .bottom) {
                    if !controls.following {
                        Button("Jump to latest ↓") { controls.transcript?.jump() }
                            .buttonStyle(.borderedProminent).tint(.indigo).padding()
                    }
                }
            Divider()
            HStack {
                Circle().fill(controls.paused ? Color.orange : .mint).frame(width: 7, height: 7)
                Text(controls.paused ? "Paused" : "Local replay")
                Spacer()
                Text(controls.status).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary).padding(12)
        }.frame(minWidth: 400, minHeight: 320)
    }
}

struct TranscriptHost: NSViewRepresentable {
    let controls: Controls
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.verticalScrollElasticity = .none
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
        (scroll.documentView as? Transcript)?.stop()
    }
}
