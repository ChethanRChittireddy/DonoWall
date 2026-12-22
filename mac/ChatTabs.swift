import SwiftUI

struct TabSizing {
    let visible: Range<Int>
    let width: CGFloat
    let overflow: Int
    init(space: CGFloat, count: Int, selected: Int) {
        let fits = CGFloat(count) * 118 <= space
        let capacity = fits ? count : min(count,max(1,Int((space-38)/112)))
        let start = max(0,min(selected-capacity/2,count-capacity))
        visible = start..<(start+capacity)
        overflow = count-capacity
        width = max(1,min(190,(space-(overflow > 0 ? 38 : 0))/CGFloat(max(1,capacity))))
    }
}

struct ChatThumbnail: View {
    @ObservedObject var tab: Controls
    var size: CGFloat = 21
    var body: some View {
        Group {
            if let login = tab.channel { ChannelPicture(login:login,size:size) }
            else { Image(systemName:"play.circle.fill").resizable() }
        }.frame(width:size,height:size).clipShape(Circle()).accessibilityHidden(true)
            .task(id:tab.channel) {
                guard !tab.active, tab.channelInfo == nil, let login = tab.channel else { return }
                try? await Task.sleep(for:.milliseconds(300))
                guard !Task.isCancelled, !tab.active, tab.channelInfo == nil else { return }
                let info = await ChannelInfo.fetch(login)
                if !Task.isCancelled && tab.channelInfo == nil { tab.channelInfo = info }
            }
            .overlay(Circle().strokeBorder(.white.opacity(0.15)))
    }
}

struct CloseChatButton: View {
    let tab: Controls
    let tabs: Tabs
    var onClose: () -> Void = {}
    @LocalState private var hovered = false
    var body: some View {
        Button {
            onClose()
            tabs.close(tab)
        } label: {
            Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width:20,height:20)
                .background(.primary.opacity(hovered ? 0.13 : 0),in:Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).background(HandCursor()).onHover { hovered = $0 }
        .help("Close " + tab.title).accessibilityLabel("Close " + tab.title)
    }
}

struct TabClose: ViewModifier {
    let tab: Controls
    let tabs: Tabs
    var onClose: () -> Void = {}
    @LocalState private var hovered = false

    func body(content:Content) -> some View {
        content.contentShape(Rectangle())
            .overlay(alignment:.trailing) {
                if tab.channel != nil && hovered {
                    CloseChatButton(tab:tab,tabs:tabs,onClose:onClose).padding(.trailing,5)
                }
            }
            .onHover { hovered = $0 }
    }
}

struct TabStrip<Active:View>: View {
    @ObservedObject var tabs: Tabs
    @ObservedObject private var inbox = Mentions.shared
    let showAll: () -> Void
    @ViewBuilder let active: () -> Active

    private func hint(_ tab:Controls) -> String {
        var lines = [tab.channelInfo?.displayName ?? tab.title]
        if let other = tabs.companion(tab) { lines.append("Split with " + other.title) }
        if tab.status != "Connected" { lines.append(tab.status) }
        if let stream = tab.channelInfo?.stream, !tab.infoStale {
            if let since = stream.liveSince { lines.append(since) }
            if let title = stream.title { lines.append(String(title.prefix(90))) }
            if let count = stream.audienceCount { lines.append("Last seen · " + count.formatted() + " viewers") }
        }
        return lines.joined(separator:"\n")
    }

    private func unread(_ tab:Controls) -> Bool {
        inbox.hasUnread(tab.channel) || inbox.hasUnread(tabs.companion(tab)?.channel)
    }

    private func otherTab(_ tab:Controls) -> some View {
        Button { tabs.select(tab) } label: {
            HStack(spacing:6) {
                HStack(spacing:-9) {
                    if let other = tabs.companion(tab) { ChatThumbnail(tab:other) }
                    ChatThumbnail(tab:tab)
                }
                Text(tab.channelInfo?.displayName ?? tab.channel ?? "Replay")
                    .font(.system(size:12,weight:.medium)).lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength:0)
                if unread(tab) { Image(systemName:"at.circle.fill").foregroundStyle(.tint).accessibilityLabel("Unread mention") }
            }.padding(.leading,7).padding(.trailing,28).frame(height:29).contentShape(Capsule())
        }.buttonStyle(.plain).background(HandCursor())
            .background(.primary.opacity(0.045),in:Capsule())
            .help(hint(tab))
            .contextMenu {
                Button("Open") { tabs.select(tab) }
                if tabs.companion(tab) == nil && tabs.split == nil {
                    Button("Split with " + tabs.current.title) { tabs.pin(tab) }
                }
                if tab.channel != nil { Button("Close " + tab.title) { tabs.close(tab) } }
            }
    }

    var body: some View {
        let list = tabs.headerTabs
        GeometryReader { proxy in
            let sizing = TabSizing(space:proxy.size.width,count:list.count,selected:list.firstIndex(where:{ $0 === tabs.current }) ?? 0)
            HStack(spacing:0) {
                ForEach(list[sizing.visible]) { tab in
                    Group {
                        if tab === tabs.current {
                            active().padding(.leading,6).padding(.trailing,28).frame(maxWidth:.infinity,alignment:.leading)
                                .frame(height:32).background(.primary.opacity(0.09),in:Capsule())
                                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                        } else { otherTab(tab) }
                    }.frame(width:max(1,sizing.width-4))
                        .modifier(TabClose(tab:tab,tabs:tabs))
                        .padding(.trailing,4)
                }
                if sizing.overflow > 0 {
                    Button(action:showAll) { Text("+\(sizing.overflow)").font(.caption.monospacedDigit()).frame(width:36,height:28).contentShape(Rectangle()) }
                        .background(HandCursor()).help("Show all chats")
                }
            }.frame(height:34)
        }.frame(height:34)
    }
}
