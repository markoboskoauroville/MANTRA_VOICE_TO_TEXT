// Fallback.swift (v120). Marko, 24.12.2026: "make different fallback if api not responding fall back to different api key from another
// api provider instead of being in the loops forever." (It replaces the rule of v14, the same model up to 10 times, for LIVE dictation.)
//   * The model picked gets `limit` seconds, and one quick second try when it fails at once. Then the next model of ANOTHER provider starts.
//   * The one that is late is not thrown away: the first good answer is the take.
//   * Free models with a key only, three providers at most, the Whisper of this Mac last. Every one is asked once; then it stops and says so.
//   * A model of this Mac that he picked never sends the audio out: it falls back to this Mac's Whisper only.
//   * `Stop` (the X of the block, the talk key, Esc) ends it at once. The recording is in History before anything is sent (v81).
// Retranscribe and the file job keep the model he picked (Chain.again, FileJob).
import Foundation

enum Fallback {
    final class Stop {
        private let lock = NSLock()
        private var _pulled = false, _trying = false
        private var pieces: Stop?                // v121: the stop of the pieces sent while he talked: one Stop for the whole take
        var pulled: Bool { lock.lock(); defer { lock.unlock() }; return _pulled }
        /// a model did not answer and the walk goes on: the talk key stops it then
        var trying: Bool {
            get { lock.lock(); defer { lock.unlock() }; return _trying || pieces?.trying == true }
            set { lock.lock(); _trying = newValue; lock.unlock() }
        }
        func pull() { lock.lock(); _pulled = true; let p = pieces; lock.unlock(); p?.pull() }
        func join(_ p: Stop) { lock.lock(); pieces = p; let now = _pulled; lock.unlock(); if now { p.pull() } }
    }

    // MARK: the order (a setting)

    /// measured 24.12.2026 from here, 8 s and 48 s of speech: Groq 1.6 / 3.8 s, Deepgram 2.4 / 3.6, AssemblyAI 11.0 / 3.3, Cloudflare 2.3 / 15.5, Gemini 4.5 / 7.4
    static let standard = ["groq_v3", "deepgram", "assemblyai", "cloudflare", "gemini", "speechmatics", "groq_turbo", "google_chirp", "google_v1"]
    static let places = 3
    static func full(_ stored: [String]) -> [String] {
        var out: [String] = []
        for id in stored + standard where standard.contains(id) && !out.contains(id) { out.append(id) }
        return out
    }
    static var order: [String] {
        get { full(UserDefaults.standard.stringArray(forKey: "fallbackOrder") ?? []) }
        set { UserDefaults.standard.set(full(newValue), forKey: "fallbackOrder") }
    }
    /// `id` at this place; the one that stood there takes the place `id` had
    static func putting(_ id: String, at i: Int, in list: [String]) -> [String] {
        var l = full(list)
        guard l.indices.contains(i), let was = l.firstIndex(of: id) else { return l }
        l.swapAt(i, was); return l
    }

    /// 24.12.2026, on his word: the house's Whisper was retired (its models are on a backup disk). While its mark is there it is not asked.
    static var earsRetired: Bool {
        Ears.current == .server && FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.voice/ears.retired")
    }

    static func family(_ s: EngineSpec) -> String { s.ring == .chirp || s.ring == .google ? "google" : s.ring == .geminiFree ? "gemini" : s.ring?.rawValue ?? "this Mac" }

    /// the picked one, then one model of each other provider, then this Mac
    static func walk(_ picked: String, order: [String], canUse: (EngineSpec) -> Bool) -> [String] {
        guard let p = Catalog.byId(picked) else { return [picked] }
        var out = [picked], seen: Set<String> = [family(p)]
        if !p.local {
            for id in order where out.count <= places {
                guard let s = Catalog.byId(id), !s.local, !s.paid, !seen.contains(family(s)), canUse(s) else { continue }
                seen.insert(family(s)); out.append(id)
            }
        }
        if picked != "whisper", let w = Catalog.byId("whisper"), canUse(w) { out.append("whisper") }
        return out
    }

    // MARK: the walk

    /// longer than an ordinary answer (Chirp.late asks a second time on another connection before it); this Mac may have to load its model
    static func limit(_ id: String, _ seconds: Double) -> Double { Catalog.byId(id)?.local == true ? 20 + 0.5 * seconds : 4 + 0.15 * seconds }
    static let none = "no model answered"

    private final class Answers {
        let c = NSCondition()
        var got: [(id: String, r: Result<String, EngineError>)] = []
    }

    /// blocks until a model answered, every one failed, or it was stopped; `once` runs off this thread
    static func run(_ ids: [String], limit: (String) -> Double, stop: Stop?, said: (String) -> Void,
                    once: @escaping (String) -> Result<String, EngineError>) -> (id: String, result: Result<String, EngineError>) {
        let a = Answers()
        func name(_ id: String) -> String { Catalog.byId(id)?.short ?? id }
        defer { stop?.trying = false }
        for (n, id) in ids.enumerated() {
            DispatchQueue.global(qos: .userInitiated).async {
                let t0 = Date()
                var r = once(id)
                if n == 0, case .failure(let e) = r, Chain.isNetwork(e.message), Date().timeIntervalSince(t0) < 1, stop?.pulled != true {
                    Thread.sleep(forTimeInterval: 0.3)
                    r = once(id)
                }
                a.c.lock(); a.got.append((id, r)); a.c.broadcast(); a.c.unlock()
            }
            let until = Date().addingTimeInterval(limit(id)), last = n == ids.count - 1
            var why = "no answer"
            a.c.lock()
            while true {
                if stop?.pulled == true { a.c.unlock(); return (id, .failure(EngineError("stopped"))) }
                if let g = a.got.first(where: { if case .success = $0.r { return true }; return false }) { a.c.unlock(); return (g.id, g.r) }
                if let f = a.got.first(where: { $0.id == id }), case .failure(let e) = f.r {
                    why = Chain.isNetwork(e.message) ? "no connection" : "refused"
                    if !last || a.got.count == ids.count { break }
                }
                if Date() >= until { break }
                a.c.wait(until: min(until, Date().addingTimeInterval(0.1)))          // Stop is looked at ten times a second
            }
            a.c.unlock()
            if !last {
                stop?.trying = true
                said("\(name(id)) \(why), now \(name(ids[n + 1]))")
            }
        }
        return (ids.last ?? "", .failure(EngineError("\(none) (\(ids.map(name).joined(separator: ", "))): the recording is in History")))
    }

