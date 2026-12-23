// EnglishRoad.swift (v104, 23.12.2026). Marko: "upgrade vox to use mcp of wisper until free credit get exhausted and then swith to
// chirp keeping log of wehen whisper credit comes avalebale again and then autoswitch for eng to wisper". Wispr's MCP takes no sound
// (VW1's probe), so: Vox conducts, Wispr types. The English key presses Wispr Flow's own Control+Command (v106; v104 used its links), start and stop,
// and Vox does not record. Wispr's microphone stays off, or its free words of the week are used up: Vox records that take itself, with the engine
// chosen for English (Chirp 3), and at the end of Chirp's free minutes with the next FREE engine of the English order, never a paid one.
// The links are not in Wispr's help: an update of Wispr can break them; then every take falls to Vox's own engine, nothing is lost.
// Croatian and AUTO never go to Wispr; Chirp's stop counts for them too. Every switch is one line in ~/Library/Logs/vox-english-road.log (and in the app's log).
import AppKit
import CoreAudio

// MARK: the decision (pure: tested by --selftest with a fed microphone and a fed clock)

struct EnglishRoad: Codable, Equatable {
    /// why Wispr is not used now, until when, and the words of the week at that moment
    var away: Date?
    var why = ""
    var credit = false
    /// the count was still old when the week turned: it says nothing until it falls below the limit
    var ignoreWords = false

    enum Way: Equatable { case wispr, vox(String) }

    static let hardLimit = 5_000, bonusLimit = 10_000            // Wispr's code: 2,000 + 8,000 while the starting bonus lasts
    static let suspectLimit = 4_500                              // the hard limit in his account's experiment flag: which one counts is not known
    static let shortRest: TimeInterval = 15 * 60, retryRest: TimeInterval = 3600
    static func limit(bonusEnds: Date?, now: Date) -> Int { (bonusEnds ?? .distantPast) > now ? bonusLimit : hardLimit }

