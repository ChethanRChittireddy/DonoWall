import AppKit
import QuartzCore
import SwiftUI

final class Transcript: NSView {
    static var background: NSColor { Preferences.shared.palette.background }
    let controls: Controls
    private var catalog = Catalog()
    private var track: NSTrackingArea?
    private var selectionStart: (UInt64, Int)?
    private var selectionEnd: (UInt64, Int)?
    private var preview: NSPopover?
    private weak var history: RecentMessages?
    private var spotlight: UInt64?
    private var clickedID: UInt64?
    private var pressed: CGPoint?
    private var hovered: CGRect?
    private weak var replyHover: Row?
    private weak var swipeReply: Row?
    private var swipeOffset: CGFloat = 0
    private var swipeArmed = false
    private var returning: (start: Double, offset: CGFloat)?
    private var replyHot = false
    private static let replySymbol = NSImage(systemSymbolName:"arrowshape.turn.up.left",accessibilityDescription:"Reply")?
        .withSymbolConfiguration(.init(paletteColors:[.white]))
    private var pendingLink: Task<Void,Never>?
    private var hoveredLink: URL?
    private var origins = [String:String]()
    private var lookup = Set<String>()
    private var rows: [Row] = []
    // Anchor the pattern to retained messages, independent of scrolling and wrapping.
    private var shadeFirst = false
    private func shiftShading(by count:Int) {
        if rows.isEmpty { shadeFirst = false }
        else if !count.isMultiple(of:2) { shadeFirst.toggle() }
    }
    private func shaded(_ index:Int) -> Bool { index.isMultiple(of:2) == shadeFirst }
    private var byRemote = [String:Row]()
    private var holdingMouse = false
    private var holdingHover = false
    private var held: Bool { holdingHover || holdingMouse || swipeReply != nil }
    private var deferredLayout = false

    private func index(_ row: Row) {
        let m = row.message
        if !m.sourceRoom.isEmpty {
            row.sourceName = origins[m.sourceRoom]
            if row.sourceName == nil, lookup.count < 40, lookup.insert(m.sourceRoom).inserted {
                let id = m.sourceRoom
                Task { [weak self] in
                    let name: String?
                    if let account = Accounts.shared.selected(self?.controls.senderID) {
                        name = try? await account.profiles("id=" + id).first?.login
                    } else {
                        name = await ChannelInfo.fetch(id,byID:true)?.displayName
                    }
                    guard let self, let name else { return }
                    self.origins[id] = name
                    for row in self.rows where row.message.sourceRoom == id { row.sourceName = name }
                    self.setNeedsDisplay(self.visibleRect)
                }
            }
        }
        if !m.parentId.isEmpty { row.parent = byRemote[m.parentId] }
        if !m.remoteId.isEmpty { byRemote[m.remoteId] = row }
    }

    private func rebuildIndex() {
        byRemote.removeAll(keepingCapacity:true)
        for row in rows { index(row) }
        if let reply = controls.reply, byRemote[reply.remoteId] == nil { controls.reply = nil }
    }

    func revealRemote(_ id: String) {
        if !pending.isEmpty { drain() }
        if let row = byRemote[id] { reveal(row.message.id) }
    }

    private var nextID: UInt64 = 0
    private var historyTask: Task<Void, Never>?
    private var joinedAt: Date?
    private var historyLoaded = false
    private var lastLiveDate: Date?
    private var gapTask: Task<Void,Never>?

    private func recoverGap(since: Date) {
        guard Preferences.shared.historyEnabled, let channel = controls.channel else { return }
        gapTask?.cancel()
        let cutoff = Date()
        let base = nextID
        nextID += UInt64(ChannelHistory.limit)
        gapTask = Task { [weak self] in
            let entries = await ChannelHistory.fetch(channel,before:cutoff,after:since)
            guard !Task.isCancelled, let self else { return }
            self.mergeGap(entries,base:base)
            self.gapTask = nil
        }
    }

    private func mergeGap(_ entries: [ChannelHistory.Entry], base: UInt64) {
        guard !entries.isEmpty else { return }
        if !pending.isEmpty { drain() }
        guard rows.count + entries.count <= 4096 else { return }
        let first = visibleRows(visibleRect).first
        let offset = visibleRect.minY - (first?.y ?? 0)
        var recovered = [Row]()
        for entry in entries where byRemote[entry.message.remoteId] == nil && !Preferences.shared.rules.hides(entry.message) {
            var message = entry.message
            message.id = base + UInt64(recovered.count)
            recovered.append(Row(message,width:viewport.width,catalog:catalog))
        }
        guard !recovered.isEmpty else { return }
        let position = rows.firstIndex { $0.message.id >= base } ?? rows.count
        shiftShading(by:recovered.count)
        rows.insert(contentsOf:recovered,at:position)
        rebuildIndex()
        var y: CGFloat = 0
        for row in rows { row.y = y; y += row.height }
        controls.hasMessages = true
        refreshCard()
        updateFrame(anchor:(first?.y ?? 0) + offset)
        syncClock()
    }


    func joinedChannel() {
        if let joinedAt {
            if !pending.isEmpty { drain() }
            recoverGap(since:lastLiveDate ?? joinedAt)
            return
        }
        joinedAt = Date()
        loadHistory()
    }

    private func loadHistory() {
        guard !historyLoaded, historyTask == nil, let channel = controls.channel,
              let joinedAt, Preferences.shared.historyEnabled else { return }
        historyTask = Task { [weak self] in
            let entries = await ChannelHistory.fetch(channel, before: joinedAt)
            guard !Task.isCancelled, let self else { return }
            self.historyTask = nil
            self.prependHistory(entries)
        }
    }

    func cancelHistory() {
        gapTask?.cancel()
        gapTask = nil
        historyTask?.cancel()
        historyTask = nil
    }

    private func prependHistory(_ entries: [ChannelHistory.Entry]) {
        guard !historyLoaded else { return }
        historyLoaded = true
        if !pending.isEmpty { drain() }
        guard rows.count + entries.count <= 4096 else { return }
        let existing = Set(rows.map { $0.message.remoteId })
        var older = [Row]()
        var height: CGFloat = 0
        for entry in entries where !existing.contains(entry.message.remoteId) && !Preferences.shared.rules.hides(entry.message) {
            var message = entry.message
            message.id = UInt64(older.count)
            let row = Row(message, width: viewport.width, catalog: catalog, historicalDate: entry.date)
            row.y = height
            height += row.height
            older.append(row)
        }
        guard let last = older.last else { return }
        last.endsHistory = true
        height += last.height - last.contentHeight
        let anchor = visibleRect.minY + height
        for row in rows { row.y += height }
        shiftShading(by:older.count)
        rows.insert(contentsOf: older, at: 0)
        rebuildIndex()
        controls.hasMessages = true
        refreshCard()
        updateFrame(anchor: anchor)
        syncClock()
    }

    private var updating = false
    private var link: CADisplayLink?
    private var lastTick = 0.0, lastReport = 0.0, credit = 0.0
    private var smokeStart: UInt64?
    private var smokeIntervals: [Double] = []
    private var smokeTime = 0.0
    private var replayTimer: Timer?
    private var usedTimer = false
    private var ticks = 0
    private var frames: [EmoteKey: CGImage] = [:]
    private var pending: [ChatEvent] = []
    private var frameChanges = 0
    private var viewport = CGSize.zero
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { !Preferences.shared.overlay }

