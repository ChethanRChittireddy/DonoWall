import Foundation

struct ChannelHistory {
    static let limit = 50
    struct Entry {
        var message: ChatMessage
        let date: Date
    }
    private struct Response: Decodable { let messages: [String] }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config)
    }()

    static func decode(_ lines: [String], channel: String, before: Date) -> [Entry] {
        var seen = Set<String>()
        var entries = [Entry]()
        for line in lines.suffix(limit) {
            guard line.utf8.count <= 16384, line.first == "@",
                  let fields = line.split(separator: " ", maxSplits: 1).first else { continue }
            let tags = fields.dropFirst().split(separator: ";")
            guard !tags.contains("rm-deleted=1"), !tags.contains("deleted=1"),
                  let stamp = tags.first(where: { $0.hasPrefix("tmi-sent-ts=") }),
                  let ms = Int64(stamp.dropFirst("tmi-sent-ts=".count)), ms > 0 else { continue }
            let date = Date(timeIntervalSince1970: Double(ms) / 1000)
            guard date < before, case .message(let message) = parseChat(line: line, channel: channel),
                  !message.remoteId.isEmpty, seen.insert(message.remoteId).inserted else { continue }
            entries.append(Entry(message: message, date: date))
        }
        return entries
    }

    static func fetch(_ channel: String, before: Date, after: Date? = nil) async -> [Entry] {
        let cutoff = Int64(before.timeIntervalSince1970 * 1000)
        let lower = after.map { "&after=\(Int64($0.timeIntervalSince1970 * 1000))" } ?? ""
        let path = "https://recent-messages.robotty.de/api/v2/recent-messages/\(channel)"
        guard let url = URL(string: path + "?limit=\(limit)&before=\(cutoff)\(lower)&hide_moderated_messages=true&hide_moderation_messages=true"),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 1_048_576,
              let response = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return decode(response.messages, channel: channel, before: before).filter { $0.date > (after ?? .distantPast) }
    }
}