    /// Wispr's text: "Dictation resets Sunday, 12 a.m. PT". Not measured, so after it Wispr is only TRIED again.
    static func nextReset(_ now: Date) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0, weekday: 1), matchingPolicy: .nextTime) ?? now.addingTimeInterval(7 * 86400)
    }

    /// asked at each English key press; a line comes back when something switched
    mutating func choose(words: Int?, bonusEnds: Date?, now: Date) -> (Way, String?) {
        let limit = EnglishRoad.limit(bonusEnds: bonusEnds, now: now)
        if let w = words, w < limit { ignoreWords = false }
        if let a = away { return a > now ? (.vox(why), nil) : (.wispr, nil) }         // the time is over: a try; `opened` says how it went
        if let w = words, w >= limit, !ignoreWords {
            return (.vox("its free words are used up"), leave("its free words are used up (\(w) of \(limit) this week)", until: EnglishRoad.nextReset(now), credit: true, now: now))
        }
        return (.wispr, nil)
    }

    /// the microphone of Wispr went on
    mutating func opened(words: Int?, bonusEnds: Date?, now: Date) -> String? {
        guard away != nil else { return nil }
        let was = why
        ignoreWords = (words ?? 0) >= EnglishRoad.limit(bonusEnds: bonusEnds, now: now)
        away = nil; why = ""; credit = false
        return "English back to Wispr Flow (it was away: \(was)); words this week by its own count: \(words.map(String.init) ?? "not readable")"
    }

    /// the microphone of Wispr stayed off after the start link
    mutating func stayedOff(words: Int?, bonusEnds: Date?, now: Date) -> String {
        let near = (words ?? 0) >= ((bonusEnds ?? .distantPast) > now ? EnglishRoad.bonusLimit : EnglishRoad.suspectLimit)
        if credit { return leave(why, until: now.addingTimeInterval(EnglishRoad.retryRest), credit: true, now: now, tried: true) }
        if near && !ignoreWords {
            return leave("its microphone stayed off with \(words ?? 0) words this week: the free words look used up", until: EnglishRoad.nextReset(now), credit: true, now: now)
        }
        return leave("its microphone stayed off", until: now.addingTimeInterval(EnglishRoad.shortRest), credit: false, now: now)
    }

    private mutating func leave(_ reason: String, until: Date, credit c: Bool, now: Date, tried: Bool = false) -> String {
        away = until; why = reason; credit = c
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE d.M.yyyy HH:mm"
        return (tried ? "Wispr Flow tried again, still off" : "English away from Wispr Flow") + ": \(reason). "
            + (c && !tried ? "Expected back \(f.string(from: until)) (Wispr's text: Sunday 0:00 Pacific; not measured), tried again then"
                           : "Tried again after \(f.string(from: until))")
    }

    // Chirp's free minutes: Google may bill after them, so every language stops at 58 of the 60 (one counter)
    static let margin = 120.0
    static func engine(_ picked: String, lang: String, seconds: Double, canAfford: (EngineSpec, Double) -> Bool, available: (EngineSpec) -> Bool) -> String {
        guard picked == "google_chirp", let c = Catalog.byId(picked), !canAfford(c, seconds + margin) || !available(c) else { return picked }
        return Catalog.order(lang).first { id in
            guard id != picked, let s = Catalog.byId(id), !s.paid else { return false }
            return available(s) && canAfford(s, seconds)
        } ?? "whisper"
    }
    /// the engine a take of Vox's own really uses
    static func engine(_ picked: String, lang: String, seconds: Double = 0) -> String {
        engine(picked, lang: lang, seconds: seconds, canAfford: { Quota.canAfford($0, seconds: $1) }, available: Catalog.available)
    }

    static func selfTests() -> [(String, Bool)] {
        let now = Date(timeIntervalSince1970: 1_798_300_000), day = 86400.0                     // 26.12.2026, the bonus is over
        var out: [(String, Bool)] = []
        var r = EnglishRoad()
        let first = r.choose(words: 1200, bonusEnds: nil, now: now)
        out.append(("words left: Wispr, no log line", first.0 == .wispr && first.1 == nil))
        let off = r.stayedOff(words: 1200, bonusEnds: nil, now: now)
        var way = r.choose(words: 1200, bonusEnds: nil, now: now.addingTimeInterval(60)).0
        out.append(("the microphone stays off: Vox takes over, one log line, Wispr tried again after a short rest",
                    way != .wispr && off.contains("microphone stayed off") && r.choose(words: 1200, bonusEnds: nil, now: now.addingTimeInterval(16 * 60)).0 == .wispr))
        r = EnglishRoad()
        let used = r.choose(words: 5000, bonusEnds: nil, now: now), again = r.choose(words: 5000, bonusEnds: nil, now: now.addingTimeInterval(60))
        out.append(("used up: Vox, one line with the expected date, no second line", used.0 != .wispr && (used.1 ?? "").contains("Expected back") && again.0 != .wispr && again.1 == nil))
        let back = EnglishRoad.nextReset(now)
        way = r.choose(words: 5000, bonusEnds: nil, now: back.addingTimeInterval(60)).0
        let line = r.opened(words: 5000, bonusEnds: nil, now: back.addingTimeInterval(61))
        out.append(("the clock past the return: back to Wispr by itself, with a log line, an old count does not send it away again",
                    way == .wispr && (line ?? "").contains("back to Wispr") && r.choose(words: 5000, bonusEnds: nil, now: back.addingTimeInterval(90)).0 == .wispr))
        _ = r.choose(words: 10, bonusEnds: nil, now: back.addingTimeInterval(100))
        out.append(("the next week's limit counts again", r.choose(words: 5000, bonusEnds: nil, now: back.addingTimeInterval(5 * day)).0 != .wispr))
        r = EnglishRoad(); _ = r.choose(words: 5000, bonusEnds: nil, now: now); _ = r.stayedOff(words: 5000, bonusEnds: nil, now: back.addingTimeInterval(1))
        out.append(("still off at the expected return: tried again an hour later, not a week", r.credit && r.away == back.addingTimeInterval(3601)))
        r = EnglishRoad()
        out.append(("the bonus: 6,000 words are fine while it lasts", r.choose(words: 6000, bonusEnds: now.addingTimeInterval(day), now: now).0 == .wispr))
        out.append(("the return is Sunday 27.12.2026 09:00 in Zagreb", back == Date(timeIntervalSince1970: 1_798_358_400)))
        let all: (EngineSpec) -> Bool = { _ in true }
        out.append(("Chirp with free minutes left stays", engine("google_chirp", lang: "en", seconds: 20, canAfford: { _, _ in true }, available: all) == "google_chirp"))
        let stop = engine("google_chirp", lang: "en", seconds: 20, canAfford: { s, _ in s.id != "google_chirp" && s.id != "assemblyai" }, available: all)
        out.append(("Chirp's free minutes used up: the next free engine of the English order", stop == "parakeet"))
        let last = engine("google_chirp", lang: "en", seconds: 20, canAfford: { s, _ in s.paid }, available: all)
        out.append(("never a paid engine", last == "whisper"))
        let hr = ["hr", "auto"].map { engine("google_chirp", lang: $0, seconds: 20, canAfford: { s, _ in s.id != "google_chirp" }, available: { $0.id != "assemblyai" }) }
        out.append(("Croatian and AUTO stop at the same minutes, their own order, never a paid one", hr == ["groq_v3", "groq_v3"]))
        out.append(("Chirp: a request past the limit is not sent and not counted", !Quota.reserveChirp(5, limit: -1)))
        out.append(("an engine he picked himself is not changed", engine("soniox", lang: "en", seconds: 20, canAfford: { _, _ in false }, available: all) == "soniox"))
        out.append(("the together line is added once and taken away, his other lines stay",
                    Wispr.list("# x\na.b A", together: true) == "# x\na.b A\n\(Wispr.pairLine)\n" && Wispr.list("# x\na.b A\n\(Wispr.pairLine)\n", together: true) == "# x\na.b A\n\(Wispr.pairLine)\n"
                        && Wispr.list("# x\na.b A\n\(Wispr.pairLine)\n", together: false) == "# x\na.b A\n"))
        return out
    }
}