    init(_ controls: Controls) {
        self.controls = controls
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    func install(_ scroll: NSScrollView) {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resizeTranscript), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(syncClock), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(syncClock), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshPreferences), name: .displaySettings, object: nil)
        resizeTranscript()
        if controls.channel == nil { catalog = .replay; append(100) }
        else {
            // Reserve IDs before the live sequence so selection stays ordered.
            nextID = UInt64(ChannelHistory.limit)
            controls.guest.connect(controls)
        }
        if Self.testing {
            if Self.soak {
                Task {
                    let global = await Catalog.globals.value
                    let room = await Catalog.fetch("71092938")
                    for set in [global,room] {
                        let stats = Dictionary(grouping: set.words.values, by: { $0.provider }).mapValues(\.count)
                        print("Catalog:", stats, "badges", set.badges.count)
                    }
                }
            }
            controls.rate = 500
            DispatchQueue.main.asyncAfter(deadline: .now() + (Self.duration + 25)) {
                print("FAIL timed out waiting for visible replay")
                exit(1)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if Self.testing {
            window?.level = .floating
            window?.ignoresMouseEvents = true
        }
        syncClock()
    }

    func stop() {
        replayTimer?.invalidate()
        replayTimer = nil
        link?.invalidate()
        link = nil
    }

    @objc func syncClock() {
        if deferredLayout && controls.active && window?.occlusionState.contains(.visible) == true {
            deferredLayout = false
            apply(catalog)
            return
        }
        guard controls.active, !controls.paused, let window else { stop(); return }
        guard window.occlusionState.contains(.visible) else {
            // A hidden test window has no display callbacks. Keep exercising layout
            // and retention, and never report these timer samples as display data.
            if Self.testing && smokeStart != nil {
                guard replayTimer == nil else { return }
                stop()
                usedTimer = true
                replayTimer = Timer.scheduledTimer(timeInterval:1.0/120, target:self, selector:#selector(step), userInfo:nil, repeats:true)
            } else { stop() }
            return
        }
        replayTimer?.invalidate()
        replayTimer = nil
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        lastReport = lastTick
        ticks = 0
        let clock = displayLink(target: self, selector: #selector(step))
        clock.add(to: .main, forMode: .common)
        link = clock
    }

    @objc private func step() {
        let now = CACurrentMediaTime()
        if Self.testing && smokeStart != nil { smokeIntervals.append(now - lastTick) }
        if controls.channel == nil {
            credit += min(0.25, now - lastTick) * Double(controls.rate)
            let count = Int(credit)
            if count > 0 {
                credit -= Double(count)
                append(count)
            }
        } else if !pending.isEmpty {
            drain()
        }
        lastTick = now
        animate(now)
        if Self.testing && smokeStart != nil && now - smokeTime >= Self.duration { smokeTest() }
        ticks += 1
        let elapsed = now - lastReport
        if elapsed >= 1 {
            if controls.channel == nil { controls.status = "\(rows.count) rows   ·   \(Int((Double(ticks) / elapsed).rounded())) ticks/s" }
            if Self.testing && smokeStart == nil {
                print("Warmup:", controls.status, "elapsed:", elapsed)
                smokeStart = nextID
                smokeTime = now
            }
            lastReport = now
            ticks = 0
        }
    }

    private func animate(_ now: Double) {
        let reduce = !Preferences.shared.animate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var current: [EmoteKey: CGImage] = [:]
        if let returning {
            let t = min(1,max(0,(now - returning.start) / 0.16))
            swipeOffset = returning.offset * pow(1 - t,3)
            if let row = swipeReply { redrawSwipe(row) }
            if t >= 1 || swipeReply == nil { resetSwipe() }
        }
        var needsTicks = returning != nil
        var visited = Set<EmoteKey>()
        for row in visibleRows(visibleRect) {
            for slot in row.slots {
                let key = slot.key
                if visited.insert(key).inserted {
                    if let animation = Emotes.shared.animation(key, now: now) {
                        current[key] = animation.images[animation.index(at: reduce ? 0 : now)]
                        if animation.images.count > 1 && !reduce { needsTicks = true }
                    } else if Emotes.shared.shouldWait(key, now: now) { needsTicks = true }
                }
                if current[key] !== frames[key] {
                    setNeedsDisplay(slot.rect.offsetBy(dx: row === swipeReply ? swipeOffset : 0, dy: row.y))
                    frameChanges += 1
                }
            }
        }
        frames = current
        if controls.channel != nil && !needsTicks && pending.isEmpty { stop() }
    }

    func enqueue(_ event: ChatEvent) {
        // A late response must never restore moderated content.
        switch event {
        case .message(let message):
            lastLiveDate = message.sentMs == 0 ? Date() : Date(timeIntervalSince1970:Double(message.sentMs)/1000)
            guard !Preferences.shared.rules.hides(message) else { return }
            Mentions.shared.receive(message, in:controls)
        case .clearRoom, .moderate, .delete:
            lastLiveDate = Date()
            historyLoaded = true
            cancelHistory()
        default: break
        }
        pending.append(event)
        if link == nil && controls.active { syncClock() }
        switch event {
        case .clearRoom, .moderate, .delete: drain()
        default: if pending.count > 1024 { drain() }
        }
    }

    private func drain() {
        var incoming: [ChatMessage] = []
        for event in pending {
            switch event {
            case .message(var message):
                message.id = nextID
                nextID += 1
                incoming.append(message)
            case .delete, .clearRoom, .moderate:
                func matches(_ m: ChatMessage) -> Bool {
                    switch event {
                    case .delete(let id): return !id.isEmpty && m.remoteId == id
                    case .clearRoom: return true
                    case .moderate(let id, let login, _):
                        if !id.isEmpty && !m.userId.isEmpty { return m.userId == id }
                        return !login.isEmpty && m.login.caseInsensitiveCompare(login) == .orderedSame
                    default: return false
                    }
                }
                Mentions.shared.discard(controls.channel,where:matches)
                incoming.removeAll(where: matches)
                let first = visibleRows(visibleRect).first
                let offset = visibleRect.minY - (first?.y ?? 0)
                let count = rows.count
                rows.removeAll { matches($0.message) }
                guard count != rows.count else { continue }
                shiftShading(by:count - rows.count)
                rebuildIndex()
                NotificationCenter.default.post(name: .historyPruned, object: self)
                if let last = rows.prefix(while: { $0.historical }).last { last.endsHistory = true }
                refreshCard()
                var y: CGFloat = 0
                for row in rows { row.y = y; y += row.height }
                updateFrame(anchor: (first?.y ?? 0) + offset)
            default: break
            }
        }
        pending.removeAll(keepingCapacity: true)
        if !incoming.isEmpty { appendBatch(incoming) }
        if controls.hasMessages != !rows.isEmpty { controls.hasMessages = !rows.isEmpty }
    }

    // Locate the first intersecting row without walking the full history.
    private func visibleRows(_ rect: NSRect) -> ArraySlice<Row> {
        var low = 0, high = rows.count
        while low < high {
            let mid = (low + high) / 2
            if rows[mid].y + rows[mid].height <= rect.minY { low = mid + 1 }
            else { high = mid }
        }
        var end = low
        while end < rows.count && rows[end].y < rect.maxY { end += 1 }
        return rows[low..<end]
    }

    // The floating composer covers the viewport, not the message coordinate space.
    private var composerInset: CGFloat = 0
    private var contentEnd: CGFloat { rows.last.map { $0.y + $0.height } ?? 0 }
    private var bottom: CGFloat { contentEnd + composerInset }

    func setComposerInset(_ height: CGFloat) {
        guard height != composerInset else { return }
        composerInset = height
        updateFrame(anchor:visibleRect.minY)
    }

    private func updateTopEdge() {
        let earlier = visibleRect.minY > 1
        if earlier != controls.hasEarlierRows {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.controls.hasEarlierRows != earlier, (self.visibleRect.minY > 1) == earlier else { return }
                self.controls.hasEarlierRows = earlier
            }
        }
    }

    func append(_ count: Int) {
        let batch = replay(start: nextID, count: UInt32(count))
        nextID += UInt64(batch.count)
        appendBatch(batch)
    }

    private func appendBatch(_ batch: [ChatMessage]) {
        let oldY = visibleRect.minY
        var removed: CGFloat = 0
        for message in batch {
            if Preferences.shared.rules.hides(message) { continue }
            if !message.remoteId.isEmpty && byRemote[message.remoteId] != nil { continue }
            let row = Row(message, width: viewport.width, catalog: catalog)
            index(row)
            row.y = contentEnd
            rows.append(row)
        }
        // Amortize coordinate changes across a chunk of evictions.
        if rows.count > 4096 {
            let drop = rows.count - 3584
            removed = rows[drop].y
            let evicted = Set(rows.prefix(drop).map { $0.message.remoteId })
            rows.removeFirst(drop)
            shiftShading(by:drop)
            for key in evicted { byRemote.removeValue(forKey:key) }
            if let reply = controls.reply, evicted.contains(reply.remoteId) { controls.reply = nil }
            Mentions.shared.discard(controls.channel) { evicted.contains($0.remoteId) }
            NotificationCenter.default.post(name: .historyPruned, object: self)
            for row in rows { row.y -= removed }
        }
        if let card = history, removed > 0 || batch.contains(where: { card.thread == nil ? $0.login == card.login : !$0.parentId.isEmpty }) { refreshCard() }
        // Let AppKit own momentum and elastic overscroll while reading history.
        if (!controls.following || held) && removed == 0 {
            updating = true
            setFrameSize(NSSize(width: viewport.width, height: max(viewport.height, bottom)))
            updating = false
        } else {
            updateFrame(anchor: oldY - removed)
        }
    }

    @objc private func resizeTranscript() {
        guard !updating, let size = enclosingScrollView?.contentSize, size != viewport else { return }
        let first = visibleRows(visibleRect).first
        let offset = visibleRect.minY - (first?.y ?? 0)
        if size.width != viewport.width && !controls.active && !Self.testing {
            deferredLayout = true
        } else if size.width != viewport.width {
            var y: CGFloat = 0
            for row in rows {
                row.layout(size.width)
                row.y = y
                y += row.height
            }
        }
        viewport = size
        if controls.channel != nil && link == nil { syncClock() }
        updateFrame(anchor: (first?.y ?? 0) + offset)
    }

    private func updateFrame(anchor: CGFloat) {
        updating = true
        defer { updating = false }
        setFrameSize(NSSize(width: viewport.width, height: max(viewport.height, bottom)))
        let end = max(0, bottom - viewport.height)
        let y = controls.following && !held ? end : min(end, max(0, anchor))
        if visibleRect.minY != y { clearHover(); scroll(NSPoint(x: 0, y: y)) }
        updateTopEdge()
        setNeedsDisplay(visibleRect)
        refreshPointer()
    }

    @objc private func scrolled() {
        // A clip-view resize can notify before its frame change arrives.
        // Preserve the previous follow state until reflow has completed.
        guard !updating, !rows.isEmpty, viewport == enclosingScrollView?.contentSize,
              (!controls.active && Self.testing) || window?.occlusionState.contains(.visible) == true else { return }
        if controls.channel != nil && link == nil { syncClock() }
        clearHover()
        updateTopEdge()
        let following = visibleRect.maxY >= bottom - 1
        if following != controls.following { controls.following = following }
        refreshPointer()
    }

    private func resumeReading() {
        if !held && controls.following && visibleRect.maxY < bottom { jump() }
    }

    func jump() {
        holdingHover = false
        controls.following = true
        if controls.channel != nil && link == nil { syncClock() }
        updateFrame(anchor: 0)
    }

    func apply(_ catalog: Catalog) {
        self.catalog = catalog
        history?.catalog = catalog
        if !controls.active && !Self.testing {
            deferredLayout = true
            return
        }
        let anchor = visibleRows(visibleRect).first
        let offset = visibleRect.minY - (anchor?.y ?? 0)
        selectionStart = nil
        selectionEnd = nil
        clearHover()
        var y: CGFloat = 0
        for row in rows {
            row.catalog = catalog
            row.layout(viewport.width)
            row.y = y
            y += row.height
        }
        updateFrame(anchor: (anchor?.y ?? 0)+offset)
        // AppKit caches drawing beyond visibleRect for responsive scrolling.
        // Invalidate those tiles too, only when rebuilding the entire transcript.
        needsDisplay = true
        animate(CACurrentMediaTime())
        syncClock()
    }

    @objc private func refreshPreferences(_ note: Notification) {
        if note.object as? String == "alternatingBackgrounds" { needsDisplay = true; return }
        if note.object as? String == "historyEnabled" {
            if Preferences.shared.historyEnabled { loadHistory() } else { cancelHistory() }
            return
        }
        clearHover()
        if !Preferences.shared.click { preview?.close() }
        if !Preferences.shared.pauseHover { holdingHover = false; resumeReading() }
        if note.object as? String == "rules" {
            let rules = Preferences.shared.rules
            let anchor = visibleRows(visibleRect).first(where: { !rules.hides($0.message) })
            let offset = visibleRect.minY - (anchor?.y ?? 0)
            let count = rows.count
            rows.removeAll { rules.hides($0.message) }
            shiftShading(by:count - rows.count)
            pending.removeAll { if case .message(let m) = $0 { return rules.hides(m) }; return false }
            Mentions.shared.discard(controls.channel)
            rebuildIndex()
            closeCard()
            NotificationCenter.default.post(name:.historyPruned, object:self)
            controls.hasMessages = !rows.isEmpty
            apply(catalog)
            if let anchor { updateFrame(anchor:anchor.y + offset) }
            return
        }
        if let key = note.object as? String, ["scalePercent","badges","minimal","palette","fontFamily","fontSize","spacing","timestamps"].contains(key) {
            apply(catalog)
        } else { animate(CACurrentMediaTime()); syncClock() }
    }

    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let track { removeTrackingArea(track) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInActiveApp, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        track = area
    }

    private func hit(_ point: CGPoint) -> (Row, Int, Row.Slot?)? {
        guard let row = visibleRows(CGRect(origin: point, size: CGSize(width: 1, height: 1))).first else { return nil }
        let local = CGPoint(x: point.x, y: point.y-row.y)
        guard local.y < row.contentHeight else { return nil }
        return (row, row.offset(local), row.slots.last { $0.rect.contains(local) })
    }

    private func replyRect(_ row: Row) -> CGRect {
        let height = min(26,row.contentHeight - row.replyHeight)
        return CGRect(x:bounds.width-37,y:row.y + row.replyHeight,width:26,height:height)
    }

    private func canReply(_ row:Row) -> Bool {
        controls.active && !Preferences.shared.minimal && !row.message.remoteId.isEmpty &&
        controls.channel != nil && Accounts.shared.selected(controls.senderID) != nil && row.message.sourceRoom.isEmpty
    }

    func replyTarget(at point:CGPoint) -> Row? {
        guard ownsPointer(point), let row = hit(point)?.0, canReply(row) else { return nil }
        return row
    }

    private func redrawSwipe(_ row:Row) {
        setNeedsDisplay(CGRect(x:0,y:row.y,width:bounds.width,height:row.contentHeight))
    }

    private func resetSwipe() {
        if let row = swipeReply { redrawSwipe(row) }
        swipeReply = nil
        swipeOffset = 0
        swipeArmed = false
        returning = nil
        resumeReading()
    }

    func updateSwipeReply(_ row:Row,_ gesture:ReplySwipe) {
        guard canReply(row), byRemote[row.message.remoteId] === row else {
            resetSwipe()
            return
        }
        if swipeReply !== row {
            if let old = swipeReply { redrawSwipe(old) }
            clearHover()
            swipeReply = row
        }
        returning = nil
        swipeOffset = gesture.reveal
        swipeArmed = gesture.ready
        redrawSwipe(row)
    }

    func endSwipeReply(commit:Bool) {
        guard let row = swipeReply else { return }
        if commit && swipeArmed && canReply(row) && byRemote[row.message.remoteId] === row {
            composeReply(row.message.remoteId)
        }
        if swipeOffset < 1 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !controls.active {
            resetSwipe()
        } else {
            returning = (CACurrentMediaTime(),swipeOffset)
            syncClock()
        }
    }

    private func hoverReply(_ row:Row?,at point:CGPoint) {
        guard let row, swipeReply == nil, point.x >= bounds.width - 64, canReply(row) else {
            setReplyHover(nil)
            return
        }
        setReplyHover(row,hot:replyRect(row).contains(point))
    }

    private func setReplyHover(_ row: Row?, hot:Bool = false) {
        guard replyHover !== row || replyHot != hot else { return }
        replyHot = hot
        if let old = replyHover { setNeedsDisplay(replyRect(old)) }
        replyHover = row
        if let row { setNeedsDisplay(replyRect(row)) }
    }

    private func updateLink(_ url: URL?, at point: CGPoint) {
        guard hoveredLink != url else { return }
        pendingLink?.cancel()
        hoveredLink = url
        guard let url, Preferences.shared.videoHover, LinkCard.supported(url) else { return }
        pendingLink = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(550)) } catch { return }
            guard let self, self.controls.active, self.window?.isKeyWindow == true, self.preview?.isShown != true,
                  let (row,_,_) = self.hit(point),
                  row.interactiveText(at:CGPoint(x:point.x,y:point.y-row.y)).link == url else { return }
            self.presentLink(url,at:point)
        }
    }

    private func presentLink(_ url: URL, at point: CGPoint) {
        guard let scroll = enclosingScrollView else { return }
        closeCard()
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView:LinkCard(url:url))
        preview = pop
        pop.show(relativeTo:NSRect(origin:convert(point,to:scroll),size:CGSize(width:1,height:1)),of:scroll,preferredEdge:.maxY)
    }

    private func clearHover() {
        setReplyHover(nil)
        updateLink(nil,at:.zero)
        clearTooltip()
    }

    private func clearTooltip() {
        if hovered != nil { removeAllToolTips(); hovered = nil }
    }

    // AppKit still sends tracking events beneath SwiftUI's floating controls.
    private func ownsPointer(_ point: CGPoint) -> Bool {
        let visible = visibleRect
        return visible.contains(point) && point.y < visible.maxY - composerInset
    }

    override func mouseEntered(with event: NSEvent) {
        guard ownsPointer(convert(event.locationInWindow,from:nil)) else { return }
        holdingHover = Preferences.shared.pauseHover
        cursorUpdate(with:event)
    }

    override func mouseExited(with event: NSEvent) {
        holdingHover = false
        clearHover()
        resumeReading()
    }

    private func cursor(at point: CGPoint) -> NSCursor {
        guard let (row,_,slot) = hit(point) else { return .arrow }
        if replyHover === row && replyRect(row).contains(point) { return .pointingHand }
        if slot != nil { return Preferences.shared.click ? .pointingHand : .arrow }
        let local = CGPoint(x:point.x,y:point.y-row.y)
        if row.hasParent && local.y < 18 { return .pointingHand }
        let target = row.interactiveText(at:local)
        return target.person != nil || target.link != nil ? .pointingHand : .arrow
    }

    // A new message can slide underneath a stationary pointer without a mouseMoved event.
    private func refreshPointer() {
        guard controls.active, !holdingMouse, let window, window.isKeyWindow,
              let content = window.contentView, preview?.isShown != true else { return }
        let location = window.mouseLocationOutsideOfEventStream
        let point = convert(location,from:nil)
        guard ownsPointer(point),
              content.hitTest(content.superview?.convert(location,from:nil) ?? location) === self else { return }
        hoverReply(hit(point)?.0,at:point)
        let desired = cursor(at:point)
        if NSCursor.current !== desired { desired.set() }
    }

    override func cursorUpdate(with event: NSEvent) {
        guard controls.active else { return }
        let point = convert(event.locationInWindow,from:nil)
        guard ownsPointer(point) else { return }
        cursor(at:point).set()
    }

    override func mouseMoved(with event: NSEvent) {
        guard controls.active else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard ownsPointer(p) else {
            let wasHolding = holdingHover
            holdingHover = false
            clearHover()
            if wasHolding { resumeReading() }
            return
        }
        holdingHover = Preferences.shared.pauseHover
        guard let (row, _, slot) = hit(p) else { clearHover(); NSCursor.arrow.set(); return }
        hoverReply(row,at:p)
        let hot = replyHot
        cursor(at:p).set()
        if hot { clearTooltip(); updateLink(nil,at:.zero); return }
        let url = row.links.isEmpty ? nil : row.interactiveText(at:CGPoint(x:p.x,y:p.y-row.y)).link
        updateLink(url,at:p)
        if hovered?.contains(p) == true { return }
        clearTooltip()
        if let slot {

            if Preferences.shared.hover {
                let rect = slot.rect.offsetBy(dx: 0, dy: row.y)
                hovered = rect
                addToolTip(rect, owner: self, userData: nil)
            }
        }
    }

    @objc(view:stringForToolTip:point:userData:) func tooltip(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
                       point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard ownsPointer(point), let slot = hit(point)?.2 else { return "" }
        return slot.name + "  ·  " + slot.key.provider
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            window?.performDrag(with: event)
            return
        }
        if swipeReply != nil { resetSwipe(); return }
        holdingMouse = true
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        pressed = point
        selectionStart = nil
        selectionEnd = nil
        setNeedsDisplay(visibleRect)
        guard let (row, i, _) = hit(point) else { return }
        clickedID = row.message.id
        selectionStart = (row.message.id, i)
        if event.clickCount >= 2 {
            var a = min(i, row.rendered.length), b = a
            if event.clickCount >= 3 { a = 0; b = row.rendered.length }
            else {
                while a > 0 && row.rendered.character(at: a-1) != 32 { a -= 1 }
                while b < row.rendered.length && row.rendered.character(at: b) != 32 { b += 1 }
            }
            selectionStart = (row.message.id,a)
            selectionEnd = (row.message.id,b)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        NSCursor.iBeam.set()
        pressed = nil
        autoscroll(with: event)
        var p = convert(event.locationInWindow, from: nil)
        p.y = min(max(0,p.y), max(0,contentEnd-1))
        if let (row, i, _) = hit(p) {
            selectionEnd = (row.message.id,i)
            setNeedsDisplay(visibleRect)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; holdingMouse = false; resumeReading(); refreshPointer() }
        guard let p = pressed, event.clickCount == 1, let (row,_,slot) = hit(p), clickedID == row.message.id else { return }
        if row === replyHover && replyRect(row).contains(p) {
            composeReply(row.message.remoteId)
        } else if row.hasParent && p.y - row.y < 18 {
            showThread(row, at:p)
        } else if let slot, Preferences.shared.click {
            showPreview(slot, row: row)
        } else if slot == nil {
            let target = row.interactiveText(at:CGPoint(x:p.x,y:p.y-row.y))
            if let login = target.person { showUser(login, at:p) }
            else if let url = target.link { NSWorkspace.shared.open(url) }
        }
    }

    func participants(_ input: String) -> [ChatMessage] {
        let prefix = input.lowercased()
        var names = [ChatMessage]()
        for row in rows.reversed() {
            let login = row.message.login
            guard !login.isEmpty, login.hasPrefix(prefix) || row.message.author.lowercased().hasPrefix(prefix),
                  !names.contains(where:{ $0.login == login }) else { continue }
            names.append(row.message)
            if names.count == 5 { break }
        }
        return names
    }

    func searchSnapshot() -> [SearchEntry] {
        rows.reversed().map { row in
            SearchEntry(id: row.message.id, author: row.message.author, login: row.message.login,
                        body: row.message.body, received: row.received)
        }
    }

    private func refreshCard() {
        guard let card = history else { return }
        var entries = [RecentMessages.Entry]()
        func add(_ row: Row) {
            entries.append(.init(message:row.message,received:row.received,parent:row.parent?.message))
        }
        if let root = card.thread {
            var members: Set<String> = [root]
            for row in rows {
                let m = row.message
                if m.remoteId == root || m.threadId == root || members.contains(m.parentId) {
                    if !m.remoteId.isEmpty { members.insert(m.remoteId) }
                    add(row)
                }
            }
        } else {
            for row in rows.reversed() where row.message.login == card.login {
                add(row)
                if entries.count == 30 { break }
            }
        }
        if card.entries != entries { card.entries = entries }
    }

    func mentionFromCard(_ login: String) {
        guard let pop = preview, history?.login == login else { return }
        // The preview owns a key window. Finish its focus restoration before
        // SwiftUI asks the composer to become first responder.
        pop.animates = false
        closeCard()
        if !Preferences.shared.showsComposer { Preferences.shared.minimal = false }
        let generation = controls.senderGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, controls.senderGeneration == generation, preview == nil else { return }
            controls.insertMention = login
        }
    }

    func closeCard() {
        preview?.close()
        preview = nil
        history = nil
    }

    func reveal(_ id: UInt64) {
        closeCard()
        guard let row = rows.first(where: { $0.message.id == id }) else { return }
        let y = max(0, min(bottom-viewport.height, row.y - max(0,viewport.height-composerInset) * 0.35))
        scroll(NSPoint(x:0,y:y))
        scrolled()
        spotlight = id
        setNeedsDisplay(visibleRect)
        DispatchQueue.main.asyncAfter(deadline: .now()+1.8) { [weak self] in
            guard let self, self.spotlight == id else { return }
            self.spotlight = nil
            self.setNeedsDisplay(self.visibleRect)
        }
    }

    private func showUser(_ login: String, at point: CGPoint) {
        clearHover()
        closeCard()
        let title = rows.last(where: { $0.message.login == login })?.message.author ?? login
        present(RecentMessages(login:login,title:title,transcript:self),at:point)
    }

    private func showThread(_ row: Row, at point: CGPoint) {
        clearHover()
        closeCard()
        var root = row
        while let earlier = root.parent, earlier.message.id < root.message.id { root = earlier }
        let fallback = root.message.parentId.isEmpty ? root.message.remoteId : root.message.parentId
        let key = row.message.threadId.isEmpty ? fallback : row.message.threadId
        guard !key.isEmpty else { return }
        present(RecentMessages(login:"", title:"Reply chain", transcript:self, thread:key,
                               selected:row.message.id),at:point)
    }

    private func present(_ card: RecentMessages, at point: CGPoint) {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = !Self.testing
        pop.delegate = self
        card.catalog = catalog
        history = card
        refreshCard()
        pop.contentViewController = NSHostingController(rootView: HistoryCard(model:card,controls:controls))
        preview = pop
        // The clip view's bounds move with every new message. The scroll view stays fixed.
        guard let scroll = enclosingScrollView else { return }
        let rect = NSRect(origin:convert(point,to:scroll),size:CGSize(width:1,height:1))
        pop.show(relativeTo:rect,of:scroll,preferredEdge:.maxY)
    }

    private func showPreview(_ slot: Row.Slot, row: Row) {
        clearHover()
        closeCard()
        let pop = NSPopover()
        pop.contentViewController = NSHostingController(rootView: EmotePreview(slot: slot))
        pop.behavior = .transient
        guard let scroll = enclosingScrollView else { return }
        let rect = convert(slot.rect.offsetBy(dx:0,dy:row.y),to:scroll)
        pop.show(relativeTo:rect,of:scroll,preferredEdge:.maxY)
        preview = pop
    }

    private func selected(_ row: Row) -> NSRange? {
        guard var a = selectionStart, var b = selectionEnd else { return nil }
        if b < a { swap(&a, &b) }
        let id = row.message.id
        guard id >= a.0 && id <= b.0 else { return nil }
        let start = id == a.0 ? a.1 : 0
        let end = id == b.0 ? b.1 : row.rendered.length
        return end > start ? NSRange(location: start, length: end-start) : nil
    }

    @objc func copy(_ sender: Any?) {
        let value = rows.compactMap { row in selected(row).map { row.copyText($0) } }.joined(separator: "\n")
        if !value.isEmpty { copyString(value) }
    }

    override func selectAll(_ sender: Any?) {
        guard let first = rows.first, let last = rows.last else { return }
        selectionStart = (first.message.id, 0)
        selectionEnd = (last.message.id, last.rendered.length)
        setNeedsDisplay(visibleRect)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle:Preferences.shared.overlay ? "Exit Overlay Mode" : "Enter Overlay Mode",action:#selector(toggleOverlay),keyEquivalent:"").target = self
        let title = Preferences.shared.minimal ? "Exit Minimal Mode" : "Enter Minimal Mode"
        menu.addItem(withTitle: title, action: #selector(toggleMinimal), keyEquivalent: "").target = self
        let point = convert(event.locationInWindow, from:nil)
        guard let (row,_,slot) = hit(point) else { return menu }
        menu.addItem(.separator())
        func item(_ title: String, _ text: String) {
            let entry = menu.addItem(withTitle: title, action: #selector(copyItem(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = text
        }
        if !row.message.parentId.isEmpty || (!row.message.remoteId.isEmpty && rows.contains { $0.message.parentId == row.message.remoteId }) {
            let chain = menu.addItem(withTitle:"View reply chain",action:#selector(openThread(_:)),keyEquivalent:"")
            chain.target = self
            chain.representedObject = row.message.remoteId
        }
        if !row.message.remoteId.isEmpty && controls.channel != nil && Accounts.shared.selected(controls.senderID) != nil {
            let reply = menu.addItem(withTitle:"Reply to " + row.message.author,action:#selector(startReply(_:)),keyEquivalent:"")
            reply.target = self
            reply.representedObject = row.message.remoteId
        }
        if let slot, slot.position >= 0 {
            let verb = Preferences.shared.favorites.contains(slot.name) ? "Unfavorite " : "Favorite "
            let favorite = menu.addItem(withTitle:verb + slot.name,action:#selector(toggleFavorite(_:)),keyEquivalent:"")
            favorite.target = self
            favorite.representedObject = slot.name
        }
        if selected(row) != nil { menu.addItem(withTitle: "Copy selection", action: #selector(copy(_:)), keyEquivalent: "c").target = self }
        if let slot { item("Copy " + slot.name + " · " + slot.key.provider, slot.name) }
        if let link = row.interactiveText(at:CGPoint(x:point.x,y:point.y-row.y)).link {
            item("Copy link",link.absoluteString)
            if link.scheme == "https", link.user == nil, link.password == nil {
                let action = menu.addItem(withTitle:"Preview Link",action:#selector(previewLink(_:)),keyEquivalent:"")
                action.target = self
                action.representedObject = link
            }
        }
        item("Copy message", row.message.body)
        item("Copy username", row.message.author)
        return menu
    }

    @objc private func previewLink(_ item:NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        presentLink(url,at:CGPoint(x:visibleRect.midX,y:visibleRect.midY))
    }

    @objc private func openThread(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let row = byRemote[id] else { return }
        showThread(row,at:CGPoint(x:visibleRect.midX,y:max(visibleRect.minY,min(row.y,visibleRect.maxY))))
    }

    @objc private func startReply(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { composeReply(id) }
    }

    func composeReply(_ id: String) {
        closeCard()
        guard let row = byRemote[id] else { return }
        if !Preferences.shared.showsComposer { Preferences.shared.minimal = false }
        controls.reply = row.message
    }

    @objc private func toggleFavorite(_ item: NSMenuItem) {
        if let name = item.representedObject as? String { Preferences.shared.favorite(name) }
    }

    @objc private func toggleOverlay() { Preferences.shared.overlay.toggle() }
    @objc private func toggleMinimal() { Preferences.shared.minimal.toggle() }

    @objc private func copyItem(_ item: NSMenuItem) {
        if let text = item.representedObject as? String { copyString(text) }
    }

    private func drawReplyArrow(in box:CGRect,size:CGFloat,opacity:CGFloat) {
        guard let symbol = Self.replySymbol else { return }
        let scale = size / max(symbol.size.width,symbol.size.height)
        let w = symbol.size.width * scale, h = symbol.size.height * scale
        symbol.draw(in:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h),
                    from:.zero,operation:.sourceOver,fraction:opacity,respectFlipped:true,hints:nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if isOpaque {
            Self.background.setFill()
            dirtyRect.fill()
        }
        let login = controls.watchedLogin
        let alternate = Preferences.shared.alternatingBackgrounds
        for index in visibleRows(dirtyRect).indices {
            let row = rows[index]
            let rect = NSRect(x:0,y:row.y,width:bounds.width,height:row.height)
            guard needsToDraw(rect) else { continue }
            if spotlight == row.message.id || row.highlighted || row.mentions.contains(where: { $0.login == login }) {
                let accent = spotlight == row.message.id ? NSColor.systemYellow : NSColor.systemTeal
                accent.withAlphaComponent(0.12).setFill()
                NSRect(x:0,y:row.y,width:bounds.width,height:row.height).fill()
                accent.setFill()
                NSRect(x:0,y:row.y,width:3,height:row.height).fill()
            } else if alternate && shaded(index) {
                NSColor.labelColor.withAlphaComponent(0.04).setFill()
                NSRect(x:0,y:row.y,width:bounds.width,height:row.contentHeight).fill()
            }
            let sliding = row === swipeReply && swipeOffset > 0
            if sliding {
                context.saveGState()
                let strip = CGRect(x:0,y:row.y,width:swipeOffset,height:row.contentHeight)
                context.clip(to:strip)
                (swipeArmed ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.10)).setFill()
                strip.fill()
                drawReplyArrow(in:strip,size:16,opacity:swipeArmed ? 1 : 0.75)
                context.restoreGState()
                context.saveGState()
                context.clip(to:rect)
                context.translateBy(x:swipeOffset.rounded(),y:0)
            }
            row.draw(context, frames: frames, selection: selected(row))
            if sliding { context.restoreGState() }
            if row === replyHover && !sliding {
                let box = replyRect(row)
                let circle = CGRect(x:box.midX-10,y:box.midY-10,width:20,height:20)
                NSColor(white:Preferences.shared.palette.light ? (replyHot ? 0.74 : 0.86) : (replyHot ? 0.24 : 0.12),alpha:0.96).setFill()
                NSBezierPath(ovalIn:circle).fill()
                drawReplyArrow(in:box,size:13,opacity:replyHot ? 1 : 0.68)
            }
            if row.endsHistory {
                let y = row.y + row.contentHeight + 12
                let label = "Joined chat" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize:11,weight:.medium), .foregroundColor:NSColor.secondaryLabelColor]
                let size = label.size(withAttributes: attrs)
                let x = floor((bounds.width - size.width) / 2)
                NSColor.separatorColor.setFill()
                for start in [Row.inset, bounds.width - x + 8] {
                    NSRect(x:start,y:y,width:max(0,x - Row.inset - 8),height:1).fill()
                }
                label.draw(at: NSPoint(x:x,y:y - size.height/2), withAttributes:attrs)
            }
        }
    }
}

extension Transcript {
    private static let duration: Double = soak ? Double(max(10, (ProcessInfo.processInfo.environment["SOAK_SECONDS"].flatMap(Int.init) ?? 60))) : 2
    private static let soak = CommandLine.arguments.contains("--soak")
    private static let testing = CommandLine.arguments.contains("--smoke-test")

    private func smokeTest() {
        stop()
        controls.active = false
        func check(_ ok: Bool, _ label: String) {
            print(ok ? "PASS" : "FAIL", label)
            if !ok { exit(1) }
        }
        if let window, let content = window.contentView, !Preferences.shared.minimal {
            let center = content.convert(content.bounds,to:nil).maxY - ChannelIdentity.height/2
            let aligned = [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].allSatisfy { kind in
                guard let button = window.standardWindowButton(kind) else { return false }
                return abs(button.convert(button.bounds,to:nil).midY - center) < 0.51
            }
            check(aligned, "traffic lights centered on channel header")
        }
        let received = nextID - (smokeStart ?? nextID)
        let elapsed = CACurrentMediaTime() - smokeTime
        print("Replay:", received, "messages in", elapsed, "seconds")
        let intervals = smokeIntervals.sorted()
        if usedTimer { print("Replay used a timer during occlusion. Display statistics omitted.") }
        if !usedTimer && !intervals.isEmpty {
            for percentile in [50, 95, 99, 100] {
                let millis = intervals[(intervals.count - 1) * percentile / 100] * 1000
                print("Display callback p\(percentile):", millis, "ms")
            }
        }
        let start = Date(timeIntervalSince1970:100)
        check([-1,0,60,3600,90060].map { StreamStats.uptime(from:start,at:start.addingTimeInterval($0)) }
              == [nil,"<1m","1m","1h 0m","25h 1m"],"live duration handles future dates, minutes and long streams")
        check((0...7).map(Guest.retryDelay) == [1,2,4,8,16,32,60,60], "bounded reconnect delay")
        check(Double(received) >= elapsed * 450, "Rust replay sustains at least 90% of target rate")
        check(Tabs.login("https://www.twitch.tv/Example/") == "example" &&
              Tabs.login("#example") == "example" && Tabs.login("bad name") == nil, "channel input")
        let timeline = Emotes.shared.animation(.cat, now: CACurrentMediaTime())
        if let timeline {
            check(timeline.index(at: 0) == 0 && timeline.index(at: timeline.ends[0]) == 1 &&
                  timeline.index(at: timeline.ends.last!) == 0, "timed GIF frame selection and looping")
        }
        print("Emote updates:", frameChanges, "cache bytes:", Emotes.shared.bytes)
        check(Emotes.shared.bytes <= Emotes.limit, "frame budget")
        if CommandLine.arguments.contains("--check-emotes") {
            for key in [EmoteKey.cat, .dance] {
                let clip = Emotes.shared.animation(key, now: CACurrentMediaTime())
                check((clip?.images.count ?? 0) > 1, "animated GIF decoded: " + String(describing: key))
            }
            check(frameChanges > 0, "visible frame updates")
        }
        print("Bottom:", bottom, "visible:", visibleRect, "following:", controls.following, "viewport:", viewport)
        check(abs(visibleRect.maxY - bottom) < 1, "following bottom")
        let tint = shaded(1)
        shiftShading(by:3)
        check(shaded(4) == tint && shaded(5) != tint,"odd history prepend preserves alternating message backgrounds")
        shiftShading(by:3)
        let lastEdge = contentEnd
        setComposerInset(54)
        check(abs(visibleRect.maxY - lastEdge - 54) < 1, "newest message clears the floating composer")
        let icon = CGPoint(x:visibleRect.maxX - 80,y:visibleRect.maxY - 27)
        check(!ownsPointer(icon) && ownsPointer(CGPoint(x:icon.x,y:lastEdge - 1)), "composer owns its cursor while transcript retains the row above")
        setComposerInset(220)
        check(abs(visibleRect.maxY - lastEdge - 220) < 1, "suggestions expand clearance without moving row coordinates")
        setComposerInset(0)
        check(ownsPointer(CGPoint(x:visibleRect.midX,y:visibleRect.maxY - 27)), "collapsing composer restores transcript pointer tracking")
        if let bitmap = bitmapImageRepForCachingDisplay(in: visibleRect) {
            cacheDisplay(in: visibleRect, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/transcript.png"))
        }
        scroll(NSPoint(x: 0, y: bottom - viewport.height - 200))
        guard let readingAnchor = visibleRows(visibleRect).first else { check(false,"visible reading anchor"); return }
        let readingOffset = visibleRect.minY - readingAnchor.y
        let appearance = Preferences.shared
        let priorDark = appearance.darkTheme
        let priorLight = appearance.lightTheme
        guard let older = rows.first, older.y + older.height < visibleRect.minY,
              let previousLine = older.lines.first else {
            check(false,"offscreen history for palette change")
            return
        }
        if appearance.palette.light {
            appearance.lightTheme = priorLight == .mist ? .linen : .mist
        } else {
            appearance.darkTheme = priorDark == .mocha ? .tokyo : .mocha
        }
        check(older.lines.first !== previousLine && !controls.following &&
              abs(visibleRect.minY - readingAnchor.y - readingOffset) < 1,
              "changing palette rebuilds offscreen text without moving the reader")
        scroll(NSPoint(x:0,y:older.y))
        check(visibleRows(visibleRect).first === older, "scroll back to recolored history")
        appearance.darkTheme = priorDark
        appearance.lightTheme = priorLight
        scroll(NSPoint(x:0,y:readingAnchor.y + readingOffset))
        setComposerInset(54)
        check(abs(visibleRect.minY - readingAnchor.y - readingOffset) < 1, "composer transition preserves reading anchor")
        setComposerInset(0)
        append(20)
        check(!controls.following && abs(visibleRect.minY - readingAnchor.y - readingOffset) < 1, "incoming batch preserves reading position")
        jump()
        if let window {
            let original = window.frame
            var smaller = original
            smaller.size.width -= 60
            smaller.size.height -= 40
            window.setFrame(smaller, display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            check(controls.following && abs(visibleRect.maxY - bottom) < 1, "follow through resize")
            window.setFrame(original, display: true)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        if let row = rows.first(where: { !$0.replacements.isEmpty }),
           let slot = row.slots.first(where: { $0.position >= 0 }) {
            let point = CGPoint(x:slot.rect.midX,y:row.y + slot.rect.midY)
            check(hit(point)?.2?.name == slot.name, "emote hit test")
            if Preferences.shared.click {
                check(cursor(at:point) === NSCursor.pointingHand, "clickable emote uses hand cursor")
            }
            check(row.copyText(NSRange(location:0,length:row.rendered.length)) == row.message.author + ": " + row.message.body, "copy retains emote codes")
        } else { check(false, "emote layout") }
        let savedY = visibleRect.minY
        holdingHover = true
        append(10)
        check(visibleRect.minY == savedY && controls.following, "hover holds the viewport")
        holdingHover = false
        resumeReading()
        check(abs(visibleRect.maxY - bottom) < 1, "hover release resumes following")
        var swipe = ReplySwipe()
        swipe.move(30,2)
        check(swipe.reveal > 0 && !swipe.ready,"short swipe reveals without starting reply")
        let partial = swipe.reveal
        swipe.move(50,3)
        check(swipe.reveal > partial && swipe.reveal < 70,"reply reveal follows fingers with resistance")
        check(swipe.ready,"deliberate right swipe arms a reply")
        swipe.move(-25,0)
        check(!swipe.ready,"reversing before release disarms reply")
        swipe.move(-100,0)
        check(swipe.reveal == 0 && !swipe.ready,"reverse drag closes reveal")
        swipe = ReplySwipe()
        swipe.move(1,12)
        swipe.move(200,0)
        check(!swipe.ready,"vertical scroll cannot arm a reply")
        var recall = InputRecall()
        recall.sent("first")
        recall.sent("second")
        check(recall.move(1,draft:"draft") == "second" && recall.move(-1,draft:"second") == "draft", "recall restores unsent draft")
        var example = rows[0].message
        example.body = "Hi @AlphaCrash_, me@site.com https://site.com/@other @NOVA"
        let rules = ReadingRules(["@"+example.login,"filtered","NOVA","Guest"])
        check(rules.hides(example) && rules.highlights(example.body) && rules.watch == "guest", "ignore, highlight and guest rules")
        check(ReadingRules(["","ALPHACRASH"]).hides(example), "phrase filter is case insensitive")
        let originalFamily = Preferences.shared.fontFamily
        Preferences.shared.fontFamily = "Menlo"
        check(Preferences.shared.chatFont(ofSize:15).familyName == "Menlo" &&
              Row(example,width:300).mentions.count == 2, "custom chat font preserves mention layout")
        Preferences.shared.fontFamily = originalFamily
        let sampleRow = Row(example,width:300)
        check(sampleRow.mentions.map(\.login) == ["alphacrash_", "nova"], "punctuated mentions exclude email and URL")
        check(participants("MiS").map(\.login) == ["miso"], "recent sender suggestions")
        let sampleTab = Controls()
        sampleTab.transcript = self
        sampleTab.catalog.words = ["KEKW":.cat,"KEKWait":.dance]
        if let window, let host = window.contentView {
            let fresh = DraftEditor()
            let scroll = DraftField.makeScroll(editor:fresh,tab:sampleTab)
            host.addSubview(scroll)
            let previous = window.firstResponder
            defer {
                window.makeFirstResponder(previous)
                scroll.removeFromSuperview()
            }
            guard let input = fresh.field else { check(false,"fresh composer installed"); return }
            @MainActor func caretLine() -> CGRect {
                _ = input.measureDraft()
                input.scrollRangeToVisible(input.selectedRange())
                let rect = input.firstRect(forCharacterRange:input.selectedRange(),actualRange:nil)
                return scroll.convert(window.convertFromScreen(rect),from:nil)
            }
            _ = input.measureDraft()
            window.makeFirstResponder(input)
            let empty = caretLine()
            input.insertText("a",replacementRange:input.selectedRange())
            let typed = caretLine()
            check(empty.height > 0 && abs(empty.midY - scroll.bounds.midY) <= 1 &&
                  empty.minY == typed.minY && empty.height == typed.height,
                  "empty composer caret matches first typed character")
            input.deleteBackward(nil)
            check(caretLine() == empty,"deleting the last character restores the empty caret")
            fresh.replace(String(repeating:"long draft ",count:12))
            _ = caretLine()
            fresh.replace("")
            check(caretLine() == empty,"clearing a scrolled draft restores the empty caret")
        }
        let wrapping = DraftEditor()
        let draftScroll = DraftField.makeScroll(editor:wrapping,tab:sampleTab)
        if let input = wrapping.field {
            wrapping.replace("short message")
            let single = input.measureDraft()
            wrapping.replace(String(repeating:"word ",count:8))
            let double = input.measureDraft()
            check(single == 24 && double > single && input.wraps,"composer grows on wrapping")
            wrapping.replace(String(repeating:"word ",count:90))
            let maximum = input.measureDraft()
            check(maximum > double && maximum < 100 && input.frame.height > maximum,"long draft scrolls after four lines")
            draftScroll.setFrameSize(NSSize(width:125,height:maximum))
            draftScroll.layoutSubtreeIfNeeded()
            wrapping.replace("@averylongtwitchusername KEKW hello 👋")
            let mixed = input.measureDraft()
            check(mixed > single && wrapping.text == "@averylongtwitchusername KEKW hello 👋","narrow composer retains full mention and emote codes")
            wrapping.replace("")
            check(input.measureDraft() == single && !input.wraps,"clearing a draft collapses the composer")
        } else { check(false,"draft field installed") }
        let editor = DraftEditor()
        let field = DraftTextView(usingTextLayoutManager:false)
        field.isRichText = true
        editor.field = field
        editor.tab = sampleTab
        field.delegate = editor
        editor.replace("🌙 :kek later")
        field.setSelectedRange(NSRange(location:"🌙 :kek".utf16.count,length:0))
        editor.refresh()
        check(editor.choices.map(\.name) == ["KEKW","KEKWait"], "emote matches at UTF-16 caret")
        if let choice = editor.choices.first { editor.choose(choice) }
        check(editor.text == "🌙 KEKW later" && editor.choices.isEmpty, "emote insertion preserves surrounding text")
        check(field.string == "🌙 \u{fffc} later" && field.expanded(NSRange(location:3,length:1)) == "KEKW",
              "emote is a single object with plain clipboard code")
        if let timeline, timeline.images.count > 1 {
            let posters: [EmoteKey:CGImage] = [.cat:timeline.images[0]]
            let next = EmotePlayback<EmptyView>.frames(posters,playing:[.cat],now:timeline.ends[0])
            let paused = EmotePlayback<EmptyView>.frames(posters,playing:[],now:timeline.ends[0])
            let caret = field.selectedRange()
            let cell = (field.textStorage?.attribute(.attachment,at:3,effectiveRange:nil) as? NSTextAttachment)?.attachmentCell as? NSCell
            let original = cell?.image
            field.loadImages(next)
            check(next[.cat] === timeline.images[1] && cell?.image !== original, "animated preview and draft advance together")
            let updated = cell?.image
            field.loadImages(next)
            check(updated === cell?.image && field.selectedRange() == caret && editor.text == "🌙 KEKW later",
                  "duplicate frame preserves image, caret and outgoing code")
            field.loadImages(paused)
            check(paused[.cat] === timeline.images[0] && cell?.image !== updated, "paused playback restores poster")
        }
        field.setSelectedRange(NSRange(location:4,length:0))
        field.deleteBackward(nil)
        check(editor.text == "🌙  later","backspace removes the entire emote")
        editor.replace("email@MiS")
        check(editor.choices.isEmpty, "no mention inside an email")
        editor.replace("@MiS")
        check(editor.choices.first?.sender?.login == "miso", "mention includes sender identity")
        if let choice = editor.choices.first { editor.choose(choice) }
        check(editor.text == "@miso ", "mention inserts canonical login")
        check(field.string == "\u{fffc} ", "mention is a single object")
        field.setSelectedRange(NSRange(location:0,length:0))
        field.deleteForward(nil)
        check(editor.text == " ", "forward delete removes the entire mention")
        var geometry = Catalog()
        geometry.words = ["WideEgg":.seven("wide"), "Kapp":.seven("narrow"), "SteerR":.seven("overlay")]
        geometry.dimensions = [.seven("wide"):CGSize(width:96,height:32), .seven("narrow"):CGSize(width:13,height:32),
                               .seven("overlay"):CGSize(width:40,height:32)]
        geometry.overlays = ["SteerR"]
        example.badges = []
        example.body = "WideEgg Kapp SteerR WideEgg WideEgg"
        let wide = Row(example,width:300,catalog:geometry)
        let scale = CGFloat(Preferences.shared.size)/100
        check(wide.slots.count == 5 && wide.slots[0].rect.width == 96*scale &&
              wide.slots[0].rect.height == 32*scale, "provider aspect ratio and size")
        check(abs(wide.slots[1].rect.midX - wide.slots[2].rect.midX) <= 0.5 &&
              wide.slots[3].rect.intersects(wide.slots[2].rect) == false, "overlay centered with independent advance")
        check(wide.lines.count >= 2 && wide.slots.allSatisfy { $0.rect.maxX <= 283 && $0.rect.maxY <= wide.height },
              "wide emotes wrap inside a narrow pane")
        append(4096 - rows.count)
        scroll(NSPoint(x: 0, y: bottom - viewport.height - 350))
        check(!controls.following, "manual scroll stops follow")
        let anchor = visibleRows(visibleRect).first!
        let offset = anchor.y - visibleRect.minY
        append(40)
        check(rows.count <= 4096 && visibleRows(visibleRect).first === anchor &&
              abs(anchor.y - visibleRect.minY - offset) < 1, "stable anchor through eviction")
        jump()
        check(abs(visibleRect.maxY - bottom) < 1, "jump to latest")
        let sample = "@id=one;user-id=42;badges=moderator/1,vip/1,subscriber/7;emotes=25:0-4 :demo!x PRIVMSG #demo :Kappa"
        if let event = parseChat(line: sample, channel: "demo") {
            let initial = rows.count
            pending.append(event)
            drain()
            check(rows.count == initial+1 && rows.last?.slots.first?.key == .twitch("25") &&
                  rows.last?.message.badges.count == 3, "live event with three badges and Twitch emote")
            pending.append(.delete(target: "one"))
            drain()
            check(rows.count == initial, "delete event removes the matching row")
            pending.append(event)
            pending.append(.moderate(user: "", login: "DEMO", seconds: 60))
            drain()
            check(rows.count == initial, "timeout without ID is scoped to login")
            pending.append(event)
            drain()
            pending.append(.moderate(user: "42", login: "", seconds: nil))
            drain()
            check(rows.count == initial, "ban removes retained messages by ID")
            pending.append(.clearRoom)
            pending.append(event)
            drain()
            check(rows.count == 1 && rows.first?.message.remoteId == "one", "clear preserves subsequent messages")
        } else { check(false, "guest event parsing") }
        let old = "@id=old;tmi-sent-ts=1000;user-id=80 :prior!x PRIVMSG #demo :earlier"
        let entries = ChannelHistory.decode([old, old, old.replacingOccurrences(of:"id=old",with:"id=removed;rm-deleted=1"), old.replacingOccurrences(of:"1000",with:"3000").replacingOccurrences(of:"id=old",with:"id=new")], channel:"demo", before:Date(timeIntervalSince1970:2))
        check(entries.count == 1 && entries.first?.date.timeIntervalSince1970 == 1, "pre-join cutoff, deduplication and moderation")
        prependHistory(entries)
        check(rows.count == 2 && rows.first?.endsHistory == true && rows.last?.message.remoteId == "one", "earlier rows precede live messages")
        let before = searchSnapshot()
        pending.append(.delete(target: "one"))
        drain()
        let after = searchSnapshot()
        let base = nextID
        nextID += UInt64(ChannelHistory.limit)
        var child = example
        child.id = nextID
        child.parentId = "missing"
        child.threadId = "old"
        child.badges = [ChatBadge(key:"moderator",version:"1")]
        child.remoteId = "child"
        child.body = "Hello @NOVA!"
        appendBatch([child])
        var recovered = entries[0]
        recovered.message.remoteId = "missing"
        mergeGap([entries[0], recovered],base:base)
        check(rows.count == 3 && rows.last?.parent?.message.id == base && rows[1].message.remoteId == "missing", "reconnect deduplicates and restores reply order")
        let card = RecentMessages(login:"",title:"Reply chain",transcript:self,thread:"old",selected:child.id)
        history = card
        refreshCard()
        check(card.entries.last?.message.badges.first?.key == "moderator" && card.entries.last?.parent?.remoteId == "missing", "thread keeps sender badges and direct parent")
        if let row = rows.last {
            check(cursor(at:CGPoint(x:25,y:row.y + 5)) === NSCursor.pointingHand, "reply uses hand cursor")
            let y = row.y + row.replyHeight + 10
            check(cursor(at:CGPoint(x:viewport.width-2,y:y)) === NSCursor.arrow, "whitespace has no text or link cursor")
            let senderX = Row.inset + (Preferences.shared.timestamps ? 38 : 0) + (Preferences.shared.badges ? (Preferences.shared.minimal ? 16 : 19) : 0) + 3
            check(cursor(at:CGPoint(x:senderX,y:y)) === NSCursor.pointingHand, "sender uses hand cursor")
        }
        controls.reply = recovered.message
        pending.append(.delete(target:"missing"))
        drain()
        check(rows.last?.parent == nil && controls.reply == nil && byRemote["missing"] == nil, "moderation clears reply context and draft target")
        check(card.entries.last?.id == child.id && card.entries.last?.parent == nil, "thread remains readable after an intermediate deletion")
        let previewRow = Row(child,width:276,catalog:catalog,previewBody:true)
        check(previewRow.rendered as String == child.body && previewRow.replyHeight == 0 && previewRow.mentions.first?.login == "nova", "preview body preserves mention with no duplicate sender")
        let suffix = Preferences.shared.minimal ? "minimal" : "standard"
        let testTab = Controls(channel:"testinbox" + suffix)
        testTab.active = false
        let lifecycle = Tabs(replay:false)
        check(lifecycle.welcoming && lifecycle.headerTabs.isEmpty,"normal workspace starts without a replay tab")
        lifecycle.open("secondroom" + suffix)
        let second = lifecycle.current
        lifecycle.all.append(testTab)
        lifecycle.pin(testTab)
        let alice = Account(), bob = Account()
        second.useDefaultSender(alice)
        check(second.senderID == alice.id, "unassigned chat uses the only connected sender")
        second.useDefaultSender(bob)
        check(second.senderID == alice.id && Controls(channel:second.channel).senderID == alice.id,
              "another account cannot replace the chosen sender on restore")
        testTab.choose(bob)
        second.reply = child
        testTab.reply = child
        testTab.insertMention = "nova"
        let generation = testTab.senderGeneration
        Accounts.shared.requestingTab = testTab
        testTab.choose(nil)
        testTab.useDefaultSender(alice)
        let restoredGuest = Controls(channel:testTab.channel)
        restoredGuest.useDefaultSender(alice)
        check(testTab.senderID == nil && restoredGuest.senderID == nil, "explicit guest stays read only")
        check(testTab.reply == nil && testTab.insertMention == nil && testTab.senderGeneration != generation &&
              Accounts.shared.requestingTab == nil, "guest switch clears pending account work")
        check(second.senderID == alice.id && second.reply == child, "other split retains its sender and reply")
        lifecycle.sleepChanged(true)
        check(!testTab.active && !second.active && second.status == "Sleeping", "sleep suspends split and guest connection")
        lifecycle.sleepChanged(false)
        check(testTab.active && second.active && lifecycle.all.count == 2, "wake restores only visible panes")
        lifecycle.open("thirdroom")
        let third = lifecycle.current
        check(lifecycle.split == nil && lifecycle.headerTabs.count == 2 && lifecycle.companion(second) === testTab, "switching tabs preserves the split")
        lifecycle.cycle(-1)
        check(lifecycle.current === second && lifecycle.split === testTab && !third.active, "cycling restores both split panes")
        lifecycle.select(testTab)
        check(lifecycle.current === testTab && lifecycle.split === second, "selecting the companion promotes it")
        lifecycle.closeCurrentChat()
        check(lifecycle.current === second && lifecycle.split == nil, "closing split primary keeps companion")
        lifecycle.pin(third)
        lifecycle.focusedPane = third
        lifecycle.closeCurrentChat()
        check(lifecycle.current === second && lifecycle.split == nil && !lifecycle.all.contains(where: { $0 === third }), "close targets focused secondary pane")
        lifecycle.closeCurrentChat()
        check(lifecycle.welcoming && lifecycle.all.isEmpty && lifecycle.split == nil, "closing last chat shows empty state")
        lifecycle.open("nextroom",secondary:true)
        check(lifecycle.current.channel == "nextroom" && lifecycle.split == nil && lifecycle.headerTabs.count == 1,"opening from empty starts a single channel")
        for width in [92,180,310,560,900] {
            for i in 0..<15 {
                let layout = TabSizing(space:CGFloat(width),count:15,selected:i)
                if !layout.visible.contains(i) || layout.overflow+layout.visible.count != 15 { check(false,"tab visibility") }
            }
        }
        check(true,"active tab remains visible at narrow and wide sizes")
        testTab.active = false
        let inbox = Mentions()
        inbox.receive(child,in:testTab,overrideLogin:"nova")
        check(inbox.hasUnread(testTab.channel), "hidden chat receives unread mention")
        inbox.discard(testTab.channel) { $0.remoteId == "child" }
        check(inbox.items.isEmpty, "removed message leaves mentions inbox")
        var direct = child
        direct.parentLogin = "nova"
        direct.body = "great idea"
        inbox.receive(direct,in:testTab,overrideLogin:"nova")
        check(inbox.hasUnread(testTab.channel),"direct replies without an @ enter the inbox")
        var modes = RoomModes()
        check(!modes.restricted && RoomModes(followers:0).restricted && RoomModes(followers:10).followRequirement.contains("10"),"chat restrictions distinguish open, follow and timed follow modes")
        modes.apply("slow=15;followers-only=10;subs-only=1;emote-only=1")
        check(modes.headerSymbol == "lock" && modes.requirements.count == 4 && modes.requirements.contains(modes.followRequirement),"one header indicator covers simultaneous restrictions and follow time")
        check(RoomModes().headerSymbol == nil && RoomModes(slow:15).headerSymbol == "timer","open rooms stay clear and slow mode has a timer")
        modes.apply("subs-only=0;followers-only=-1")
        check(modes.headerSymbol == "face.smiling" && modes.requirements.count == 2, "header tracks live rule changes")
        check(modes.slow == 15 && modes.emotes && !modes.subscribers && modes.followers == -1,"partial ROOMSTATE updates preserve unchanged restrictions")
        direct.sourceRoom = "42"
        direct.activity = "Cheered 5 bits"
        direct.body = "Hi @nova"
        let shared = Row(direct,width:235)
        check(shared.replyHeight == 34 && shared.mentions.first?.login == "nova","compact shared chat attribution preserves replies and mentions")
        check(LinkCard.supported(URL(string:"https://clips.twitch.tv/Example")!) &&
              !LinkCard.supported(URL(string:"https://twitch.tv.example.org/watch")!), "automatic preview host boundary")
        Task {
            present(card,at:CGPoint(x:visibleRect.midX,y:visibleRect.midY))
            try? await Task.sleep(for:.milliseconds(450))
            guard let panel = preview?.contentViewController?.view.window, panel !== window,
                  let root = card.entries.first, root.id != child.id else { check(false,"native thread window"); return }
            @MainActor func press(_ key: UInt16, _ characters: String) {
                if let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                               windowNumber:panel.windowNumber,context:nil,characters:characters,
                                               charactersIgnoringModifiers:characters,isARepeat:false,keyCode:key) {
                    panel.sendEvent(event)
                }
            }
            press(126,"\u{F700}")
            try? await Task.sleep(for:.milliseconds(90))
            press(36,"\r")
            try? await Task.sleep(for:.milliseconds(90))
            check(spotlight == root.id && preview == nil,"keyboard navigation and jump in native thread window")
            showUser(child.login,at:CGPoint(x:visibleRect.midX,y:visibleRect.midY))
            try? await Task.sleep(for:.milliseconds(450))
            @MainActor func messageRegion(_ view: NSView) -> NSView? {
                if view is HandCursor.Region && view.visibleRect.width > 140 { return view }
                for subview in view.subviews {
                    if let target = messageRegion(subview) { return target }
                }
                return nil
            }
            guard let content = preview?.contentViewController?.view, let popup = content.window,
                  let region = messageRegion(content) else { check(false,"history message cursor region"); return }
            let location = region.convert(CGPoint(x:region.visibleRect.midX,y:region.visibleRect.midY),to:nil)
            for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                if let event = NSEvent.mouseEvent(with:kind,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                                  windowNumber:popup.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1) {
                    popup.sendEvent(event)
                }
            }
            try? await Task.sleep(for:.milliseconds(90))
            check(spotlight == child.id && preview == nil,"click through hand cursor region in native user history")
            if let window, let host = window.contentView, let input = wrapping.field {
                NSApp.activate(ignoringOtherApps:true)
                window.makeKeyAndOrderFront(nil)
                host.addSubview(draftScroll)
                defer {
                    draftScroll.removeFromSuperview()
                    withExtendedLifetime(sampleTab) {}
                }
                for draft in ["","👋 hello"] {
                    wrapping.replace(draft)
                    input.setSelectedRange(NSRange(location:0,length:0))
                    showUser(child.login,at:CGPoint(x:visibleRect.midX,y:visibleRect.midY))
                    try? await Task.sleep(for:.milliseconds(250))
                    mentionFromCard(child.login)
                    try? await Task.sleep(for:.milliseconds(40))
                    guard let login = controls.insertMention else { check(false,"history requests mention"); return }
                    controls.insertMention = nil
                    wrapping.mention(login)
                    try? await Task.sleep(for:.milliseconds(350))
                    check(window.firstResponder === input,"history returns first responder to composer")
                    check(!NSApp.isActive || window.isKeyWindow,"composer owns the active window after history closes")
                    check(input.selectedRange() == NSRange(location:input.string.utf16.count,length:0),
                          "history returns caret after mention and trailing space")
                    input.insertText("hi",replacementRange:input.selectedRange())
                    check(wrapping.text == (draft.isEmpty ? "" : draft + " ") + "@" + login + " hi",
                          "typing after history mention preserves draft")
                }
            } else { check(false,"history mention test host") }
            if let window, let scroll = enclosingScrollView {
                let prefs = Preferences.shared
                let originalBehavior = window.collectionBehavior
                let originalOpacity = window.isOpaque
                prefs.minimal = true
                prefs.minimalComposer = true
                check(prefs.showsComposer,"minimal chat can keep its composer")
                let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
                menus.forEach { $0.update() }
                let file = menus.first { $0.item(withTitle:"Open Channel…") != nil }
                check(file?.item(withTitle:"Close Chat")?.keyEquivalent == "w","File closes the active chat with Command-W")
                // Find by command so this also works on non-English macOS.
                let view = menus.first { $0.item(withTitle:"Overlay Mode") != nil }
                let toggle = view?.item(withTitle:"Overlay Mode")
                check(view?.item(withTitle:"Minimal Mode") != nil && view?.item(withTitle:"Keep Chat on Top") != nil,
                      "View groups window modes")
                check(toggle?.keyEquivalent == "o" && toggle?.keyEquivalentModifierMask == [.command,.option],
                      "Overlay shortcut uses Option-Command-O")
                if let view, let toggle {
                    view.performActionForItem(at:view.index(of:toggle))
                }
                try? await Task.sleep(for:.milliseconds(200))
                check(prefs.overlay,"View menu enters overlay")
                check(!prefs.showsComposer && !window.isOpaque && !scroll.drawsBackground && !isOpaque &&
                      window.standardWindowButton(.closeButton)?.isHidden == true,
                      "overlay hides composer and native controls and clears both backing surfaces")
                prefs.overlay = false
                try? await Task.sleep(for:.milliseconds(200))
                check(prefs.minimal && prefs.showsComposer && window.isOpaque == originalOpacity &&
                      window.collectionBehavior == originalBehavior && scroll.drawsBackground && isOpaque,
                      "leaving overlay restores Minimal mode and window behavior")
                prefs.minimalComposer = false
                check(!prefs.showsComposer,"minimal composer remains optional")
                prefs.minimal = false
                prefs.lightTheme = .linen
                prefs.darkTheme = .tokyo
                prefs.theme = .light
                check(prefs.palette.background == ChatTheme.linen.palette.background,"light palette applies to existing chats")
                prefs.theme = .dark
                check(prefs.palette.background == ChatTheme.tokyo.palette.background,"independent dark palette")
                prefs.theme = .auto
                check(NSApp.appearance == nil && prefs.palette.light == prefs.theme.isLight,"Auto follows macOS")
                let restored = Preferences()
                check(restored.lightTheme == .linen && restored.darkTheme == .tokyo && restored.theme == .auto &&
                      !restored.overlay,"palette choices persist and overlay is session only")
            }
            await Account.smokeChecks(check)
            let body = await SearchEntry.matches(before, query: "kaPpa")
            let name = await SearchEntry.matches(before, query: "demo")
            let removed = await SearchEntry.matches(after, query: "Kappa")
            check(body.count == 1 && name.first?.id == body.first?.id, "search by text and sender")
            check(removed.isEmpty, "deleted message removed from search")
            exit(0)
        }
    }
}

extension Transcript: NSPopoverDelegate {
    func popoverDidShow(_ notification:Notification) {
        guard let pop = notification.object as? NSPopover, pop === preview,
              let view = pop.contentViewController?.view else { return }
        view.window?.makeKey()
        _ = PreviewKeys.focus(in:view)
    }
}
