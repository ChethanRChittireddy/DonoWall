import SwiftUI

struct ProviderIcon: View {
    let name: String
    var size: CGFloat = 16
    private static let images: [String:NSImage] = {
        var icons = [String:NSImage]()
        for provider in ["Twitch", "7TV", "BetterTTV", "FrankerFaceZ"] {
            if let url = Bundle.main.url(forResource: provider, withExtension: provider == "7TV" ? "svg" : "png"),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = provider == "7TV"
                icons[provider] = image
            }
        }
        return icons
    }()
    var body: some View {
        Group {
            if let image = Self.images[name] {
                Image(nsImage: image).resizable().scaledToFit().foregroundStyle(.primary)
            } else {
                Text(String(name.prefix(1))).font(.caption.bold())
            }
        }.frame(width:size,height:size).help(name).accessibilityLabel(name)
    }
}
