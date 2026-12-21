// swiftc mac/ChannelAvatars.swift scripts/test-avatars.swift -o .build/test-avatars && .build/test-avatars
import AppKit

@main
struct AvatarTests {
    @MainActor static func waitFor(_ test: () -> Bool) async throws {
        for _ in 0..<100 {
            if test() { return }
            try await Task.sleep(for:.milliseconds(20))
        }
        throw URLError(.timedOut)
    }

    @MainActor static func main() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let first = URL(string:"https://static-cdn.jtvnw.net/old.png")!
        let second = URL(string:"https://static-cdn.jtvnw.net/new.png")!
        let broken = URL(string:"https://static-cdn.jtvnw.net/bad.png")!
        var calls = 0
        let source: (URL) async throws -> Data = { url in
            calls += 1
            if url == broken { return Data() }
            let file = url == first ? "Twitch" : "BetterTTV"
            return try Data(contentsOf:URL(fileURLWithPath:"mac/Providers/" + file + ".png"))
        }
        let cache = ChannelAvatars(file:file,download:source)
        cache.retain(recent:["demo"],open:["demo"])
        cache.refresh("demo",url:first)
        try await waitFor { ChannelAvatars.read(file)["demo"]?.url == first }
        let restored = ChannelAvatars(file:file,download:source)
        restored.retain(recent:["demo"],open:[])
        try await waitFor { restored.images["demo"] != nil }
        let photo = restored.images["demo"]
        restored.refresh("demo",url:first)
        precondition(calls == 1)
        print("PASS recent avatar restores with no download")
        restored.refresh("demo",url:broken)
        try await waitFor { calls == 2 }
        try await Task.sleep(for:.milliseconds(100))
        precondition(restored.images["demo"] === photo && ChannelAvatars.read(file)["demo"]?.url == first)
        print("PASS corrupt replacement keeps previous avatar")
        restored.refresh("demo",url:second)
        try await waitFor { ChannelAvatars.read(file)["demo"]?.url == second }
        precondition(restored.images["demo"] !== photo)
        print("PASS changed logo replaces disk and memory copies")
        restored.retain(recent:[],open:[])
        try await waitFor { !FileManager.default.fileExists(atPath:file.path) }
        precondition(restored.images.isEmpty)
        print("PASS clearing recent history removes cached pictures")
    }
}
