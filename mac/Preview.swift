import SwiftUI

// Keep the timeline in place even when paused so the native editor retains
// focus and undo history. Hold only poster frames outside the bounded cache.
struct EmotePlayback<Content: View>: View {
    let keys: Set<EmoteKey>
    @ViewBuilder let content: ([EmoteKey:CGImage]) -> Content
    @LocalState private var posters = [EmoteKey:CGImage]()
    @ObservedObject private var prefs = Preferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduce

    static func frames(_ posters: [EmoteKey:CGImage], playing: [EmoteKey], now: Double) -> [EmoteKey:CGImage] {
        var result = posters
        for key in playing {
            if let clip = Emotes.shared.cached(key,now:now) {
                result[key] = clip.images[clip.index(at:now)]
            }
        }
        return result
    }

    var body: some View {
        let now = CACurrentMediaTime()
        let playing = reduce || !prefs.animate ? [] : posters.keys.filter {
            keys.contains($0) && (Emotes.shared.cached($0,now:now)?.images.count ?? 0) > 1
        }
        TimelineView(.animation(minimumInterval:1.0/30,paused:playing.isEmpty)) { _ in
            content(Self.frames(posters,playing:playing,now:CACurrentMediaTime()))
        }
        .task(id:keys) { await resolveFrames(keys,into:$posters) }
    }
}

struct EmotePreview: View {
    let slot: Row.Slot
    var body: some View {
        VStack(spacing: 8) {
            EmotePlayback(keys:[slot.key]) { frames in
                if let frame = frames[slot.key] {
                    Image(decorative:frame,scale:1).resizable().scaledToFit()
                } else { Text("Preview unavailable").foregroundStyle(.secondary) }
            }.frame(width: 128, height: 128)
            HStack(spacing: 6) {
                ProviderIcon(name: slot.key.provider, size: 18)
                Text(slot.name).font(.headline).textSelection(.enabled)
            }
            .help(slot.name + " · " + slot.key.provider)
            Button("Copy name") { copyString(slot.name) }
        }.padding(18).frame(width: 208)
    }
}

@MainActor
func copyString(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
}

final class ChatScrollView: NSScrollView {
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var switched = false
    override func scrollWheel(with event: NSEvent) {
        guard Preferences.shared.swipe, event.hasPreciseScrollingDeltas, !event.phase.isEmpty else {
            super.scrollWheel(with: event); return
        }
        if event.phase.contains(.began) { dx = 0; dy = 0; switched = false }
        dx += event.scrollingDeltaX
        dy += abs(event.scrollingDeltaY)
        if abs(dx) > dy * 2 && !switched && abs(dx) >= 75 {
            switched = true
            (documentView as? Transcript)?.controls.switchBy?(dx < 0 ? 1 : -1)
        } else if !switched && abs(dx) <= dy * 2 { super.scrollWheel(with: event) }
    }
}