// MARK: v106, the English key in front of Wispr (Marko, 23.12.2026: "F1 starts, but F1 doesn't finish")
// Measured with his finger: a real F1 always reaches the head of the session's taps (key 122, Fn flag), but not always the Carbon
// hot key behind them; Wispr's filter stands in between. So while Wispr is the English engine a filter of ours at the HEAD takes
// the key itself. The hot key stays registered: whatever the tap does not take (no permission, resting, a password box) still
// comes that way, and never twice, because a taken key goes no further.

enum EnglishKey {
    static let chord: [(key: CGKeyCode, down: Bool, flags: CGEventFlags)] = [     // Wispr's own shortcut "55+59": press to start, press to stop
        (55, true, .maskCommand), (59, true, [.maskCommand, .maskControl]), (59, false, .maskCommand), (55, false, [])]

    enum Take: Equatable { case pass, swallow, fire }
    struct Held {
        var code: Int64 = -1, down = false
        /// Fn may be set (a real F key carries it); with Ctrl, Option, Shift or Cmd the key belongs to somebody else
        mutating func take(_ c: Int64, down d: Bool, rep: Bool, flags: CGEventFlags) -> Take {
            guard c == code else { return .pass }
            if !d { defer { down = false }; return down ? .swallow : .pass }
            if rep { return down ? .swallow : .pass }
            guard flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { return .pass }
            down = true
            return .fire
        }
    }
    /// which of the talk keys this is, and what happens to it
    static func take(_ all: inout [Held], _ c: Int64, down: Bool, rep: Bool, flags: CGEventFlags) -> (Int, Take) {
        guard let i = all.firstIndex(where: { $0.code == c }) else { return (-1, .pass) }
        return (i, all[i].take(c, down: down, rep: rep, flags: flags))
    }
    /// is another program's key filter ahead of ours? `taps`: owner and tap kind in the order the events meet them
    static func behind(_ taps: [(pid: pid_t, filter: Bool)], me: pid_t, others: Set<pid_t>) -> Bool {
        guard let mine = taps.firstIndex(where: { $0.pid == me && $0.filter }) else { return false }
        return taps[..<mine].contains { $0.filter && others.contains($0.pid) }
    }

