import AppKit

// v133 (Marko, 29.12.2026: "It's repeating last message. It doesn't pass new message."): his clipboard is lent to a take for one ⌘V.
// It was given back 600 ms after the key, read or not: on a loaded Mac the Claude app read it later and typed what had been on it
// before, an OLDER take. Now the take is a promise that says when it is read, and his clipboard comes back only after that. Nobody
// read it within the limit: the take stays on the clipboard (a very late app still gets the right words) and his own is owed to him,
// given back after the next take. What he copies meanwhile is never written over. Test: tests/late_reader_test.sh.
enum Lent {
    typealias Kept = [[NSPasteboard.PasteboardType: Data]]
    enum End: Equatable { case notSent, read, neverRead, hisCopy }

    /// the take, handed over when an app asks for it
    private final class Offer: NSObject, NSPasteboardItemDataProvider {
        let text: String
        private let lock = NSLock()
        private var at: Date?
        init(_ t: String) { text = t }
        var readAt: Date? { lock.lock(); defer { lock.unlock() }; return at }
        func pasteboard(_ pb: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            item.setString(type == .string ? text : "", forType: type)
            guard type == .string else { return }
            lock.lock(); if at == nil { at = Date() }; lock.unlock()
        }
    }
    /// clipboard managers skip what carries this mark (nspasteboard.org), so the one who reads is the box's app
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// an unread take is still on that clipboard: this is what he had there
    private static var owed: (board: NSPasteboard.Name, count: Int, kept: Kept)?

    static func keep(_ pb: NSPasteboard) -> Kept {
        if let o = owed, o.board == pb.name, o.count == pb.changeCount { return o.kept }
        return pb.pasteboardItems?.map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        } ?? []
    }
    static func giveBack(_ kept: Kept, to pb: NSPasteboard) {
        pb.clearContents()
        let items = kept.map { d -> NSPasteboardItem in
            let i = NSPasteboardItem()
            for (t, v) in d { i.setData(v, forType: t) }
            return i
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    /// `press` sends the key (false: none was sent); `stop`: a lock swallowed it, nobody will read
    @discardableResult static func lend(_ text: String, on pb: NSPasteboard = .general, limit: TimeInterval = 10, stop: () -> Bool = { false }, press: () -> Bool) -> End {
        let kept = keep(pb), offer = Offer(text), item = NSPasteboardItem()
        owed = nil
        item.setDataProvider(offer, forTypes: [.string, transient])
        let count = pb.clearContents()
        pb.writeObjects([item])
        let sent = press(), key = Date()
        if sent {
            // never sooner than the 600 ms of before, and 400 ms after the first read (an app may ask more than once)
            while pb.changeCount == count {
                let now = Date()
                if let r = offer.readAt { if now.timeIntervalSince(key) >= 0.6, now.timeIntervalSince(r) >= 0.4 { break } }
                else if now.timeIntervalSince(key) >= limit || stop() { break }
                // the promise is answered on the main thread: never block it
                if Thread.isMainThread { RunLoop.current.run(until: now.addingTimeInterval(0.02)) } else { usleep(20_000) }
            }
        }
        guard pb.changeCount == count else { return sent ? .hisCopy : .notSent }
        if sent, offer.readAt == nil { owed = (pb.name, count, kept); return .neverRead }
        giveBack(kept, to: pb)
        return sent ? .read : .notSent
    }
}
