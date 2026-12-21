import AppKit
import QuartzCore

final class Transcript: NSView {
    let controls: Controls
    private var rows: [Row] = []
    private var nextID: UInt64 = 0
    private var updating = false
    private var link: CADisplayLink?
    private var lastTick = 0.0, lastReport = 0.0, credit = 0.0
    private var ticks = 0
    private var phase = 0
    private var viewport = CGSize.zero
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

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
        resizeTranscript()
        append(100)
        if CommandLine.arguments.contains("--smoke-test") {
            controls.rate = 500
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.smokeTest() }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncClock()
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc func syncClock() {
        guard !controls.paused, window?.occlusionState.contains(.visible) == true else {
            stop()
            return
        }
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
        credit += min(0.25, now - lastTick) * Double(controls.rate)
        lastTick = now
        let count = Int(credit)
        if count > 0 {
            credit -= Double(count)
            append(count)
        }
        let newPhase = Int(now * 24)
        if phase != newPhase {
            phase = newPhase
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                for row in visibleRows(visibleRect) {
                    for point in row.hearts {
                        setNeedsDisplay(NSRect(x: point.x - 10, y: row.y + point.y - 10, width: 20, height: 20))
                    }
                }
            }
        }
        ticks += 1
        let elapsed = now - lastReport
        if elapsed >= 1 {
            controls.status = "\(rows.count) rows   ·   \(Int((Double(ticks) / elapsed).rounded())) ticks/s"
            lastReport = now
            ticks = 0
        }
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

    private var bottom: CGFloat { rows.last.map { $0.y + $0.height } ?? 0 }

    func append(_ count: Int) {
        let batch = replay(start: nextID, count: UInt32(count))
        nextID += UInt64(batch.count)
        let oldY = visibleRect.minY
        var removed: CGFloat = 0
        for message in batch {
            let row = Row(message, width: viewport.width)
            row.y = bottom
            rows.append(row)
        }
        // Amortize coordinate changes across a chunk of evictions.
        if rows.count > 4096 {
            let drop = rows.count - 3584
            removed = rows[drop].y
            rows.removeFirst(drop)
            for row in rows { row.y -= removed }
        }
        updateFrame(anchor: oldY - removed)
    }

    @objc private func resizeTranscript() {
        guard !updating, let size = enclosingScrollView?.contentSize, size != viewport else { return }
        let first = visibleRows(visibleRect).first
        let offset = visibleRect.minY - (first?.y ?? 0)
        if size.width != viewport.width {
            var y: CGFloat = 0
            for row in rows {
                row.layout(size.width)
                row.y = y
                y += row.height
            }
        }
        viewport = size
        updateFrame(anchor: (first?.y ?? 0) + offset)
    }

    private func updateFrame(anchor: CGFloat) {
        updating = true
        defer { updating = false }
        setFrameSize(NSSize(width: viewport.width, height: max(viewport.height, bottom)))
        let end = max(0, bottom - viewport.height)
        let y = controls.following ? end : min(end, max(0, anchor))
        if visibleRect.minY != y { scroll(NSPoint(x: 0, y: y)) }
        setNeedsDisplay(visibleRect)
    }

    @objc private func scrolled() {
        guard !updating, !rows.isEmpty else { return }
        let following = visibleRect.maxY >= bottom - 1
        if following != controls.following { controls.following = following }
    }

    func jump() {
        controls.following = true
        updateFrame(anchor: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.085, alpha: 1).setFill()
        dirtyRect.fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pulse = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0.9 + 0.1 * sin(Double(phase) * 0.32)
        for row in visibleRows(dirtyRect) where needsToDraw(NSRect(x: 0, y: row.y, width: bounds.width, height: row.height)) {
            row.draw(context, pulse: pulse)
        }
    }
}

extension Transcript {
    private func smokeTest() {
        stop()
        func check(_ ok: Bool, _ label: String) {
            print(ok ? "PASS" : "FAIL", label)
            if !ok { exit(1) }
        }
        print("Replay:", nextID, controls.status, visibleRect, bottom)
        check(nextID > 500, "display link and Rust replay")
        check(abs(visibleRect.maxY - bottom) < 1, "following bottom")
        if let bitmap = bitmapImageRepForCachingDisplay(in: visibleRect) {
            cacheDisplay(in: visibleRect, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/transcript.png"))
        }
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
        exit(0)
    }
}
