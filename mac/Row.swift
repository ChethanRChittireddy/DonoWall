import AppKit
import CoreText

// All Core Text objects in this baseline stay on the main thread.
@MainActor
final class Row {
    static let colors: [NSColor] = [.systemMint, .systemOrange, .systemPink, .systemCyan, .systemYellow, .systemPurple]
    let message: ChatMessage
    var y: CGFloat = 0
    var height: CGFloat { CGFloat(lines.count) * 22 + 6 }
    var lines: [CTLine] = []
    var hearts: [CGPoint] = []

    init(_ message: ChatMessage, width: CGFloat) {
        self.message = message
        layout(width)
    }

    func layout(_ width: CGFloat) {
        lines.removeAll(keepingCapacity: true)
        hearts.removeAll(keepingCapacity: true)
        let prefix = message.author + "  "
        let text = NSMutableAttributedString(string: prefix + message.body, attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(white: 0.91, alpha: 1)
        ])
        text.addAttributes([.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                            .foregroundColor: Self.colors[Int(message.color) % Self.colors.count]],
                           range: NSRange(location: 0, length: prefix.utf16.count))
        var slots: [Int] = []
        while true {
            let range = (text.string as NSString).range(of: ":heart:")
            guard range.location != NSNotFound else { break }
            slots.append(range.location)
            text.replaceCharacters(in: range, with: NSAttributedString(string: " ", attributes: [
                .font: NSFont.systemFont(ofSize: 18)
            ]))
        }
        let setter = CTTypesetterCreateWithAttributedString(text)
        var start = 0
        while start < text.length {
            let count = CTTypesetterSuggestLineBreak(setter, start, max(80, width - 36))
            guard count > 0 else { break }
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: count))
            for i in slots where i >= start && i < start + count {
                hearts.append(CGPoint(x: 18 + CTLineGetOffsetForStringIndex(line, i, nil) + 9,
                                      y: CGFloat(lines.count) * 22 + 14))
            }
            lines.append(line)
            start += count
        }
    }

    func draw(_ context: CGContext, pulse: CGFloat) {
        context.saveGState()
        context.translateBy(x: 0, y: y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        for (index, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: 18, y: -19 - CGFloat(index) * 22)
            CTLineDraw(line, context)
        }
        context.setFillColor(NSColor.systemPink.cgColor)
        for point in hearts {
            context.saveGState()
            context.translateBy(x: point.x, y: -point.y)
            context.scaleBy(x: pulse, y: pulse)
            context.move(to: CGPoint(x: 0, y: -7))
            context.addCurve(to: CGPoint(x: 0, y: 5), control1: CGPoint(x: -16, y: 4), control2: CGPoint(x: -5, y: 11))
            context.addCurve(to: CGPoint(x: 0, y: -7), control1: CGPoint(x: 5, y: 11), control2: CGPoint(x: 16, y: 4))
            context.fillPath()
            context.restoreGState()
        }
        context.restoreGState()
    }
}
