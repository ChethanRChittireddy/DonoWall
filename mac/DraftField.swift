import SwiftUI

struct DraftToken: Equatable {
    let value: String
    let range: NSRange

    static func words(_ text: String) -> [Self] {
        text.split(whereSeparator: { $0.isWhitespace }).map {
            Self(value:String($0),range:NSRange($0.startIndex..<$0.endIndex,in:text))
        }
    }

    func matches(_ catalog: Catalog) -> [String] {
        guard value.first == ":", value.count > 1 else { return [] }
        let prefix = value.dropFirst().lowercased()
        return Array(catalog.words.keys.filter { $0.lowercased().hasPrefix(prefix) }
            .sorted { ($0.count,$0) < ($1.count,$1) }.prefix(5))
    }

    func replacementRange(in text: String) -> NSRange {
        let end = NSMaxRange(range)
        if end < text.utf16.count, (text as NSString).character(at:end) == 32 {
            return NSRange(location:range.location,length:range.length+1)
        }
        return range
    }
}

struct DraftChoice {
    let name: String
    let sender: ChatMessage?
    let image: EmoteKey?
}

@MainActor
final class DraftEditor: NSObject, ObservableObject, NSTextViewDelegate {
    @Published private(set) var text = ""
    @Published private(set) var choices = [DraftChoice]()
    @Published var selected = 0
    private(set) var content = NSAttributedString()
    private(set) var images = [EmoteKey]()
    private var words = [DraftToken]()
    private var token: DraftToken?
    weak var field: DraftTextView?
    weak var tab: Controls?

    func textDidBeginEditing(_ notification: Notification) { tab?.focusComposer?() }
    func textDidChange(_ notification: Notification) { refresh() }
    func textViewDidChangeSelection(_ notification: Notification) { refresh() }
    func textDidEndEditing(_ notification: Notification) { dismiss() }

    func refresh(force: Bool = false) {
        guard let field, let tab, !field.hasMarkedText() else { return }
        if let storage = field.textStorage, !content.isEqual(to:storage) {
            content = NSAttributedString(attributedString:storage)
            words = DraftToken.words(field.string)
            images.removeAll(keepingCapacity:true)
            let all = NSRange(location:0,length:storage.length)
            storage.enumerateAttribute(.attachment,in:all) { value,_,_ in
                if let key = (value as? DraftItem)?.key { images.append(key) }
            }
            text = field.expanded(all)
        }
        let caret = field.selectedRange()
        let current = caret.length == 0 ? words.first {
            NSMaxRange($0.range) == caret.location && ($0.value.first == "@" || $0.value.first == ":")
        } : nil
        guard force || current != token else { return }
        token = current
        dismiss()
        guard let current else { return }
        if current.value.first == "@" {
            choices = (tab.transcript?.participants(String(current.value.dropFirst())) ?? []).map {
                DraftChoice(name:"@" + $0.login,sender:$0,image:nil)
            }
        } else {
            choices = current.matches(tab.catalog).map { DraftChoice(name:$0,sender:nil,image:tab.catalog.words[$0]) }
        }
    }

    func dismiss() {
        if !choices.isEmpty { choices = [] }
        if selected != 0 { selected = 0 }
    }

    func focus() {
        guard let field else { return }
        field.window?.makeFirstResponder(field)
    }

    func choose(_ choice: DraftChoice) {
        guard let token, let field, field.string == content.string else { return }
        let range = token.replacementRange(in:field.string)
        focus()
        field.complete(choice.name,key:choice.image,range:range)
    }

    func append(_ code: String, image: EmoteKey?) {
        guard let field else { return }
        focus()
        let end = NSRange(location:field.string.utf16.count,length:0)
        let prefix = text.isEmpty || text.hasSuffix(" ") ? "" : " "
        field.complete(code,key:image,range:end,prefix:prefix)
    }

    func replace(_ value: String) {
        guard let field else { return }
        let restored = NSMutableAttributedString(string:value,attributes:DraftTextView.base)
        for word in DraftToken.words(value).reversed() {
            let key = tab?.catalog.words[word.value]
            if key != nil || (word.range.upperBound < value.utf16.count && word.value.range(of:"^@[A-Za-z0-9_]{1,25}$",options:.regularExpression) != nil) {
                restored.replaceCharacters(in:word.range,with:field.item(word.value,key:key))
            }
        }
        field.textStorage?.setAttributedString(restored)
        field.typingAttributes = DraftTextView.base
        field.setSelectedRange(NSRange(location:restored.length,length:0))
        field.history.removeAllActions()
        refresh()
    }

    func key(_ event: NSEvent) -> Bool {
        guard !choices.isEmpty else { return false }
        switch event.keyCode {
        case 125,126: selected = (selected + (event.keyCode == 125 ? 1 : choices.count-1)) % choices.count
        case 48,36,76: choose(choices[selected])
        case 53: dismiss()
        default: return false
        }
        return true
    }
}

// TextKit moves, selects and deletes each attachment as one character.
// Only the expanded code crosses the clipboard or Twitch boundary.
private final class TokenCell: NSTextAttachmentCell {
    nonisolated override func cellBaselineOffset() -> NSPoint { NSPoint(x:0,y:-5) }
}

private final class DraftItem: NSTextAttachment {
    var code = ""
    var key: EmoteKey?
    private(set) var displayed: CGImage?

