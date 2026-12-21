import SwiftUI

@MainActor
final class RecentMessages: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let message: ChatMessage
        let received: Date
        let parent: ChatMessage?
        var id: UInt64 { message.id }
    }
    let login: String
    let title: String
    let channel: String
    let thread: String?
    let selected: UInt64?
    @Published var entries: [Entry] = []
    @Published var catalog: Catalog

    weak var transcript: Transcript?

    init(login: String, title: String, transcript: Transcript, thread: String? = nil, selected: UInt64? = nil) {
        self.login = login
        self.title = title
        self.transcript = transcript
        self.thread = thread
        self.selected = selected
        channel = transcript.controls.title
        catalog = transcript.controls.catalog
    }
}

// SwiftUI buttons keep their usual hit testing. AppKit owns the cursor region.
struct HandCursor: NSViewRepresentable {
    final class Region: NSView {
        private var area: NSTrackingArea?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect,cursor:.pointingHand)
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let next = NSTrackingArea(rect:.zero,options:[.activeInActiveApp,.inVisibleRect,.cursorUpdate,.mouseMoved],owner:self)
            addTrackingArea(next)
            area = next
        }
        override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
        override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
    }
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) {}
}

// Resolve initial frames without retaining complete animations outside the cache.
@MainActor
func resolveFrames(_ keys: Set<EmoteKey>, into frames: Binding<[EmoteKey:CGImage]>) async {
    var pending = keys
    var loaded = frames.wrappedValue.filter { keys.contains($0.key) }
    if loaded.count != frames.wrappedValue.count { frames.wrappedValue = loaded }
    pending.subtract(loaded.keys)
    for _ in 0..<48 {
        guard !Task.isCancelled, !pending.isEmpty else { return }
        let now = CACurrentMediaTime()
        for key in pending {
            if let image = Emotes.shared.animation(key,now:now)?.images.first {
                loaded[key] = image
                pending.remove(key)
            } else if !Emotes.shared.shouldWait(key,now:now) { pending.remove(key) }
        }
        if loaded.count != frames.wrappedValue.count { frames.wrappedValue = loaded }
        if pending.isEmpty { return }
        do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
    }
}

struct SenderLine: View {
    var badgeColumns: Int? = nil
    let message: ChatMessage
    let catalog: Catalog
    @ObservedObject private var prefs = Preferences.shared
    @LocalState private var frames = [EmoteKey:CGImage]()
    private func key(_ badge: ChatBadge) -> EmoteKey? {
        catalog.badges[badge.key + "/" + badge.version]
    }
    var body: some View {
        let badges = prefs.badges ? Array(message.badges.prefix(3)) : []
        HStack(spacing:4) {
            if (badgeColumns ?? badges.count) > 0 {
                HStack(spacing:4) {
                    ForEach(Array(badges.enumerated()),id:\.offset) { _,badge in
                        if let image = key(badge).flatMap({ frames[$0] }) ?? Row.roleImages[badge.key] {
                            Image(decorative:image,scale:1).resizable().scaledToFit()
                                .frame(width:14,height:14).help(badge.key).accessibilityLabel(badge.key)
                        }
                    }
                }
                .frame(width:badgeColumns.map { CGFloat($0 * 18 - 4) },alignment:.leading)
            }
            Text(message.author).font(.system(size:13,weight:.semibold)).lineLimit(1)
                .foregroundStyle(Color(nsColor:Row.colors[Int(message.color) % Row.colors.count]))
        }
        .task(id:badges) { await resolveFrames(Set(badges.compactMap(key)),into:$frames) }
    }
}

private struct PreviewMessage: View {
    let entry: RecentMessages.Entry
    let catalog: Catalog
    let width: CGFloat
    let showsAuthor: Bool
    private var time: some View {
        Text(Row.clock.string(from:entry.received))
            .monospacedDigit().font(.caption2).foregroundStyle(.secondary).fixedSize()
    }

    var body: some View {
        let bodyWidth = width - (showsAuthor ? 0 : 41)
        let row = Row(entry.message,width:bodyWidth,catalog:catalog,previewBody:true)
        let keys = Set(row.slots.map(\.key))
        VStack(alignment:.leading,spacing:3) {
            if showsAuthor {
                HStack(spacing:4) {
                    SenderLine(message:entry.message,catalog:catalog)
                    Spacer(minLength:2)
                    time
                }
            }
            HStack(alignment:.top,spacing:0) {
                if !showsAuthor { time.frame(width:41,alignment:.leading).padding(.top,3) }
                EmotePlayback(keys:keys) { frames in
                    Canvas { context,_ in
                        context.withCGContext { row.draw($0,frames:frames,selection:nil) }
                    }
                }.frame(width:bodyWidth,height:row.height)
                    .accessibilityLabel(entry.message.body)
            }
        }.frame(width:width)
    }
}

struct HistoryCard: View {
    @ObservedObject var model: RecentMessages
    @ObservedObject var controls: Controls
    @ObservedObject var accounts = Accounts.shared
    @LocalState private var hovered: UInt64?
    private func move(_ step: Int, _ proxy: ScrollViewProxy) {
        let entries = model.entries
        guard !entries.isEmpty else { return }
        let current = entries.firstIndex { $0.id == (focused ?? model.selected) }
        let index = min(entries.count-1,max(0,(current ?? -step) + step))
        focused = entries[index].id
        proxy.scrollTo(entries[index].id,anchor:.center)
    }

