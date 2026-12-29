// The late reader (29.12.2026: a take was typed as an OLDER text, because the clipboard was put back before the busy app read it).
// Private named pasteboards only, never his clipboard; the reader is a second process, as the box's app is. No window, no key.
import AppKit

let args = CommandLine.arguments
if args.count > 3, args[1] == "read" {                       // the box's app: "⌘V" is a line on stdin, the clipboard is read later
    _ = NSPasteboard(name: .init(args[2])).changeCount        // awake before the key
    print("ready"); fflush(stdout)
    _ = readLine()
    usleep(UInt32(args[3])! * 1000)
    print(NSPasteboard(name: .init(args[2])).string(forType: .string) ?? "(nothing)")
    exit(0)
}

final class Reader {
    let p = Process(), i = Pipe(), o = Pipe()
    init(_ pb: NSPasteboard, _ ms: Int) {
        p.executableURL = URL(fileURLWithPath: args[0]); p.arguments = ["read", pb.name.rawValue, "\(ms)"]
        p.standardInput = i; p.standardOutput = o
        try! p.run()
        _ = o.fileHandleForReading.availableData               // "ready"
    }
    func key() { i.fileHandleForWriting.write(Data("v\n".utf8)) }
    func got() -> String { p.waitUntilExit(); return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines) }
}
var bad = 0
func t(_ n: String, _ ok: Bool, _ saw: String = "") { print("\(ok ? "ok  " : "FAIL") \(n)\(ok ? "" : "  [\(saw)]")"); if !ok { bad += 1 } }
let html = NSPasteboard.PasteboardType.html
func board() -> NSPasteboard {
    let pb = NSPasteboard(name: .init("vox-test-\(UUID().uuidString)"))
    pb.clearContents(); let i = NSPasteboardItem()
    i.setString("OLD TAKE", forType: .string); i.setString("<b>OLD</b>", forType: html); pb.writeObjects([i])
    return pb
}
func whole(_ pb: NSPasteboard) -> Bool { pb.string(forType: .string) == "OLD TAKE" && pb.string(forType: html) == "<b>OLD</b>" }

DispatchQueue(label: "typer").async {                         // as in the app: the paste off the main thread, the main run loop free
    for ms in [50, 900, 4000] {
        let pb = board(), r = Reader(pb, ms), at = Date()
        let end = Lent.lend("NEW TAKE", on: pb) { r.key(); return true }
        let took = Date().timeIntervalSince(at), got = r.got()
        t("the app reads \(ms) ms after the key: it gets the new take", got == "NEW TAKE", got)
        t("  then his clipboard is back, both kinds", end == .read && whole(pb), "\(end) \(pb.string(forType: .string) ?? "nil")")
        if ms == 50 { t("  a quick app costs no more time than before", took < 1.2, "\(took) s") }
        pb.releaseGlobally()
    }
    do {
        let pb = board()
        let end = Lent.lend("NEW TAKE", on: pb, limit: 1) { true }
        t("nobody reads: the take stays on the clipboard, never the old text", end == .neverRead && pb.string(forType: .string) == "NEW TAKE", "\(end) \(pb.string(forType: .string) ?? "nil")")
        let r = Reader(pb, 50)
        _ = Lent.lend("SECOND TAKE", on: pb) { r.key(); return true }
        let got = r.got()
        t("  the next take goes in, then HIS clipboard is back, not the unread take", got == "SECOND TAKE" && whole(pb), "\(got) / \(pb.string(forType: .string) ?? "nil")")
        pb.releaseGlobally()
    }
    do {
        let pb = board()
        let end = Lent.lend("NEW TAKE", on: pb) { pb.clearContents(); pb.setString("HIS COPY", forType: .string); return true }
        t("he copies something meanwhile: his copy stays", end == .hisCopy && pb.string(forType: .string) == "HIS COPY", "\(end) \(pb.string(forType: .string) ?? "nil")")
        pb.releaseGlobally()
    }
    do {
        let pb = board()
        let end = Lent.lend("NEW TAKE", on: pb) { false }
        t("no key was sent: his clipboard is back at once", end == .notSent && whole(pb), "\(end)")
        pb.releaseGlobally()
    }
    do {
        let pb = board(), at = Date()
        let end = Lent.lend("NEW TAKE", on: pb, stop: { true }) { true }
        t("a lock swallowed the key: no waiting for a reader", end == .neverRead && Date().timeIntervalSince(at) < 1.2, "\(end)")
        pb.releaseGlobally()
    }
    print(bad == 0 ? "ok: a take is never typed as an older text" : "\(bad) failed")
    exit(bad == 0 ? 0 : 1)
}
RunLoop.main.run()
