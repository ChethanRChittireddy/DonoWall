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

struct ReplySwipe {
    private var x: CGFloat = 0
    private var vertical: CGFloat = 0
    private var rejected = false
    private(set) var horizontal = false
    var ready: Bool { horizontal && x >= 75 }
    var reveal: CGFloat {
        guard horizontal else { return 0 }
        let distance = max(0,x - 5)
        return min(distance,52) + 18 * (1 - exp(-max(0,distance - 52)/32))
    }
    mutating func move(_ dx:CGFloat,_ dy:CGFloat) {
        guard !rejected else { return }
        x += dx
        vertical += abs(dy)
        if !horizontal && max(abs(x),vertical) >= 6 {
            horizontal = x > 2 * vertical
            rejected = !horizontal
        }
    }
}

final class ChatScrollView: NSScrollView {
    private var gesture = ReplySwipe()
    private weak var target: Row?
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var switched = false
    override func scrollWheel(with event: NSEvent) {
        let mode = Preferences.shared.swipe
        if mode != .reply || event.phase.contains(.began) {
            if target != nil { (documentView as? Transcript)?.endSwipeReply(commit:false) }
            target = nil
        }
        guard mode != .off, event.hasPreciseScrollingDeltas, !event.phase.isEmpty else {
            super.scrollWheel(with: event); return
        }
        if mode == .reply, let transcript = documentView as? Transcript {
            if event.phase.contains(.began) {
                gesture = ReplySwipe()
                target = transcript.replyTarget(at:transcript.convert(event.locationInWindow,from:nil))
            }
            guard let row = target else { super.scrollWheel(with:event); return }
            // Follow physical finger movement regardless of the natural scrolling setting.
            let movement = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            gesture.move(movement,event.scrollingDeltaY)
            if gesture.horizontal { transcript.updateSwipeReply(row,gesture) }
            if event.phase.contains(.cancelled) || event.phase.contains(.ended) {
                target = nil
                transcript.endSwipeReply(commit:gesture.ready && !event.phase.contains(.cancelled))
            }
            if !gesture.horizontal { super.scrollWheel(with:event) }
            return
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
