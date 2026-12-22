import SwiftUI

struct StreamStats: View {
    let viewers: Int?
    let start: Date?
    let now: Date
    @Environment(\.locale) private var locale

    static func count(_ value: Int?, locale: Locale) -> String? {
        guard let value, value >= 0 else { return nil }
        return value.formatted(.number.locale(locale).notation(.compactName).precision(.fractionLength(0...1)))
    }

    static func uptime(from start: Date, at now: Date, short: Bool = false) -> String? {
        let seconds = now.timeIntervalSince(start)
        guard seconds >= 0, seconds.isFinite, seconds / 60 < Double(Int.max) else { return nil }
        let minutes = Int(seconds / 60)
        if minutes == 0 { return "<1m" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        return short ? "\(hours)h" : "\(hours)h \(minutes % 60)m"
    }

    var body: some View {
        let count = Self.count(viewers,locale:locale)
        let duration = start.flatMap { Self.uptime(from:$0,at:now) }
        let short = start.flatMap { Self.uptime(from:$0,at:now,short:true) }
        // Keep each number intact. Even a localized count can exceed a narrow tab.
        ViewThatFits(in:.horizontal) {
            if let duration {
                Text([count,duration].compactMap { $0 }.joined(separator:" · ")).fixedSize()
            }
            if let short, short != duration {
                Text([count,short].compactMap { $0 }.joined(separator:" · ")).fixedSize()
            }
            if let count { Text(count).fixedSize() }
            Text("Live").fixedSize()
            Color.clear.frame(width:0,height:0)
        }
        .font(.system(size:10,weight:.medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
    }
}