    private static let lock = NSLock()
    private static var held: [Held] = [], actions: [() -> Void] = [], want: [Int64] = []      // VG2b: F1 and F2, in one order
    private static let tap = TapGuard("vox talk key", types: [.keyDown, .keyUp], log: { t in DispatchQueue.main.async { appendLog(t) } },
                                      onGap: { lock.lock(); for i in held.indices { held[i].down = false }; lock.unlock() }) { type, e in
        let code = e.getIntegerValueField(.keyboardEventKeycode), rep = e.getIntegerValueField(.keyboardEventAutorepeat) != 0
        lock.lock()
        let (i, t) = take(&held, code, down: type == .keyDown, rep: rep, flags: e.flags)
        lock.unlock()
        if t == .fire { DispatchQueue.main.async { if actions.indices.contains(i) { actions[i]() } } }
        return t != .pass
    }

    /// main thread, when the keys are bound: which keys, and what each does
    static func arm(_ keys: [(code: UInt32, fire: () -> Void)]) { actions = keys.map(\.fire); want = keys.map { Int64($0.code) }; settle() }
    static func disarm() { arm([]) }
    /// on only while Wispr is the English engine; made again when Wispr's filter came in front of it. Main thread.
    static func settle() {
        let on = !want.isEmpty && Wispr.wanted, codes = on ? want : []
        lock.lock(); if held.map(\.code) != codes { held = codes.map { Held(code: $0) } }; lock.unlock()
        guard on else { tap.stop(); return }
        if tap.made, tap.running, behindWispr() { appendLog("talk key: Wispr's filter came first, ours made again in front"); tap.stop() }
        if !tap.start() { appendLog("talk key: macOS gave no tap (Accessibility), the hot key alone") }
    }
    private static func behindWispr() -> Bool {
        var n: UInt32 = 0
        guard CGGetEventTapList(0, nil, &n) == .success, n > 0 else { return false }
        var l = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n) + 8)
        guard CGGetEventTapList(UInt32(l.count), &l, &n) == .success else { return false }
        let keys = l.prefix(Int(n)).filter { $0.enabled && $0.eventsOfInterest & (1 << CGEventMask(CGEventType.keyDown.rawValue)) != 0 }
        let wispr = Set(keys.map(\.tappingProcess).filter { Wispr.owns($0) })
        // our own other filter (Option+Space) is made earlier or later: only the first of ours counts
        return behind(keys.map { ($0.tappingProcess, $0.options == .defaultTap) }, me: getpid(), others: wispr)
    }

    static func send() {
        let src = CGEventSource(stateID: .hidSystemState)
        for k in chord {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: k.key, keyDown: k.down) else { continue }
            e.flags = k.flags
            e.setIntegerValueField(.eventSourceUserData, value: TypingSuggest.mark)
            e.post(tap: .cghidEventTap)
            usleep(12_000)
        }
    }

    static func selfTests() -> [(String, Bool)] {
        var h = Held(code: 122)
        let real = h.take(122, down: true, rep: false, flags: .maskSecondaryFn), again = h.take(122, down: true, rep: true, flags: .maskSecondaryFn)
        let up = h.take(122, down: false, rep: false, flags: .maskSecondaryFn)
        let second = h.take(122, down: true, rep: false, flags: .maskSecondaryFn)
        var o = Held(code: 122)
        let night = o.take(122, down: true, rep: false, flags: [.maskSecondaryFn, .maskCommand, .maskControl, .maskAlternate]), nightUp = o.take(122, down: false, rep: false, flags: [])
        var off = Held()
        var both = [Held(code: 122), Held(code: 120)]
        let f1 = take(&both, 122, down: true, rep: false, flags: .maskSecondaryFn), f2 = take(&both, 120, down: true, rep: false, flags: .maskSecondaryFn)
        let other = take(&both, 99, down: true, rep: false, flags: .maskSecondaryFn)
        let pair = f1.0 == 0 && f1.1 == .fire && f2.0 == 1 && f2.1 == .fire && other.1 == .pass
        return [
            ("F1 and F2 are both taken ahead of Wispr, each does its own work, F3 passes", pair),
            ("F2 during Wispr's take goes on to Vox, F1 only ends it", !Wispr.keyIsSpent(english: false) && Wispr.keyIsSpent(english: true)),
            ("a real F1 (Fn flag) is taken, held down it fires once, its release goes nowhere", real == .fire && again == .swallow && up == .swallow),
            ("the second F1 fires again", second == .fire),
            ("Ctrl+Option+Cmd+F1 and the other keys pass", night == .pass && nightUp == .pass && o.take(120, down: true, rep: false, flags: .maskSecondaryFn) == .pass),
            ("Wispr not the English engine: every key passes", off.take(122, down: true, rep: false, flags: .maskSecondaryFn) == .pass),
            ("the chord is Command and Control, nothing stays down", chord.map(\.key) == [55, 59, 59, 55] && chord.map(\.down) == [true, true, false, false] && chord.last!.flags == []),
            ("Wispr's filter ahead of ours is seen, behind ours is fine, a listener does not count",
             behind([(7, true), (1, true)], me: 1, others: [7]) && !behind([(1, true), (7, true)], me: 1, others: [7]) && !behind([(7, false), (1, true)], me: 1, others: [7])),
        ]
    }
}