    @MainActor func render(_ frame: CGImage?) {
        if let frame, frame === displayed { return }
        let icon: NSImage
        if let frame, key != nil {
            let scale = min(21/CGFloat(frame.height),60/CGFloat(frame.width))
            icon = NSImage(cgImage:frame,size:CGSize(width:CGFloat(frame.width)*scale,height:CGFloat(frame.height)*scale))
            displayed = frame
        } else {
            let attrs: [NSAttributedString.Key:Any] = [
                .font:NSFont.systemFont(ofSize:13,weight:.medium),
                .foregroundColor:NSColor.controlAccentColor
            ]
            let label = code as NSString
            let size = label.size(withAttributes:attrs)
            icon = NSImage(size:NSSize(width:ceil(size.width)+10,height:21),flipped:false) { rect in
                NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect:rect,xRadius:6,yRadius:6).fill()
                label.draw(at:NSPoint(x:5,y:floor((21-size.height)/2)),withAttributes:attrs)
                return true
            }
        }
        icon.accessibilityDescription = code
        if let cell = attachmentCell as? TokenCell { cell.image = icon }
        else { attachmentCell = TokenCell(imageCell:icon) }
    }

}

final class DraftTextView: NSTextView {
    let history = UndoManager()
    override var undoManager: UndoManager? { history }
    var handle: ((NSEvent)->Bool)?
    static let typeface = NSFont.systemFont(ofSize:14)
    static var base: [NSAttributedString.Key:Any] { [.font:typeface,.foregroundColor:NSColor.labelColor] }

    func expanded(_ range: NSRange) -> String {
        guard let storage = textStorage else { return "" }
        var result = ""
        storage.enumerateAttribute(.attachment,in:range) { value,span,_ in
            if let item = value as? DraftItem { result += item.code }
            else { result += (storage.string as NSString).substring(with:span) }
        }
        return result
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        type == .string && board.setString(expanded(selectedRange()),forType:.string)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
           handle?(event) == true { return }
        super.keyDown(with:event)
    }

    func item(_ code: String, key: EmoteKey?) -> NSAttributedString {
        let attachment = DraftItem(data:nil,ofType:nil)
        attachment.code = code
        attachment.key = key
        attachment.render(key.flatMap { Emotes.shared.animation($0,now:CACurrentMediaTime())?.images.first })
        return NSAttributedString(attachment:attachment)
    }

    func complete(_ code: String, key: EmoteKey?, range: NSRange, prefix: String = "") {
        let value = NSMutableAttributedString(string:prefix,attributes:Self.base)
        value.append(item(code,key:key))
        value.append(NSAttributedString(string:" ",attributes:Self.base))
        breakUndoCoalescing()
        super.insertText(value,replacementRange:range)
        typingAttributes = Self.base
        breakUndoCoalescing()
    }

    override func insertText(_ input: Any, replacementRange: NSRange) {
        let raw = (input as? NSAttributedString)?.string ?? (input as? String)
        guard let raw else { return }
        let clean = raw.split(omittingEmptySubsequences:false,whereSeparator: { $0.isNewline }).joined(separator:" ")
        if clean == " ", !hasMarkedText(), selectedRange().length == 0,
           replacementRange.location == NSNotFound || replacementRange == selectedRange(),
           let token = DraftToken.words(string).first(where:{ NSMaxRange($0.range) == selectedRange().location }),
           let key = (delegate as? DraftEditor)?.tab?.catalog.words[token.value] {
            complete(token.value,key:key,range:token.range)
            return
        }
        super.insertText(NSAttributedString(string:clean,attributes:Self.base),replacementRange:replacementRange)
    }

    func loadImages(_ frames: [EmoteKey:CGImage]) {
        guard let storage = textStorage, !frames.isEmpty else { return }
        storage.enumerateAttribute(.attachment,in:NSRange(location:0,length:storage.length)) { value,range,_ in
            guard let item = value as? DraftItem, let key = item.key, let frame = frames[key],
                  item.displayed !== frame else { return }
            let first = item.displayed == nil
            item.render(frame)
            if first { layoutManager?.invalidateLayout(forCharacterRange:range,actualCharacterRange:nil) }
            layoutManager?.invalidateDisplay(forCharacterRange:range)
        }
    }
}

struct DraftField: NSViewRepresentable {
    let editor: DraftEditor
    let tab: Controls
    let frames: [EmoteKey:CGImage]
    let busy: Bool
    let handle: (NSEvent)->Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let view = DraftTextView(usingTextLayoutManager:false)
        view.frame = NSRect(x:0,y:0,width:1,height:28)
        view.minSize = NSSize(width:1,height:28)
        view.maxSize = NSSize(width:1_000_000,height:28)
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = false
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width:1_000_000,height:28)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = NSSize(width:0,height:3)
        view.autoresizingMask = [.width]
        view.drawsBackground = false
        view.isRichText = true
        view.importsGraphics = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.allowsUndo = true
        view.font = DraftTextView.typeface
        view.textColor = .labelColor
        view.textStorage?.setAttributedString(editor.content)
        view.typingAttributes = DraftTextView.base
        editor.field = view
        editor.tab = tab
        view.delegate = editor
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = editor.field else { return }
        view.handle = handle
        if view.isEditable == busy { view.isEditable = !busy }
        view.setAccessibilityLabel("Message " + tab.title)
        view.loadImages(frames)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        (scroll.documentView as? DraftTextView)?.handle = nil
    }
}
