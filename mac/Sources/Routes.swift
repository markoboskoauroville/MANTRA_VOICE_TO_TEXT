// v81 THE TWO ROUTES (Marko, 15.12.2026: "test my VOX engine with Frankfurt or without Frankfurt and let me know what is the
// faster way to transcribe"). A cloud engine can be reached through the relay in Frankfurt or direct; it is the same engine and
// the same model either way, so the choice of route never changes what Marko picked.
//   * FIRST goes the route that was faster on the recent takes (Frankfurt until direct proved clearly faster; a margin of a
//     fifth so the lead does not flip back and forth; a lead of direct is tried again from Frankfurt after two hours).
//   * The SECOND starts only when the first is clearly late for a take of that length (twice its usual time), or failed to
//     connect at all. Never both from the start: two uploads make a loaded line slower and spend two keys' free use.
//   * The first answer is the take; the other is thrown away. A plain refusal by the engine through Frankfurt (every key out)
//     is the engine's answer and is not asked again direct (v20).
// RouteStats is the pure part (tested by --selftest).
import Foundation

enum RouteID: String, Codable { case frankfurt, direct
    var other: RouteID { self == .frankfurt ? .direct : .frankfurt }
    var title: String { self == .frankfurt ? "Frankfurt" : "direct" }
}

struct RouteSample: Codable, Equatable { let at: Date; let audio: Double; let secs: Double }

enum RouteStats {
    static let freshFor: TimeInterval = 1800           // a time older than half an hour says nothing about the line now
    static let leadFor: TimeInterval = 7200            // direct leads at most two hours before Frankfurt is tried first again
    static let margin = 0.8
    /// a take of 30 s is expected to take about twice the time of a very short one (the upload grows with the length)
    static func weight(_ audio: Double) -> Double { 1 + max(0, audio) / 30 }

    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    static func fresh(_ xs: [RouteSample], now: Date) -> [RouteSample] { Array(xs.filter { now.timeIntervalSince($0.at) < freshFor }.suffix(12)) }
    /// the route's pace: the median time of its recent takes, each brought to the length of a very short take; needs three
    static func pace(_ xs: [RouteSample], now: Date) -> Double? {
        let f = fresh(xs, now: now)
        return f.count >= 3 ? median(f.map { $0.secs / weight($0.audio) }) : nil
    }
    /// the usual time of this route for a take of this length (one recent take is enough for a guess)
    static func usual(_ xs: [RouteSample], audio: Double, now: Date) -> Double? {
        median(fresh(xs, now: now).map { $0.secs / weight($0.audio) }).map { $0 * weight(audio) }
    }
    /// after how many seconds the first route is "clearly late" and the second starts
    static func lateAfter(usual: Double?, audio: Double) -> Double {
        guard let u = usual else { return min(8, 2.5 + max(0, audio) * 0.03) }
        return min(10, max(1.5, u * 2 + 0.5))
    }
    /// which route goes first
    static func choose(current: RouteID, since: Date, frankfurt: Double?, direct: Double?, now: Date) -> RouteID {
        if current == .direct && now.timeIntervalSince(since) > leadFor { return .frankfurt }
        guard let f = frankfurt, let d = direct else { return current }
        if current == .frankfurt && d < f * margin { return .direct }
        if current == .direct && f < d * margin { return .frankfurt }
        return current
    }

    // MARK: the kept state (the running app only; a command-line test never writes it)
    static var live = false
    private static let lock = NSLock()
    private static var samples: [RouteID: [RouteSample]] = load()
    private static func load() -> [RouteID: [RouteSample]] {
        guard let d = UserDefaults.standard.data(forKey: "routeSamples"), let v = try? JSONDecoder().decode([String: [RouteSample]].self, from: d) else { return [:] }
        var out: [RouteID: [RouteSample]] = [:]
        for (k, xs) in v { if let r = RouteID(rawValue: k) { out[r] = xs } }
        return out
    }
    static func note(_ r: RouteID, audio: Double, secs: Double, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        var xs = samples[r] ?? []
        xs.append(RouteSample(at: now, audio: audio, secs: secs)); if xs.count > 30 { xs.removeFirst(xs.count - 30) }
        samples[r] = xs
        guard live else { return }
        var enc: [String: [RouteSample]] = [:]
        for (k, v) in samples { enc[k.rawValue] = v }
        if let d = try? JSONEncoder().encode(enc) { UserDefaults.standard.set(d, forKey: "routeSamples") }
    }
    static func of(_ r: RouteID) -> [RouteSample] { lock.lock(); defer { lock.unlock() }; return samples[r] ?? [] }

    /// the route that goes first now (kept with the moment it took the lead; a change is one log line)
    static func first(now: Date = Date()) -> RouteID {
        let d = UserDefaults.standard
        if let forced = d.string(forKey: "routeForce").flatMap(RouteID.init(rawValue:)) { return forced }
        let cur = d.string(forKey: "routeFirst").flatMap(RouteID.init(rawValue:)) ?? .frankfurt
        let since = (d.object(forKey: "routeFirstSince") as? Date) ?? now
        let pf = pace(of(.frankfurt), now: now), pd = pace(of(.direct), now: now)
        let next = choose(current: cur, since: since, frankfurt: pf, direct: pd, now: now)
        if next != cur {
            let f = { (x: Double?) in x.map { String(format: "%.1f s", $0) } ?? "no recent time" }
            appendLog("route: \(next.title) goes first now (recent pace: Frankfurt \(f(pf)), direct \(f(pd)))")
            if live { d.set(next.rawValue, forKey: "routeFirst"); d.set(now, forKey: "routeFirstSince") }
        }
        return next
    }
}

