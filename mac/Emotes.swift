import AppKit
import ImageIO

enum EmoteKey: Hashable, Sendable {
    case cat, dance, twitch(String), bttv(String), seven(String), ffz(URL), badge(URL)

    var provider: String {
        switch self {
        case .cat, .dance, .bttv: return "BetterTTV"
        case .twitch, .badge: return "Twitch"
        case .seven: return "7TV"
        case .ffz: return "FrankerFaceZ"
        }
    }

    var url: URL {
        switch self {
        case .bttv(let id): return URL(string: "https://cdn.betterttv.net/emote/\(id)/2x")!
        case .seven(let id): return URL(string: "https://cdn.7tv.app/emote/\(id)/2x.webp")!
        case .ffz(let url), .badge(let url): return url
        case .cat: return URL(string: "https://cdn.betterttv.net/emote/5f1b0186cf6d2144653d2970/2x")!
        case .dance: return URL(string: "https://cdn.betterttv.net/emote/566ca38765dbbdab32ec0560/2x")!
        case .twitch(let id): return URL(string: "https://static-cdn.jtvnw.net/emoticons/v2/\(id)/default/dark/2.0")!
        }
    }
}

// Materialize pixels on a worker. A frame lookup during drawing never decodes.
final class Animation: @unchecked Sendable {
    let images: [CGImage]
    let ends: [Double]
    let bytes: Int

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              (1...512).contains(CGImageSourceGetCount(source)) else { return nil }
        var frames: [CGImage] = [], times: [Double] = []
        var duration = 0.0, cost = 0
        for i in 0..<CGImageSourceGetCount(source) {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int,
                  let h = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...256).contains(w), (1...256).contains(h),
                  let image = CGImageSourceCreateImageAtIndex(source, i,
                      [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            cost += image.bytesPerRow * image.height
            guard cost <= 20 * 1024 * 1024 else { return nil }
            let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                ?? props[kCGImagePropertyWebPDictionary] as? [CFString: Any]
                ?? props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            duration += max(0.02, delay)
            frames.append(image)
            times.append(duration)
        }
        images = frames
        ends = times
        bytes = cost
    }

    func index(at time: Double) -> Int {
        guard images.count > 1 else { return 0 }
        let t = time.truncatingRemainder(dividingBy: ends.last!)
        var lo = 0, hi = ends.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if t < ends[mid] { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}

@MainActor
final class Emotes {
    static let shared = Emotes()
    private var cache: [EmoteKey: Animation] = [:]
    private var recency: [EmoteKey: Double] = [:]
    private var loading = Set<EmoteKey>()
    private var retry: [EmoteKey: Double] = [:]
    private(set) var bytes = 0
    static let limit = 48 * 1024 * 1024

    func shouldWait(_ key: EmoteKey, now: Double) -> Bool {
        loading.contains(key) || now >= retry[key, default: 0]
    }

    // Playback must not trigger a fresh download on every tick after eviction.
    func cached(_ key: EmoteKey, now: Double) -> Animation? {
        guard let hit = cache[key] else { return nil }
        recency[key] = now
        return hit
    }

    func animation(_ key: EmoteKey, now: Double) -> Animation? {
        if let hit = cached(key,now:now) { return hit }
        guard loading.count < 4, !loading.contains(key), now >= retry[key, default: 0] else { return nil }
        loading.insert(key)
        Task {
            let result = await Task.detached(priority: .utility) { () -> Animation? in
                let request = URLRequest(url: key.url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 12)
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      data.count <= 6 * 1024 * 1024 else { return nil }
                return Animation(data)
            }.value
            loading.remove(key)
            guard let result else {
                if retry.count > 512 { retry.removeAll() }
                retry[key] = CACurrentMediaTime() + 60
                return
            }
            retry[key] = nil
            while bytes + result.bytes > Self.limit,
                  let oldest = recency.min(by: { $0.value < $1.value })?.key {
                bytes -= cache.removeValue(forKey: oldest)!.bytes
                recency[oldest] = nil
            }
            cache[key] = result
            bytes += result.bytes
            recency[key] = CACurrentMediaTime()
        }
        return nil
    }
}
