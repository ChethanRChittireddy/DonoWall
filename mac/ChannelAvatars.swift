import SwiftUI
import ImageIO

// Only open channels refresh pictures. Recent rows are memory-only readers.
@MainActor
final class ChannelAvatars: ObservableObject {
    static let shared = ChannelAvatars()
    struct Entry: Codable, Sendable {
        let url: URL
        let png: Data
    }
    @Published private(set) var images: [String:NSImage] = [:]
    private var entries: [String:Entry] = [:]
    private var pending: [String:(url:URL,task:Task<Void,Never>)] = [:]
    private var recent = Set<String>()
    private var retained = Set<String>()
    private let io = DispatchQueue(label:"DonoWall.channelAvatars",qos:.utility)
    private let file: URL
    private var loaded = false
    private let download: (URL) async throws -> Data

    init(file:URL? = nil, download: @escaping (URL) async throws -> Data = { url in
        let (data,response) = try await URLSession.shared.data(for:URLRequest(url:url,timeoutInterval:12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }) {
        self.download = download
        self.file = file ?? URL.cachesDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DonoWall",isDirectory:true)
            .appendingPathComponent("recent-avatars.plist")
    }

    func retain(recent names:[String],open:[String]) {
        let next = Set(names.prefix(12))
        let keep = next.union(open)
        guard !loaded || next != recent || keep != retained else { return }
        recent = next
        retained = keep
        for key in Array(pending.keys) where !keep.contains(key) {
            pending.removeValue(forKey:key)?.task.cancel()
        }
        entries = entries.filter { keep.contains($0.key) }
        images = images.filter { keep.contains($0.key) }
        if !loaded {
            loaded = true
            io.async { [file] in
                let saved = Self.read(file)
                DispatchQueue.main.async {
                    for (name,entry) in saved where self.recent.contains(name) && self.entries[name] == nil {
                        guard let image = Self.image(entry) else { continue }
                        self.entries[name] = entry
                        self.images[name] = image
                    }
                    self.save()
                }
            }
        } else { save() }
    }

    nonisolated static func read(_ file:URL) -> [String:Entry] {
        guard let data = try? Data(contentsOf:file), data.count < 1024*1024,
              let saved = try? PropertyListDecoder().decode([String:Entry].self,from:data) else { return [:] }
        return saved
    }

    private func save() {
        let saved = entries.filter { recent.contains($0.key) }
        io.async { [file] in
            if saved.isEmpty { try? FileManager.default.removeItem(at:file); return }
            try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? PropertyListEncoder().encode(saved).write(to:file,options:.atomic)
        }
    }

    private static func image(_ entry:Entry) -> NSImage? {
        guard let image = NSImage(data:entry.png) else { return nil }
        image.size = NSSize(width:18,height:18)
        return image
    }

    nonisolated private static func thumbnail(_ data:Data) -> Data? {
        guard data.count <= 4*1024*1024,
              let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:64]
        let result = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              let output = CGImageDestinationCreateWithData(result,"public.png" as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(output,image,nil)
        return CGImageDestinationFinalize(output) ? result as Data : nil
    }

    // Request the small Twitch rendition for known profile URLs only. Keep the
    // original URL as the cache identity so existing disk entries stay valid.
    nonisolated static func smallURL(_ url:URL) -> URL {
        guard url.scheme == "https", url.host == "static-cdn.jtvnw.net",
              url.path.hasPrefix("/jtv_user_pictures/"),
              var parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return url }
        parts.percentEncodedPath = parts.percentEncodedPath.replacingOccurrences(
            of:#"-(600x600|300x300)(?=\.[^./]+$)"#,with:"-70x70",options:.regularExpression)
        return parts.url ?? url
    }

    func refresh(_ login:String, url:URL?) {
        guard retained.contains(login), let url, url.scheme == "https", url.host == "static-cdn.jtvnw.net",
              pending[login]?.url != url else { return }
        pending.removeValue(forKey:login)?.task.cancel()
        guard entries[login]?.url != url else { return }
        let task = Task { [weak self,download] in
            defer { if !Task.isCancelled { self?.pending[login] = nil } }
            let small = Self.smallURL(url)
            var thumbnail: Data?
            for source in small == url ? [url] : [small,url] {
                guard !Task.isCancelled else { return }
                guard let data = try? await download(source), !Task.isCancelled else { continue }
                thumbnail = await Task.detached(priority:.utility) { Self.thumbnail(data) }.value
                if thumbnail != nil { break }
            }
            guard let png = thumbnail, !Task.isCancelled, let self, retained.contains(login) else { return }
            let entry = Entry(url:url,png:png)
            guard let photo = Self.image(entry) else { return }
            entries[login] = entry
            images[login] = photo
            if recent.contains(login) { save() }
        }
        pending[login] = (url,task)
    }
}

struct ChannelPicture: View {
    @ObservedObject private var cache = ChannelAvatars.shared
    let login: String
    let size: CGFloat
    var body: some View {
        Group {
            if let photo = cache.images[login] { Image(nsImage:photo).resizable().scaledToFill() }
            else {
                Circle().fill(.purple.opacity(0.25))
                    .overlay(Text(String(login.prefix(1)).uppercased()).font(.system(size:size*0.5,weight:.semibold)))
            }
        }.frame(width:size,height:size).clipShape(Circle()).accessibilityHidden(true)
    }
}