    @LocalState private var focused: UInt64?
    private var thread: Bool { model.thread != nil }
    private var signedIn: Bool { accounts.selected(controls.senderID) != nil }
    private var width: CGFloat { thread ? 356 : 326 }

    private var header: some View {
        HStack(spacing:9) {
            Image(systemName:thread ? "bubble.left.and.bubble.right" : "person.crop.circle")
                .font(.title3).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:1) {
                if !thread, let latest = model.entries.first {
                    SenderLine(message:latest.message,catalog:model.catalog)
                } else {
                    Text(model.title).font(.headline).lineLimit(1)
                }
                Text(model.channel + "  ·  " + String(model.entries.count) + (model.entries.count == 1 ? " message" : " messages"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength:2)
            if !thread {
                Button { copyString("@" + model.login) } label: { Image(systemName:"doc.on.doc") }
                    .help("Copy @" + model.login).background(HandCursor())
                if signedIn {
                    Button {
                        model.transcript?.closeCard()
                        Preferences.shared.minimal = false
                        controls.insertMention = model.login
                    } label: { Image(systemName:"at") }.help("Mention " + model.login).background(HandCursor())
                }
            }
            Button { model.transcript?.closeCard() } label: { Image(systemName:"xmark.circle.fill") }
                .help("Close").keyboardShortcut(.cancelAction).background(HandCursor())
        }.buttonStyle(.borderless).padding(13)
    }

    @ViewBuilder private func parentLink(_ entry: RecentMessages.Entry, _ proxy: ScrollViewProxy) -> some View {
        if thread && entry.message.remoteId != model.thread && !entry.message.parentId.isEmpty {
            if let parent = entry.parent {
                Button {
                    focused = parent.id
                    proxy.scrollTo(parent.id,anchor:.center)
                } label: {
                    HStack(spacing:5) {
                        Image(systemName:"arrowshape.turn.up.left")
                        Text(parent.author).fontWeight(.medium)
                        Text(parent.body).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                    }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).overlay(HandCursor().allowsHitTesting(false)).help("Show parent in this conversation")
            } else {
                Label("Original message unavailable",systemImage:"arrowshape.turn.up.left")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func cell(_ entry: RecentMessages.Entry, _ proxy: ScrollViewProxy) -> some View {
        let selected = (focused ?? model.selected) == entry.id
        let root = entry.message.remoteId == model.thread
        return VStack(alignment:.leading,spacing:0) {
            parentLink(entry,proxy).padding(.horizontal,11)
            Button { model.transcript?.reveal(entry.id) } label: {
                PreviewMessage(entry:entry,catalog:model.catalog,width:width-36,showsAuthor:thread)
                    .padding(.horizontal,11).padding(.vertical,8)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).overlay(HandCursor().allowsHitTesting(false)).help("Jump to message in chat")
                .accessibilityLabel(entry.message.author + ", " + entry.message.body)
        }
        .padding(.top,thread && !root ? 7 : 0)
        .background(.primary.opacity(hovered == entry.id ? 0.09 : root ? 0.05 : 0),in:RoundedRectangle(cornerRadius:8))
        .background(Color.accentColor.opacity(selected ? 0.13 : 0),in:RoundedRectangle(cornerRadius:8))
        .overlay(alignment:.leading) {
            if selected { Capsule().fill(.tint).frame(width:3).padding(.vertical,8) }
        }
        .onHover { inside in hovered = inside ? entry.id : nil }
        .contextMenu {
            Button("Copy message") { copyString(entry.message.body) }
            Button("Copy username") { copyString(entry.message.author) }
            if signedIn && !entry.message.remoteId.isEmpty {
                Button("Reply") { model.transcript?.composeReply(entry.message.remoteId) }
            }
        }.id(entry.id)
    }

    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
            if model.entries.isEmpty {
                Text(thread ? "This conversation is no longer available." : "No recent messages in this chat.")
                    .foregroundStyle(.secondary).padding(20)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(model.entries) { entry in cell(entry,proxy) }
                        }.padding(7)
                    }.frame(height:min(390,max(126,CGFloat(model.entries.count) * (thread ? 98 : 50))))
                    .background(PreviewKeys { key in
                        switch key {
                        case 126: move(-1,proxy)
                        case 125: move(1,proxy)
                        case 53: model.transcript?.closeCard()
                        default:
                            guard let id = focused ?? model.selected ?? model.entries.first?.id,
                                  model.entries.contains(where:{ $0.id == id }) else { return }
                            model.transcript?.reveal(id)
                        }
                    })
                    .onAppear {
                        if let selected = model.selected { proxy.scrollTo(selected,anchor:.center) } }
                }
            }
        }.frame(width:width)
    }
}

// The popover gets its own NSWindow after SwiftUI's first appearance.
struct PreviewKeys: NSViewRepresentable {
    @MainActor static func focus(in view:NSView) -> Bool {
        if let receiver = view as? Receiver {
            return receiver.window?.makeFirstResponder(receiver) == true
        }
        return view.subviews.contains { focus(in:$0) }
    }
    let handle: (UInt16) -> Void
    final class Receiver: NSView {
        var handle: ((UInt16) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }
        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
        override func keyDown(with event:NSEvent) {
            if [125,126,36,76,53].contains(event.keyCode),
               event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
                handle?(event.keyCode)
            } else { super.keyDown(with:event) }
        }
    }
    func makeNSView(context:Context) -> Receiver { Receiver() }
    func updateNSView(_ view:Receiver,context:Context) { view.handle = handle }
}