    // MARK: --selftest
    static func selfTests() -> [(String, Bool)] {
        final class Fake {
            private let lock = NSLock(); private var n: [String: Int] = [:]
            func count(_ id: String) -> Int { lock.lock(); defer { lock.unlock() }; return n[id] ?? 0 }
            func hit(_ id: String) { lock.lock(); n[id, default: 0] += 1; lock.unlock() }
        }
        func go(_ ids: [String], limit: Double = 0.3, stopAfter: Double? = nil, _ f: @escaping (String) -> Result<String, EngineError>)
            -> (id: String, text: String?, why: String, secs: Double, said: [String], fake: Fake) {
            let fake = Fake(), stop = Stop(), t0 = Date()
            var said: [String] = []
            if let s = stopAfter { DispatchQueue.global().asyncAfter(deadline: .now() + s) { stop.pull() } }
            let o = run(ids, limit: { _ in limit }, stop: stop, said: { said.append($0) }) { id in fake.hit(id); return f(id) }
            let secs = Date().timeIntervalSince(t0)
            switch o.result { case .success(let t): return (o.id, t, "", secs, said, fake); case .failure(let e): return (o.id, nil, e.message, secs, said, fake) }
        }
        let gone = EngineError("Google service account: all 1 keys unavailable, last: The request timed out."), ids = ["google_chirp", "groq_v3", "deepgram"]
        func hang() -> Result<String, EngineError> { Thread.sleep(forTimeInterval: 2); return .failure(gone) }
        var out: [(String, Bool)] = []
        let dead = go(ids) { $0 == "google_chirp" ? hang() : .success("words of " + $0) }
        out.append(("a model that never answers: the text comes from the next provider in \(String(format: "%.2f", dead.secs)) s, the dead one asked once",
                    dead.text == "words of groq_v3" && dead.id == "groq_v3" && dead.secs < 1 && dead.fake.count("google_chirp") == 1 && dead.said == ["Chirp 3 no answer, now Groq"]))
        let fast = go(ids, limit: 5) { $0 == "google_chirp" ? .failure(EngineError("could not connect")) : .success("ok") }
        out.append(("a connection refused at once: one second try, then the next provider", fast.id == "groq_v3" && fast.text == "ok" && fast.fake.count("google_chirp") == 2 && fast.secs < 1 && fast.said == ["Chirp 3 no connection, now Groq"]))
        let no = go(ids, limit: 5) { _ in .failure(EngineError("offline")) }
        out.append(("no model answers: said once, each asked once more at most, no loop", no.text == nil && no.why.hasPrefix(none) && no.secs < 2 && no.fake.count("google_chirp") == 2 && no.fake.count("groq_v3") == 1 && no.fake.count("deepgram") == 1))
        let stopped = go(["google_chirp"], limit: 30, stopAfter: 0.2) { _ in hang() }
        out.append(("Stop with no fallback ends the wait within 1 s (\(String(format: "%.2f", stopped.secs)) s)", stopped.text == nil && stopped.why == "stopped" && stopped.secs < 1.2))
        let late = go(ids, limit: 0.3) { id in if id == "google_chirp" { Thread.sleep(forTimeInterval: 0.6); return .success("late") }; return hang() }
        out.append(("a late answer of the first model still counts", late.text == "late" && late.id == "google_chirp" && late.secs < 1.2))
        let whole = Stop(), piece = Stop()
        whole.join(piece); piece.trying = true
        let seen = whole.trying
        whole.pull()
        out.append(("a piece sent while he talked: its fallback is seen by the take, and Stop reaches it", seen && piece.pulled))
        let all: (EngineSpec) -> Bool = { _ in true }
        out.append(("the order: one model of each other provider, free ones, this Mac last", walk("google_chirp", order: full([]), canUse: all) == ["google_chirp", "groq_v3", "deepgram", "assemblyai", "whisper"]
            && walk("groq_turbo", order: full([]), canUse: { $0.id != "deepgram" }) == ["groq_turbo", "assemblyai", "cloudflare", "gemini", "whisper"]))
        out.append(("a model of this Mac never sends the audio out", walk("parakeet", order: full([]), canUse: all) == ["parakeet", "whisper"] && walk("whisper", order: full([]), canUse: all) == ["whisper"]))
        out.append(("his order goes first, a place taken twice is swapped, a paid one never enters", full(["gemini", "soniox"]).prefix(2) == ["gemini", "groq_v3"]
            && putting("gemini", at: 0, in: []).prefix(5) == ["gemini", "deepgram", "assemblyai", "cloudflare", "groq_v3"]))
        out.append(("the limit: 4.8 s for a sentence of 5 s", abs(limit("google_chirp", 5) - 4.75) < 0.01))
        return out
    }
}
