// v123, A TAKE WAITS WHILE THE MACRO RECORDER HAS THE SCREEN (Marko, 24.12.2026: "I am voice typing, and suddenly Claude takes my
// screen with macro recorder ... my transcription should wait in a queue until this stops and then paste it.").
// Measured on v122 (25.12.2026): under the guard the text reached a web box 0 of 9 times, went into the job's window 4 times, and
// History said "pasted" 7 times when nothing had arrived. Now:
//   1. while a lock stands no box is remembered: the box in front then is the job's, not his (TextTarget.remember)
//   2. his box is taken at the first sight of the lock (glance, on the timers of a running take), and kept until the lock has
//      been gone for `after` seconds
//   3. the text waits (Typer.insert) until the lock is off AND the guard has given his app back, then goes into that box
//   4. a paste whose key fell together with the start of a lock is looked at again, never believed (Writer.insert)
// The lock: the marker file is there from its first moment to its last (Lock.swift engage/off), so a normal take costs one stat();
// only when it is there is 127.0.0.1:8829/status asked (a marker left by a crash, a paused lock, a lock that lets keys through).
import Foundation

enum GuardHold {
    static let marker = NSHomeDirectory() + "/.mantra_macro/lock_held"
    static let after: TimeInterval = 3                 // the lock is gone this long: what is in front now is his again
    static let calm: TimeInterval = 0.9                // free this long without a break: the spotlight's fade (0.4 s) and the give-back are over
    static let most: TimeInterval = 330                // a lock ends after 300 s at the latest: past that the text goes to the note

    private static let mutex = NSLock()
    private static var seenAt = Date.distantPast
    private static var his: TextTarget.Box?

    static var marked: Bool { access(marker, F_OK) == 0 }

    enum Answer: Equatable { case none, late, said(lock: String, paused: Bool, keysPass: Bool, givingBack: Bool) }
    /// does this answer mean his keys do not reach his box now? none = no Macro Recorder (an old marker), late = it is busy
    static func stands(_ a: Answer) -> Bool {
        switch a {
        case .none: return false
        case .late: return true
        case .said(let lock, let paused, let pass, let back): return back || (lock == "on" && !paused && !pass)
        }
    }
    static func ask() -> Answer {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:8829/status")!)
        r.timeoutInterval = 0.5
        let done = DispatchSemaphore(value: 0)
        var out = Answer.late
        URLSession.shared.dataTask(with: r) { d, _, e in
            if let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let lock = j["lock"] as? String {
                out = .said(lock: lock, paused: j["paused"] as? Bool ?? false,
                            keysPass: (j["options"] as? [String: Any])?["keys"] as? String == "pass", givingBack: j["giving_back"] as? Bool ?? false)
            } else if (e as? URLError)?.code == .cannotConnectToHost { out = .none }
            done.signal()
        }.resume()
        return done.wait(timeout: .now() + 0.7) == .success ? out : .late
    }
    static var standing: Bool { marked && stands(ask()) }
    /// v125, right before a key is posted: the marker is written after the key filter starts, the status is answered by the thread
    /// that starts it, so a lock that began is always in the answer (3 to 5 ms). No answer in time counts only with a marker.
    static func blocksKeysNow() -> Bool { blocks(ask(), marked: marked) }
    static func blocks(_ a: Answer, marked: Bool) -> Bool { a == .late ? marked : stands(a) }

    /// a running take looks here many times a second (one stat): at the first sight of a lock his box is written down
    static func glance() {
        guard marked else { return }
        let box = TextTarget.shared.hisBox()
        mutex.lock(); defer { mutex.unlock() }
        if Date().timeIntervalSince(seenAt) > after { his = box }
        seenAt = Date()
    }
    /// a lock stands or stood a moment ago
    static var recent: Bool { mutex.lock(); defer { mutex.unlock() }; return Date().timeIntervalSince(seenAt) <= after }
    static var box: TextTarget.Box? { mutex.lock(); defer { mutex.unlock() }; return his }

    /// off the main thread: true when the Mac is his again, false after `most` seconds
    static func waitUntilFree() -> Bool {
        let start = Date()
        var free = Date()
        while Date().timeIntervalSince(start) < most {
            glance()
            let held = blocksKeysNow()
            if held { free = Date() } else if Date().timeIntervalSince(free) >= calm { return true }
            usleep(100_000)
        }
        return false
    }
    /// did a lock come on around this moment (its marker is written a little after its key filter starts)?
    static func fell(on key: Date) -> Bool {
        guard marked, let at = (try? FileManager.default.attributesOfItem(atPath: marker))?[.modificationDate] as? Date else { return false }
        return overlaps(lockAt: at, key: key) && standing
    }
    static func overlaps(lockAt: Date, key: Date) -> Bool { lockAt.timeIntervalSince(key) < 0.4 }

    static func selfTests() -> [(String, Bool)] {
        let t = Date()
        func said(_ l: String, paused: Bool = false, pass: Bool = false, back: Bool = false) -> Bool { stands(.said(lock: l, paused: paused, keysPass: pass, givingBack: back)) }
        return [("a lock that is on holds the text", said("on")), ("no lock: written at once", !said("off")),
                ("his app is being given back: still held", said("off", back: true)),
                ("he took the Mac over: written", !said("overridden")), ("a paused lock lets his keys through: written", !said("on", paused: true)),
                ("a lock that passes keys: written", !said("on", pass: true)), ("an old marker, no Macro Recorder: written", !stands(.none)),
                ("Macro Recorder does not answer: held", stands(.late)),
                ("no answer and no marker: written", !blocks(.late, marked: false)),
                ("a lock on, its marker not yet written: no key is sent", blocks(.said(lock: "on", paused: false, keysPass: false, givingBack: false), marked: false)),
                ("a paste as the lock comes on is doubted", overlaps(lockAt: t.addingTimeInterval(0.2), key: t)),
                ("a paste well before the lock is believed", !overlaps(lockAt: t.addingTimeInterval(0.5), key: t)),
                ("his box: he moved after the take was looked at", TextTarget.newer(lastAt: t, snapAt: t.addingTimeInterval(-1))),
                ("his box: nothing newer, the take's own", !TextTarget.newer(lastAt: t, snapAt: t.addingTimeInterval(1)))]
    }
}