enum Routes {
    private final class Race {
        struct Done { let result: Result<String, EngineError>?; let label: String; let secs: Double }
        private let lock = NSLock()
        private var done: [RouteID: Done] = [:]
        let bell = DispatchSemaphore(value: 0)
        func finish(_ r: RouteID, _ d: Done) { lock.lock(); done[r] = d; lock.unlock(); bell.signal() }
        func all() -> [RouteID: Done] { lock.lock(); defer { lock.unlock() }; return done }
    }

    /// one cloud engine, by the faster route, the other as the hedge
    static func run(_ s: EngineSpec, source: URL, wav: Data, lang: String, seconds: Double, note: Hear.Note) -> Result<String, EngineError> {
        let small = Upload.wanted(s) ? Upload.small(source: source, wav: wav, seconds: seconds) : Clip.wav(wav)
        let relayClip = (small.ext == "wav" || Frankfurt.relayVersion >= 5) ? small : Clip.wav(wav)     // an old relay knows only the WAV
        let force = UserDefaults.standard.string(forKey: "routeForce").flatMap(RouteID.init(rawValue:))
        let relayOK = Frankfurt.on && force != .direct && Frankfurt.usable && !(lang == "auto" && Frankfurt.relayVersion < 2)
        let directOK = Catalog.available(s) && force != .frankfurt

        func direct() -> Result<String, EngineError> { Chain.direct(s, source: source, wav: wav, lang: lang, seconds: seconds, clip: small, note: note) }
        guard relayOK else {
            note.route = Frankfurt.on && force != .direct ? "direct (Frankfurt did not answer)" : "direct"
            let t = Date(), r = direct()
            if case .success = r { RouteStats.note(.direct, audio: seconds, secs: Date().timeIntervalSince(t)) }
            return r
        }
        let race = Race()
        func start(_ r: RouteID) {
            DispatchQueue.global(qos: .userInitiated).async {
                let t = Date()
                let done: Race.Done
                switch r {
                case .frankfurt:
                    let o = Frankfurt.job(s, clip: relayClip, seconds: seconds, lang: lang)
                    done = Race.Done(result: o?.result, label: o?.route ?? "Frankfurt", secs: Date().timeIntervalSince(t))
                case .direct:
                    done = Race.Done(result: direct(), label: "direct", secs: Date().timeIntervalSince(t))
                }
                if case .success? = done.result { RouteStats.note(r, audio: seconds, secs: done.secs) }      // the loser's time counts too
                race.finish(r, done)
            }
        }
        let first: RouteID = directOK ? RouteStats.first() : .frankfurt
        let second = first.other
        let test = UserDefaults.standard.double(forKey: "testHedgeAfter")                                  // test: the hedge after N s
        let late = test > 0 ? test : RouteStats.lateAfter(usual: RouteStats.usual(RouteStats.of(first), audio: seconds, now: Date()), audio: seconds)
        var started: [RouteID] = [first], seen: Set<RouteID> = []
        var failed: [RouteID: Result<String, EngineError>] = [:]
        var hedgedLate = false
        start(first)
        let lateAt = Date().addingTimeInterval(late)
        while true {
            if started.count == 1 && directOK {
                if race.bell.wait(timeout: .now() + max(0, lateAt.timeIntervalSinceNow)) == .timedOut {
                    hedgedLate = true
                    appendLog(String(format: "route: %@ is late (over %.1f s for %.0f s of speech), %@ starts too", first.title, late, seconds, second.title))
                    Chain.onStatus?("\(first.title) is late: trying \(second.title) too")
                    start(second); started.append(second)
                    continue
                }
            } else { race.bell.wait() }
            for (r, d) in race.all() where !seen.contains(r) {
                seen.insert(r)
                switch d.result {
                case .success(let text)?:
                    note.route = d.label + (r != first ? (hedgedLate ? " (\(first.title) was late)" : " (\(first.title) did not answer)") : "")
                    return .success(text)
                case .failure(let e)?: failed[r] = .failure(e)
                case nil: failed[r] = .failure(EngineError("Frankfurt: the relay did not answer"))
                }
                // the relay answered with the engine's own refusal: that is the answer (v20), not asked again direct
                if r == .frankfurt, !started.contains(.direct), case .failure(let e)? = d.result, !Chain.isNetwork(e.message) {
                    note.route = d.label
                    return .failure(e)
                }
            }
            if started.count == 1 {
                guard directOK else {                       // no key on this Mac: the relay was the only way
                    note.route = "Frankfurt"
                    return failed[first] ?? .failure(EngineError("Frankfurt: no answer"))
                }
                start(second); started.append(second)       // the first failed to connect before it was late: the other at once
                continue
            }
            if seen.count >= 2 {
                note.route = first == .frankfurt ? "direct (Frankfurt did not answer)" : "Frankfurt (direct did not answer)"
                return failed[.direct] ?? failed[.frankfurt] ?? .failure(EngineError("no answer"))
            }
        }
    }
}