// MARK: Wispr Flow itself (main thread)

enum Wispr {
    static let bundle = "com.electron.wispr-flow"
    static let micWait = 1.5                                      // measured 23.12.2026: on 0.57 to 0.64 s after the start link (3 times)
    enum Phase { case idle, starting, talking }
    static private(set) var phase = Phase.idle
    private static var token = 0, timer: Timer?

    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "wisprEnglish") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "wisprEnglish")
            note("Wispr Flow for English switched \(newValue ? "on" : "off")")
            if newValue { road = EnglishRoad() }
            settle()
        }
    }
    static var road: EnglishRoad {
        get { UserDefaults.standard.data(forKey: "englishRoad").flatMap { try? JSONDecoder().decode(EnglishRoad.self, from: $0) } ?? EnglishRoad() }
        set { if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "englishRoad") } }
    }
    static var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) }
    static var app: NSRunningApplication? { NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundle && !$0.isTerminated } }

    /// the two numbers of Wispr's own settings file; read only, nothing else of it is kept or logged (it holds account data)
    static func facts() -> (words: Int?, bonusEnds: Date?) {
        let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wispr Flow/config.json")
        let prefs = json(try? Data(contentsOf: f))["prefs"] as? [String: Any]
        let stats = (prefs?["cache"] as? [String: Any])?["statistics"] as? [String: Any]
        let ends = ((prefs?["user"] as? [String: Any])?["bonusEndsAt"] as? NSNumber)?.doubleValue
        return ((stats?["wordsThisWeek"] as? NSNumber)?.intValue, ends.map { Date(timeIntervalSince1970: $0) })
    }

    // MARK: is it Wispr that listens (CoreAudio's list of programs, not "somebody has the microphone")

    private static func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ max: Int) -> [UInt32] {
        var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var out = [UInt32](repeating: 0, count: max), size = UInt32(max * 4)
        guard AudioObjectGetPropertyData(o, &a, 0, nil, &size, &out) == noErr else { return [] }
        return Array(out.prefix(Int(size) / 4))
    }
    static func owns(_ pid: pid_t) -> Bool {
        guard let home = url?.path else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &path, 4096) > 0 && String(cString: path).hasPrefix(home + "/")
    }
    static func micOn() -> Bool {
        return ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, 1024).contains { p in
            guard ids(p, kAudioProcessPropertyIsRunningInput, 1).first == 1, let pid = ids(p, kAudioProcessPropertyPID, 1).first else { return false }
            return owns(Int32(bitPattern: pid))
        }
    }

    // MARK: the English key

    private static func link(_ what: String) {
        guard let u = URL(string: "wispr-flow://\(what)-hands-free"), let app = url else { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.addsToRecentItems = false
        NSWorkspace.shared.open([u], withApplicationAt: app, configuration: c) { _, e in if let e { appendLog("wispr: the \(what) link: \(e.localizedDescription)") } }
    }

    /// v106: Wispr's own Control+Command starts AND stops, so it is sent only when the microphone says which of the two it will be.
    /// The stop link stays for the cases where only a stop may happen (a late start, a chord Wispr did not take).
    private static func chord() { EnglishKey.send() }

    /// VG2b (Marko, 23.12.2026, chose "F2 starts Croatian"): a key pressed during Wispr's take has ended it; F1 did its work with that,
    /// F2 goes on to Vox and starts a Croatian take at once. What was said before F2 stays as Wispr types it.
    static func keyIsSpent(english: Bool) -> Bool { english }

    /// true: this press was Wispr's (start or stop); false: Vox handles it as always. `fallback` = Vox records after all.
    static func press(english: Bool, fallback: @escaping () -> Void) -> Bool {
        if phase != .idle { stop(); return keyIsSpent(english: english) }      // any of the two keys ends Wispr's take
        guard english, on, url != nil else { return false }
        if app != nil, micOn() { appendLog("wispr: stopped (it was started by its own shortcut)"); chord(); token += 1; late(token); return true }
        let f = facts()
        var r = road
        let (way, line) = r.choose(words: f.words, bonusEnds: f.bonusEnds, now: Date())
        road = r
        if let line { note(line); settle() }
        guard way == .wispr else { return false }
        guard app != nil else { appendLog("wispr: not running, opened for the next take"); settle(); return false }
        phase = .starting; token += 1
        let mine = token, t0 = Date()
        chord()
        stripe.say("Wispr Flow…", Ink.amber)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
            guard mine == token, phase == .starting else { t.invalidate(); return }
            let secs = Date().timeIntervalSince(t0)
            if micOn() {
                t.invalidate(); phase = .talking
                appendLog(String(format: "wispr: listening after %.2f s", secs))
                var r = road; if let l = r.opened(words: f.words, bonusEnds: f.bonusEnds, now: Date()) { note(l) }; road = r
                stripe.say("● Wispr Flow writes this one", Ink.red)
                watch(mine); EnglishKey.settle()
            } else if secs > micWait {
                t.invalidate(); phase = .idle
                link("stop")                                      // a late start must not type beside Vox
                var r = road; note(r.stayedOff(words: f.words, bonusEnds: f.bonusEnds, now: Date())); road = r
                late(mine)
                settle(); fallback()
            }
        }
        return true
    }

    /// Wispr's microphone went on after Vox had already taken the dictation over: closed again, never two programs typing
    private static func late(_ mine: Int) {          // (a stop takes 0.5 to 0.7 s, so the first look is after that)
        for s in [1.2, 2, 3, 5] { DispatchQueue.main.asyncAfter(deadline: .now() + s) { if mine == token, phase == .idle, micOn() { appendLog("wispr: its microphone is still on, stopped by its link"); link("stop") } } }
    }
    /// it can end by itself (its Esc, its own time limit): the next press then starts a new one
    private static func watch(_ mine: Int) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { t in
            guard mine == token, phase == .talking else { t.invalidate(); return }
            if !micOn() { t.invalidate(); phase = .idle; appendLog("wispr: ended by itself"); stripe.ready() }
        }
    }
    static func stop() {
        guard phase != .idle else { return }
        timer?.invalidate(); phase = .idle; token += 1
        let on = micOn()
        appendLog("wispr: stop, by " + (on ? "Control+Command" : "its link (the microphone is not on yet)"))
        if on { chord() } else { link("stop") }                   // the chord would start it when it is not listening
        late(token)
        stripe.say("Wispr Flow is writing it down", Ink.green); stripe.settleIdle()
    }

    // MARK: living beside Vox: Coordinator's one-of-three list

    static let pairLine = "together com.mantra.voicetotext com.electron.wispr-flow"
    static func list(_ text: String, together: Bool) -> String {
        var l = text.components(separatedBy: "\n").filter { !$0.hasPrefix("together ") }
        while l.last == "" { l.removeLast() }
        return (l + (together ? [pairLine] : [])).joined(separator: "\n") + "\n"
    }
    /// Wispr belongs beside Vox while it is the English engine; not while its free words are used up
    static var wanted: Bool { on && url != nil && !(road.credit && (road.away ?? .distantPast) > Date()) }

    /// the list line and Wispr running or not, as `wanted` says. Wispr goes BEFORE the line goes: else the rule would quit Vox (older).
    static func settle() {
        defer { EnglishKey.settle() }
        let file = URL(fileURLWithPath: NSHomeDirectory() + "/.mantra/dictation-apps.txt")
        func write(_ on: Bool) {
            guard let t = try? String(contentsOf: file, encoding: .utf8) else { return }     // no list = no rule on this Mac
            let n = list(t, together: on)
            if n != t { try? n.write(to: file, atomically: true, encoding: .utf8) }
        }
        guard wanted else {
            guard let a = app else { write(false); return }
            guard phase == .idle else { return }                  // never in the middle of a take; the minute's look comes back
            appendLog("wispr: closed, English is Vox's own now"); a.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if !wanted { if let b = app { b.forceTerminate() }; write(false) } }
            return
        }
        write(true)
        guard app == nil, let u = url else { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.hides = true; c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: u, configuration: c) { _, e in appendLog("wispr: opened beside Vox" + (e.map { ": " + $0.localizedDescription } ?? "")) }
    }
    /// at launch, then once a minute (the day the words come back Wispr is opened again by itself)
    static func start() {
        guard !Exclusive.quitting else { return }
        settle()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in if !Exclusive.quitting { if wanted != (app != nil) { settle() } else { EnglishKey.settle() } } }
        // a Wispr that starts makes its key filter a little later, in front of ours
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == bundle else { return }
            for s in [3.0, 8, 15] { DispatchQueue.main.asyncAfter(deadline: .now() + s) { if !Exclusive.quitting { EnglishKey.settle() } } }
        }
    }

    // MARK: said on the Engines page and in the log

    static func state() -> [String: Any] {
        let f = facts(), r = road, own = Slot.engine("en"), real = EnglishRoad.engine(own, lang: "en")
        let name = Catalog.byId(real)?.short ?? real
        let away = (r.away ?? .distantPast) > Date()
        var why: String
        if !on { why = "Wispr Flow is switched off here." }
        else if url == nil { why = "Wispr Flow is not on this Mac." }
        else if away {
            let d = DateFormatter(); d.locale = Locale(identifier: "en_GB"); d.dateFormat = "EEE d.M. HH:mm"
            why = "Wispr Flow is away: \(r.why). Tried again after \(d.string(from: r.away!))."
        } else {
            why = "Its free words are not used up" + (f.words.map { ": \(Catalog.thousands($0)) of \(Catalog.thousands(EnglishRoad.limit(bonusEnds: f.bonusEnds, now: Date()))) this week, by its own count" } ?? "") + "."
        }
        let isWispr = on && url != nil && !away
        if !isWispr, real != own { why += " \(Catalog.byId(own)?.short ?? own) has no free minutes left, so \(name) writes." }
        return ["now": isWispr ? "Wispr Flow" : name, "wispr": isWispr, "why": why, "next": name]
    }

    static let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/vox-english-road.log")
    static func note(_ s: String) {
        appendLog("english road: " + s)
        let f = ISO8601DateFormatter(); f.timeZone = .current
        let d = Data("\(f.string(from: Date())) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: logURL) }
    }
}
