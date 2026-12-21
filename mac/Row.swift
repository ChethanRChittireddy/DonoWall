import AppKit
import CoreText

// All Core Text objects in this baseline stay on the main thread.
@MainActor
final class Row {
    // Keep wrapped lines closer together than adjacent messages.
    private var tops: [CGFloat] = []
    private var heights: [CGFloat] = []
    private func lineAt(_ y: CGFloat) -> Int {
        tops.lastIndex(where: { $0 <= y }) ?? 0
    }
    private var layoutWidth: CGFloat = 0
    private var gap: CGFloat = 4
    private var textSize: CGFloat = 15
    private var stamp: String?
    private var stampWidth: CGFloat { stamp == nil ? 0 : 38 }
    var highlighted = false
    weak var parent: Row?
    private let previewBody: Bool
    var sourceName: String?
    var replyHeight: CGFloat {
        if previewBody { return 0 }
        return (message.parentId.isEmpty ? 0 : 18) + (message.sourceRoom.isEmpty ? 0 : 16)
    }
    var hasParent: Bool { !message.parentId.isEmpty && !previewBody }
    private var inset: CGFloat { previewBody ? 0 : Self.inset }
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private var textOffset: CGFloat = 0
    static let inset: CGFloat = 14
    private var baseline: CGFloat { replyHeight + ((heights.first ?? 22)/2).rounded(.down) + textOffset }
    static let colors = [0x72DAC7, 0xFFB586, 0xFF95AB, 0x80CAFF, 0xE5CB7A, 0xC5A3FA].map {
        NSColor(srgbRed: CGFloat($0 >> 16) / 255, green: CGFloat(($0 >> 8) & 255) / 255,
                blue: CGFloat($0 & 255) / 255, alpha: 1)
    }
    static let quietColors = colors.map { color in
        NSColor(calibratedHue: color.hueComponent, saturation: 0.17, brightness: 0.68, alpha: 1)
    }
    private var minimal = false
    private var badgeSize: CGFloat { minimal ? 13 : 16 }
    private var badgeStep: CGFloat { badgeSize + 3 }
    let received: Date
    let historical: Bool
    var endsHistory = false
    var height: CGFloat { contentHeight + (endsHistory ? 24 : 0) }
    static let mentionPattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_@])@([A-Za-z0-9_]{1,25})(?![\p{L}\p{N}_])"#)
    var mentions: [(range: NSRange, login: String)] = []
    let message: ChatMessage
    var y: CGFloat = 0
    private(set) var contentHeight: CGFloat = 0
    var lines: [CTLine] = []
    struct Slot {
        let key: EmoteKey
        let rect: CGRect
        let name: String
        let position: Int
    }
    var slots: [Slot] = []
    var rendered = "" as NSString
    var replacements: [Int:String] = [:]
    var links: [(NSRange, URL)] = []
    private var roles: [(String, EmoteKey?, CGImage?)] = []
    var catalog: Catalog
    private var firstInset: CGFloat { inset + stampWidth + CGFloat(roles.count) * badgeStep }
    static let roleImages: [String: CGImage] = {
        var result: [String: CGImage] = [:]
        let styles: [(String, String, NSColor)] = [
            ("moderator", "shield.fill", .systemGreen), ("vip", "diamond.fill", .systemPink),
            ("subscriber", "star.fill", .systemPurple), ("premium", "crown.fill", .systemBlue),
            ("broadcaster", "video.fill", .systemRed), ("founder", "flag.fill", .systemOrange),
            ("bits", "sparkles", .systemTeal), ("sub-gifter", "gift.fill", .systemOrange)
        ]
        for (name, symbol, color) in styles {
            let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { box in
                color.setFill()
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
                let config = NSImage.SymbolConfiguration(paletteColors: [.white])
                if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
                    .withSymbolConfiguration(config) {
                    let scale = 11 / max(icon.size.width, icon.size.height)
                    let w = icon.size.width * scale, h = icon.size.height * scale
                    icon.draw(in: CGRect(x: (16-w)/2, y: (16-h)/2, width: w, height: h))
                }
                return true
            }
            result[name] = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return result
    }()

    init(_ message: ChatMessage, width: CGFloat, catalog: Catalog = Catalog(), historicalDate: Date? = nil, previewBody: Bool = false) {
        self.previewBody = previewBody
        received = historicalDate ?? (message.sentMs > 0 ? Date(timeIntervalSince1970: Double(message.sentMs)/1000) : Date())
        historical = historicalDate != nil
        self.message = message
        self.catalog = catalog
        layout(width)
    }

    func layout(_ width: CGFloat) {
        layoutWidth = width
        lines.removeAll(keepingCapacity: true)
        slots.removeAll(keepingCapacity: true)
        let prefs = Preferences.shared
        minimal = prefs.minimal
        gap = previewBody ? 1 : CGFloat(prefs.spacing)
        textSize = previewBody ? max(13,CGFloat(prefs.fontSize)-1) : CGFloat(prefs.fontSize)
        stamp = prefs.timestamps && !previewBody ? Self.clock.string(from:received) : nil
        highlighted = prefs.rules.highlights(message.body)
        let bodyFont = prefs.chatFont(ofSize:textSize)
        textOffset = (bodyFont.capHeight / 2).rounded() + gap/2
        let minimumHeight = max(textSize + 7, ceil(bodyFont.ascender - bodyFont.descender + bodyFont.leading))
        let scale = CGFloat(prefs.size)/100
        tops.removeAll(keepingCapacity: true)
        heights.removeAll(keepingCapacity: true)
        contentHeight = replyHeight
        replacements.removeAll()
        links.removeAll()
        roles = []
        if prefs.badges && !previewBody {
            for badge in message.badges {
                let key = catalog.badges[badge.key + "/" + badge.version]
                let icon = Self.roleImages[badge.key]
                if key != nil || icon != nil { roles.append((badge.key, key, icon)) }
                if roles.count == 3 { break }
            }
        }
        let palette = minimal ? Self.quietColors : Self.colors
        let text = NSMutableAttributedString(string: previewBody ? "" : message.author + ": ", attributes: [
            .font: prefs.chatFont(ofSize: textSize - (minimal ? 1 : 0),weight:minimal ? .medium : .semibold), .foregroundColor: palette[Int(message.color) % palette.count]
        ])
        if !message.activity.isEmpty {
            let label = message.activity + (message.body.isEmpty ? "" : " · ")
            text.append(NSAttributedString(string:label,attributes:[
                .font:prefs.chatFont(ofSize:textSize-1,weight:.medium),.foregroundColor:NSColor.systemPurple.blended(withFraction:0.5,of:.white) ?? .secondaryLabelColor
            ]))
        }
        let bodyStart = text.length
        let plain: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: NSColor(white: 0.91, alpha: 1)]
        var keys: [(Int, EmoteKey, String)] = []
        var buffer = ""
        func flush() {
            if !buffer.isEmpty { text.append(NSAttributedString(string: buffer, attributes: plain)); buffer = "" }
        }
        for (i, word) in message.body.components(separatedBy: " ").enumerated() {
            let key = message.emotes[word].map(EmoteKey.twitch) ?? catalog.words[word] ??
                (word == "catJAM" ? .cat : word == "SourPls" ? .dance : nil)
            if let key, catalog.overlays.contains(word), message.emotes[word] == nil,
               buffer.isEmpty, let last = keys.last {
                keys.append((last.0,key,word))
                replacements[last.0, default: ""] += " " + word
                continue
            }
            if i > 0 { buffer += " " }
            if let key {
                flush()
                keys.append((text.length, key, word))
                replacements[text.length] = word
                text.append(NSAttributedString(string: "\u{FFFC}", attributes: plain))
            } else if (word.hasPrefix("https://") || word.hasPrefix("http://")),
                      let url = URL(string: word), url.host != nil {
                flush()
                links.append((NSRange(location: text.length, length: word.utf16.count), url))
                text.append(NSAttributedString(string: word, attributes: [.font: bodyFont, .foregroundColor: NSColor.systemTeal]))
            } else { buffer += word }
        }
        flush()
        rendered = text.string as NSString
        mentions.removeAll(keepingCapacity: true)
        if message.body.contains("@") {
            let start = bodyStart
            let body = NSRange(location:start,length:rendered.length-start)
            for match in Self.mentionPattern.matches(in: rendered as String, range: body) {
                guard !links.contains(where: { NSIntersectionRange($0.0,match.range).length > 0 }) else { continue }
                let login = rendered.substring(with: match.range(at:1)).lowercased()
                mentions.append((match.range,login))
                text.addAttributes([.foregroundColor: minimal ? NSColor(srgbRed:0.64, green:0.76, blue:0.82, alpha:1) :
                    NSColor(srgbRed:0.54, green:0.82, blue:1, alpha:1),
                    .font: prefs.chatFont(ofSize:textSize,weight:.medium)], range:match.range)
            }
        }
        // Inline attachments use the 1x geometry, independently of the Retina asset.
        // Layers on the same token share a single advance.
        var sizes = [Int: CGSize]()
        var layers = [CGSize]()
        for (i,key,_) in keys {
            let natural = catalog.dimensions[key] ?? CGSize(width:28,height:28)
            let factor = min(scale, 144/natural.width, 64/natural.height)
            let size = CGSize(width: (natural.width*factor).rounded(.up),height:(natural.height*factor).rounded(.up))
            layers.append(size)
            let prior = sizes[i] ?? .zero
            sizes[i] = CGSize(width:max(prior.width,size.width),height:max(prior.height,size.height))
        }
        for (index, box) in sizes {
            text.addAttribute(NSAttributedString.Key(kCTRunDelegateAttributeName as String),
                              value: Self.advance(box.width), range:NSRange(location:index,length:1))
        }
        let setter = CTTypesetterCreateWithAttributedString(text)
        var start = 0
        while start < text.length {
            let x = lines.isEmpty ? firstInset : inset
            let count = CTTypesetterSuggestLineBreak(setter, start, max(80, width - x - inset))
            guard count > 0 else { break }
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: count))
            let end = start+count
            var lineHeight = minimumHeight
            for (i,box) in sizes where i >= start && i < end {
                lineHeight = max(lineHeight,box.height+1)
            }
            tops.append(contentHeight)
            heights.append(lineHeight)
            for (layer,item) in keys.enumerated() where item.0 >= start && item.0 < end {
                let (i,key,name) = item
                let offset = CTLineGetOffsetForStringIndex(line,i,nil)
                let size = layers[layer]
                let left = x+offset+((sizes[i]?.width ?? size.width)-size.width)/2
                let top = contentHeight + (lineHeight-size.height)/2 + gap/2
                slots.append(Slot(key:key,rect:CGRect(x:left.rounded(),y:top.rounded(),width:size.width,height:size.height),
                                  name:name,position:i))
            }
            contentHeight += lineHeight
            lines.append(line)
            start += count
        }
        contentHeight += gap
        for (i, role) in roles.enumerated() {
            if let key = role.1 {
                slots.append(Slot(key: key, rect: CGRect(x: inset+stampWidth+CGFloat(i)*badgeStep, y: baseline-5-badgeSize/2, width: badgeSize, height: badgeSize),
                                  name: role.0, position: -1))
            }
        }
    }

    // The advance is immutable for the lifetime of the Core Text run.
    private static func advance(_ width: CGFloat) -> CTRunDelegate {
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1,
            dealloc: { ptr in Unmanaged<NSNumber>.fromOpaque(ptr).release() },
            getAscent: { _ in 15 }, getDescent: { _ in 4 },
            getWidth: { ptr in CGFloat(Unmanaged<NSNumber>.fromOpaque(ptr).takeUnretainedValue().doubleValue) })
        let ref = Unmanaged.passRetained(NSNumber(value: Double(width)))
        return CTRunDelegateCreate(&callbacks,ref.toOpaque())!
    }

    func interactiveText(at point: CGPoint) -> (person: String?, link: URL?) {
        let lineIndex = lineAt(point.y)
        guard lines.indices.contains(lineIndex), point.y >= replyHeight else { return (nil,nil) }
        let x = point.x - (lineIndex == 0 ? firstInset : inset)
        let line = lines[lineIndex]
        guard x >= 0 && x < CTLineGetTypographicBounds(line,nil,nil,nil) else { return (nil,nil) }
        let span = CTLineGetStringRange(line)
        func contains(_ range: NSRange) -> Bool {
            let part = NSIntersectionRange(range, NSRange(location:span.location,length:span.length))
            guard part.length > 0 else { return false }
            let left = CTLineGetOffsetForStringIndex(line,part.location,nil)
            let right = CTLineGetOffsetForStringIndex(line,NSMaxRange(part),nil)
            return x >= min(left,right) && x < max(left,right)
        }
        if contains(NSRange(location:0,length:message.author.utf16.count)) { return (message.login,nil) }
        if let mention = mentions.first(where: { contains($0.range) }) { return (mention.login,nil) }
        return (nil,links.first(where: { contains($0.0) })?.1)
    }

    func offset(_ point: CGPoint) -> Int {
        guard !lines.isEmpty else { return 0 }
        let index = min(lines.count-1, max(0, lineAt(point.y)))
        let x = point.x - (index == 0 ? firstInset : inset)
        let line = lines[index]
        let range = CTLineGetStringRange(line)
        if x <= 0 { return range.location }
        let found = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        return found == kCFNotFound ? range.location + range.length : found
    }

    func copyText(_ range: NSRange) -> String {
        let output = NSMutableString(string: rendered.substring(with: range))
        for i in replacements.keys.sorted(by: >) where NSLocationInRange(i, range) {
            output.replaceCharacters(in: NSRange(location: i-range.location, length: 1), with: replacements[i]!)
        }
        return output as String
    }

    func draw(_ context: CGContext, frames: [EmoteKey: CGImage], selection: NSRange?) {
        if let stamp {
            (stamp as NSString).draw(at:CGPoint(x:inset,y:y+baseline-11),withAttributes:[
                .font:NSFont.monospacedDigitSystemFont(ofSize:10,weight:.regular),
                .foregroundColor:NSColor.secondaryLabelColor])
        }
        if !previewBody && !message.sourceRoom.isEmpty {
            let label = sourceName.map { "Shared · #" + $0 } ?? "Shared · room " + message.sourceRoom
            (label as NSString).draw(at:CGPoint(x:inset,y:y + replyHeight - 16),withAttributes:[
                .font:NSFont.systemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.secondaryLabelColor])
        }
        if hasParent {
            let caption = parent.map { "↳  " + $0.message.author + "   " + String($0.message.body.prefix(150)) } ?? "↳  Earlier message unavailable"
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            (caption as NSString).draw(in:CGRect(x:inset,y:y+2,width:max(1,layoutWidth - 2 * inset),height:16),
                withAttributes:[.font:NSFont.systemFont(ofSize:11.5),.foregroundColor:NSColor.secondaryLabelColor,.paragraphStyle:style])
        }
        context.saveGState()
        context.translateBy(x: 0, y: y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        if minimal { context.setAlpha(0.64) }
        for (index, role) in roles.enumerated() {
            guard role.1.flatMap({ frames[$0] }) == nil, let image = role.2 else { continue }
            context.draw(image, in: CGRect(x: inset + stampWidth + CGFloat(index)*badgeStep, y: -baseline+5-badgeSize/2, width: badgeSize, height: badgeSize))
        }
        context.setAlpha(1)
        for (index, line) in lines.enumerated() {
            let leading = heights[index]
            context.textPosition = CGPoint(x: index == 0 ? firstInset : inset,
                                           y: -tops[index] - (leading/2).rounded(.down) - textOffset)
            if let selection {
                let r = CTLineGetStringRange(line)
                let part = NSIntersectionRange(selection, NSRange(location:r.location,length:r.length))
                if part.length > 0 {
                    let a = CTLineGetOffsetForStringIndex(line, part.location, nil)
                    let b = CTLineGetOffsetForStringIndex(line, NSMaxRange(part), nil)
                    context.setFillColor(NSColor.selectedTextBackgroundColor.cgColor)
                    context.fill(CGRect(x: context.textPosition.x + min(a,b), y: context.textPosition.y-4,
                                        width: abs(b-a), height: leading))
                }
            }
            CTLineDraw(line, context)
        }
        for slot in slots {
            let box = slot.rect.offsetBy(dx: 0, dy: -slot.rect.minY-slot.rect.maxY)
            if let image = frames[slot.key] {
                let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
                let w = CGFloat(image.width)*scale, h = CGFloat(image.height)*scale
                context.setAlpha(minimal && slot.position < 0 ? 0.64 : 1)
                context.draw(image, in: CGRect(x: box.midX-w/2, y: box.midY-h/2, width: w, height: h))
                context.setAlpha(1)
            } else {
                if slot.position < 0 { continue }
                let glyph = slot.key == .cat ? "🐱" : slot.key == .dance ? "🎵" : "💬"
                context.textPosition = CGPoint(x: box.minX+2, y: box.minY+5)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: glyph,
                    attributes: [.font: NSFont.systemFont(ofSize: 17)])), context)
            }
        }
        context.restoreGState()
    }
}
