import Foundation

struct Catalog: Sendable {
    var dimensions: [EmoteKey:CGSize] = [:]
    var words: [String: EmoteKey] = [:]
    var badges: [String: EmoteKey] = [:]
    var overlays = Set<String>()

    static var replay: Catalog {
        var set = Catalog()
        let wide = EmoteKey.seven("01F8CP2J900004N284CER2MVEW")
        let sad = EmoteKey.seven("01EZPG1FN80001SNAW00ADK2DY")
        set.words = ["WideEgg":wide, "Sadge":sad]
        set.dimensions = [wide:CGSize(width:96,height:32),sad:CGSize(width:42,height:32)]
        return set
    }

    static let globals = Task.detached(priority: .utility) { await fetch(nil) }

    mutating func merge(_ other: Catalog) {
        for (word, key) in other.words {
            words[word] = key
            if other.overlays.contains(word) { overlays.insert(word) } else { overlays.remove(word) }
        }
        dimensions.merge(other.dimensions) { _, b in b }
        badges.merge(other.badges) { _, b in b }
    }

    static func fetch(_ room: String?) async -> Catalog {
        let endpoints = [
            room.map { "https://7tv.io/v3/users/twitch/" + $0 } ?? "https://7tv.io/v3/emote-sets/global",
            room.map { "https://api.betterttv.net/3/cached/users/twitch/" + $0 } ?? "https://api.betterttv.net/3/cached/emotes/global",
            room.map { "https://api.frankerfacez.com/v1/room/id/" + $0 } ?? "https://api.frankerfacez.com/v1/set/global"
        ] + (room == nil ? ["https://api.ivr.fi/v2/twitch/badges/global"] : [])
        return await withTaskGroup(of: (Int, Catalog).self) { group in
            for (i, path) in endpoints.enumerated() {
                group.addTask {
                    let request = URLRequest(url: URL(string: path)!, timeoutInterval: 8)
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return (i, Catalog()) }
                    return (i, parse(data, provider: i))
                }
            }
            var parts = [Int: Catalog]()
            for await (i, part) in group { parts[i] = part }
            var result = Catalog()
            for i in endpoints.indices { if let part = parts[i] { result.merge(part) } }
            return result
        }
    }

    static func parse(_ data: Data, provider: Int) -> Catalog {
        typealias Object = [String: Any]
        var out = Catalog()
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return out }
        let obj = root as? Object ?? [:]
        func valid(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.count < 100 && value.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45
            }
        }
        switch provider {
        case 0:
            let set = obj["emote_set"] as? Object ?? obj
            for item in set["emotes"] as? [Object] ?? [] {
                guard let id = item["id"] as? String, valid(id), let name = item["name"] as? String else { continue }
                out.words[name] = .seven(id)
                if let host = (item["data"] as? Object)?["host"] as? Object,
                   let files = host["files"] as? [Object],
                   let first = files.first(where: { $0["name"] as? String == "1x.webp" }),
                   let w = first["width"] as? Int, let h = first["height"] as? Int,
                   (1...256).contains(w), (1...128).contains(h) {
                    out.dimensions[.seven(id)] = CGSize(width:w,height:h)
                }
                let flags = (item["data"] as? Object)?["flags"] as? Int ?? 0
                if flags & 256 != 0 || (item["flags"] as? Int ?? 0) & 1 != 0 { out.overlays.insert(name) }
            }
        case 1:
            let list = root as? [Object] ?? ((obj["sharedEmotes"] as? [Object] ?? []) + (obj["channelEmotes"] as? [Object] ?? []))
            for item in list {
                guard let id = item["id"] as? String, valid(id), let name = item["code"] as? String else { continue }
                out.words[name] = .bttv(id)
            }
        case 2:
            for set in (obj["sets"] as? [String: Object] ?? [:]).values {
                for item in set["emoticons"] as? [Object] ?? [] {
                    guard let id = item["id"] as? Int, let name = item["name"] as? String else { continue }
                    let urls = item["animated"] as? Object ?? item["urls"] as? Object
                    guard let path = (urls?["2"] ?? urls?["1"]) as? String,
                          let url = URL(string: path.hasPrefix("//") ? "https:" + path : path),
                          url.scheme == "https", url.host == "cdn.frankerfacez.com", id > 0 else { continue }
                    out.words[name] = .ffz(url)
                    if let w = item["width"] as? Int, let h = item["height"] as? Int,
                       (1...256).contains(w), (1...128).contains(h) {
                        out.dimensions[.ffz(url)] = CGSize(width:w,height:h)
                    }
                }
            }
        default:
            for set in (root as? [Object] ?? obj["data"] as? [Object] ?? []) {
                guard let key = set["set_id"] as? String else { continue }
                for version in set["versions"] as? [Object] ?? [] {
                    guard let id = version["id"] as? String, let path = version["image_url_2x"] as? String,
                          let url = URL(string: path), url.scheme == "https", url.host == "static-cdn.jtvnw.net" else { continue }
                    out.badges[key + "/" + id] = .badge(url)
                }
            }
        }
        return out
    }
}
