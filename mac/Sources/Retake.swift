// v89, RETRANSCRIBE (Marko, 22.12.2026: "I need one section which retranscribe. So if there are noises as before and audio is
// recording in a backup, that means I can use different model to retranscribe, and I can also use a style correction and grammar
// correction on something which is already recorded."): the dashboard's Retranscribe tab.
//
// A take = a History entry whose audio is still kept (one day). Every result is stored at once as a new version of the entry; the
// take's own text changes only by "keep" (Entry.kept); "undo" takes back the last step (a result or a keep), also after a restart
// (Entry.steps). Hearing = Hear.run as for a dictation; grammar and style = Correct.process, the same as "Fix text already written".
// Door: GET /api/takes, /api/take?id=, /api/take/audio?id= (SettingsPage, FileAPI); the actions take_* go through QuickPanel.perform.
// One job at a time. `job`, `line`, `ok`, `rev` are touched on the main thread only.
import AppKit

enum Retake {
    static let againStyle = "transcribed again"

    // MARK: the job (what the page shows in state.live.take)

    struct Job { let id: String; let what: String; let start: Date }
    static var job: Job?
    static var line = "", lineId = "", ok: Bool?, rev = 0

    static func live() -> [String: Any] {
        var o: [String: Any] = ["working": job != nil, "rev": rev, "line": line, "id": job?.id ?? lineId]
        if let j = job { o["what"] = j.what; o["seconds"] = Int(Date().timeIntervalSince(j.start)) }
        if let k = ok { o["ok"] = k }
        return o
    }
    private static func begin(_ id: String, _ what: String) {
        job = Job(id: id, what: what, start: Date()); line = ""; ok = nil; lineId = id
        appendLog("retranscribe \(id): \(what)")
    }
    private static func finish(_ id: String, _ good: Bool, _ text: String) {
        job = nil; line = text; ok = good; lineId = id; rev += 1
        appendLog("retranscribe \(id): \(text)")
        QuickPanel.refreshHistory()
        if stripe.settings?.window.isVisible == true { stripe.settings?.history.reload() }
    }
    private static func store(_ id: String, _ v: Version, _ what: String) {
        let there: Void? = History.change(id) { $0.addResult(v, what: what) }
        finish(id, there != nil, there != nil ? what : "that dictation is no longer in History")
    }

    // MARK: what "transcribe again" starts with (v93)

    // Marko, 22.12.2026: "Transcription engine is a master and it should be selected by default when I go to retranscribe ... I miss
    // the language and then I just switch the language and I use the same model". The engine (its id names the model too) is
    // Slot.engine of the language chosen, only read here; the language is the other one. The dashboard and the old window both ask here.
    static func otherLang(_ was: String, picked: String? = UserDefaults.standard.string(forKey: "retakeLang")) -> String {
        switch was {
        case "en": return "hr"
        case "hr": return "en"
        default: return picked == "en" ? "en" : "hr"           // AUTO: the last one he picked
        }
    }

    // MARK: the actions (nil = done or started; else why not)

    /// "take_again" with "<id> <engine> <en|hr|auto>", "take_undo" with "<id>", "take_test" with a path, the others "<id> <version, from 0>"
    static func perform(_ a: String, _ value: String) -> String? {
        if a == "take_test" { return test(value) }
        let p = value.split(separator: " ").map(String.init)
        guard let id = p.first, let e = History.entry(id) else { return "that dictation is not in History" }
        if job != nil { return "wait, a dictation is still being worked on" }
        if e.versions[0].style == History.pendingStyle { return "that dictation is still being written down" }
        if a == "take_undo" {
            guard let what = History.change(id, { $0.undo() }).flatMap({ $0 }) else { return "nothing to undo" }
            finish(id, true, "undone: " + what)
            return nil
        }
        if a == "take_again" {
            guard p.count == 3 else { return "send <id> <engine> <en|hr|auto>" }
            return again(id, engine: p[1], lang: p[2])
        }
        guard p.count == 2, let n = Int(p[1]), e.versions.indices.contains(n) else { return "no such version" }
        let v = e.versions[n]
        guard !v.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "that version has no text" }
        switch a {
        case "take_grammar": return correct(id, v, .grammar)
        case "take_style": return correct(id, v, .style)
        case "take_copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(v.text, forType: .string)
            finish(id, true, "copied")
        case "take_type":
            if let no = QuickPanel.typeAgain(v.text) { return no }
            finish(id, true, "typed into \(QuickPanel.frontApp ?? "the app you were in")")
        case "take_keep":
            let kept: Bool = History.change(id, { $0.keep(n) }) ?? false
            guard kept else { return "that is already the text of this dictation" }
            finish(id, true, "kept as the text of this dictation")
        default: return "unknown action \(a)"
        }
        return nil
    }

    private static func again(_ id: String, engine: String, lang: String) -> String? {
        guard let s = Catalog.byId(engine) else { return "no such engine" }
        guard Catalog.available(s) else { return "\(s.short) has no key or is not on this Mac" }
        guard HearEngine.langs.contains(lang) else { return "language is en, hr or auto" }
        guard History.hasAudio(id) else { return "that dictation has no audio any more (audio is kept one day)" }
        // Hear keeps the language and the engine of the last take in one place: never beside a dictation
        if stripe.recorder.recording || stripe.busy { return "finish the dictation first" }
        UserDefaults.standard.set(lang, forKey: "retakeLang")
        begin(id, "transcribing again with \(s.short) \(lang.uppercased())")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = hear(HearEngine(id: engine, lang: lang), History.audio(id))
            DispatchQueue.main.async {
                switch r {
                case .failure(let e): finish(id, false, "\(s.short): \(e.message)")
                case .success(let v): store(id, v, "transcribed again with \(v.hear)")
                }
            }
        }
        return nil
    }

    /// the kept audio through one engine, with the same repairs from the dictionaries a take gets; no model touches it here
    static func hear(_ h: HearEngine, _ audio: URL) -> Result<Version, EngineError> {
        switch Hear.run(h, wav: audio) {
        case .failure(let e): return .failure(e)
        case .success(let words):
            guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(EngineError("nothing heard")) }
            var lang = h.lang
            if lang == "auto", let l = Hear.lastLang, ["en", "hr"].contains(l) { lang = l }
            let text = Fix.after(Fix.before(corrected(words), lang: lang), lang: lang).trimmingCharacters(in: .whitespacesAndNewlines)      // Groq begins with a space
            return .success(Version(at: Date(), hear: Hear.used ?? h.title, style: againStyle, lang: h.lang, heard: words, text: text))
        }
    }

    private static func correct(_ id: String, _ v: Version, _ kind: Correct.Kind) -> String? {
        if v.text.count > Correct.limit { return "the text is \(v.text.count) characters, the limit is \(Correct.limit)" }
        begin(id, kind == .grammar ? "correcting the grammar" : "correcting the style")
        DispatchQueue.global(qos: .userInitiated).async {
            let (rep, lang) = Correct.process(v.text, kind)
            for a in rep.attempts { appendLog("retranscribe \(id) (\(kind.rawValue), \(lang)): " + a) }
            DispatchQueue.main.async {
                guard let out = rep.styled, let by = rep.by else { finish(id, false, "not changed: " + (rep.failure ?? "no model answered")); return }
                if Correct.plain(out) == Correct.plain(v.text) { finish(id, true, "nothing to change (\(by))"); return }
                store(id, Version(at: Date(), hear: v.hear, style: "\(kind.rawValue) by \(by)", lang: v.lang, heard: v.text, text: out), "\(kind.done) by \(by)")
            }
        }
        return nil
    }

    /// the debugging door only: a recording from a file becomes a take (its own copy of the audio, the engine chosen now), as if
    /// dictated, but nothing is typed. For tests without a voice.
    private static func test(_ path: String) -> String? {
        if job != nil { return "wait, a dictation is still being worked on" }
        if stripe.recorder.recording || stripe.busy { return "finish the dictation first" }
        let u = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.isReadableFile(atPath: u.path), ["wav", "aiff", "aif", "caf", "flac", "m4a"].contains(u.pathExtension.lowercased()) else { return "no such recording" }
        let h = HearEngine.current
        let k = History.begin(take: u, hear: h.title, lang: h.lang, move: false)
        begin(k.id, "writing down a test recording with \(h.title)")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = hear(h, k.audio)
            DispatchQueue.main.async {
                var v: Version
                switch r {
                case .failure(let e):
                    v = Version(at: Date(), hear: h.title, style: "failed: " + e.message, lang: h.lang, heard: "", text: ""); v.landed = "failed"
                case .success(let g):
                    v = Version(at: g.at, hear: g.hear, style: StyleEngine.off.title, lang: g.lang, heard: g.heard, text: g.text); v.landed = "not typed (test)"
                }
                History.complete(k.id, audio: k.audio, v)
                finish(k.id, !v.text.isEmpty, v.text.isEmpty ? v.style : "test recording written down")
            }
        }
        return nil
    }

    // MARK: how the recording sounds

    /// the room (the quietest tenth) and the voice (the loudest tenth), in dB. His 42 kept takes of 22.12.2026: 23 to 40 dB apart.
    struct Sound {
        let seconds: Double, room: Double, voice: Double
        var noisy: Bool { voice - room < 18 }
    }
    static func measure(_ pcm: [Float]) -> Sound {
        var dbs: [Double] = []
        var i = 0
        while i + 320 <= pcm.count {
            var sum: Float = 0
            for k in i..<(i + 320) { sum += pcm[k] * pcm[k] }
            let db = 10 * log10(Double(sum) / 320 + 1e-12)
            if db > -90 { dbs.append(db) }                       // digital silence is not a room
            i += 320
        }
        dbs.sort()
        let secs = Double(pcm.count) / 16000
        guard dbs.count > 10 else { return Sound(seconds: secs, room: -90, voice: 0) }
        return Sound(seconds: secs, room: dbs[dbs.count / 10], voice: dbs[dbs.count * 9 / 10])
    }
    private static var sounds: [String: Sound] = [:]
    private static let soundLock = NSLock()
    static func sound(_ id: String) -> Sound? {
        soundLock.lock(); defer { soundLock.unlock() }
        if let s = sounds[id] { return s }
        guard let pcm = Audio.pcm16k(History.audio(id)) else { return nil }
        let s = measure(pcm)
        sounds[id] = s
        return s
    }

    // MARK: what the page reads (off the main thread)

    static func query(_ q: String, _ key: String) -> String {
        q.split(separator: "&").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
    }

    /// every take whose audio is kept, newest first
    static func takes() -> [[String: Any]] {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        let from = f.string(from: Date().addingTimeInterval(-2 * 86400))
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: History.folder.path)) ?? []).filter { History.valid($0) && $0 >= from && History.hasAudio($0) }
        var out: [[String: Any]] = []
        for id in names.sorted(by: >) {
            guard let e = History.entry(id), e.versions[0].style != History.pendingStyle, let s = sound(id) else { continue }
            let g = History.tag(e)
            var o: [String: Any] = ["id": id, "time": tf.string(from: e.versions[0].at), "tag": g.tag, "failed": g.failed, "lang": e.versions[0].lang]
            o["words"] = g.failed ? "(" + g.why + ")" : QuickPanel.firstWords(e.latest.text, 12)
            o["noisy"] = s.noisy; o["seconds"] = Int(s.seconds.rounded())
            out.append(o)
        }
        return out
    }

    static func take(_ id: String) -> [String: Any]? {
        guard let e = History.entry(id), History.hasAudio(id) else { return nil }
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let vs: [[String: Any]] = e.versions.enumerated().map { n, v in
            let named = n == 0 || v.style == againStyle || !(v.style.hasPrefix("grammar by") || v.style.hasPrefix("style by"))
            return ["n": n, "title": "\(n + 1). " + (named ? v.hear : v.style), "text": v.text, "why": v.text.isEmpty ? History.why(v) : ""] as [String: Any]
        }
        let first = e.versions[0], s = sound(id)
        var o: [String: Any] = ["id": id, "time": tf.string(from: first.at), "lang": first.lang, "versions": vs, "kept": e.keptIndex]
        o["again_lang"] = otherLang(e.latest.lang)
        o["undo"] = e.steps?.last?.what ?? ""
        o["seconds"] = s?.seconds ?? 0; o["noisy"] = s?.noisy ?? false
        if let s { o["room_db"] = Int(s.room); o["voice_db"] = Int(s.voice) }
        return o
    }

    /// the recording as a plain WAV: the kept copy is Apple Lossless in a CAF, which only WebKit plays
    static func wav(_ id: String) -> Data? {
        guard History.valid(id), History.hasAudio(id), let pcm = Audio.pcm16k(History.audio(id)) else { return nil }
        return Ears.wav16(pcm)
    }

    // MARK: --selftest

    static func selfTests() -> [(String, Bool)] {
        func v(_ t: String) -> Version { Version(at: Date(timeIntervalSince1970: 0), hear: "x", style: "s", lang: "en", heard: t, text: t) }
        var out: [(String, Bool)] = []
        var e = Entry(id: "20261222-100000-ABCD", versions: [v("a")])
        e.addResult(v("b"), what: "one")
        out.append(("a result does not change the take's text", e.latest.text == "a" && e.versions.count == 2))
        out.append(("keep makes it the text, once", e.keep(1) && !e.keep(1) && !e.keep(5) && e.latest.text == "b"))
        let back = (try? History.coder().0.encode(e)).flatMap { try? History.coder().1.decode(Entry.self, from: $0) }
        out.append(("kept and the steps are stored", back?.latest.text == "b" && back?.steps?.count == 2))
        out.append(("undo takes back the keep, then the result", e.undo() != nil && e.latest.text == "a" && e.versions.count == 2 && e.undo() == "one" && e.versions.count == 1 && e.undo() == nil))
        e.addResult(v("c"), what: "two"); e.append(v("d"))
        out.append(("the old window's new version is the text, as before", e.latest.text == "d" && e.undo() == nil && e.versions.count == 3))
        let old = Data("{\"id\":\"x\",\"versions\":[{\"at\":\"2026-12-22T09:00:00Z\",\"hear\":\"h\",\"style\":\"s\",\"lang\":\"en\",\"heard\":\"a\",\"text\":\"a\"}]}".utf8)
        out.append(("an entry of v88 is read", (try? History.coder().1.decode(Entry.self, from: old))?.latest.text == "a"))
        out.append(("only a take's own name is a name", History.valid("20261222-100000-ABCD") && !History.valid("../20261222-100000-ABCD") && !History.valid("20261222-100000-ABCD/..") && !History.valid("")))
        out.append(("again: English opens with Croatian, Croatian with English", otherLang("en", picked: "en") == "hr" && otherLang("hr", picked: "hr") == "en"))
        out.append(("again: AUTO opens with the last one picked, else Croatian", otherLang("auto", picked: "en") == "en" && otherLang("auto", picked: "hr") == "hr" && otherLang("auto", picked: nil) == "hr"))
        out += HistoryPane.selfTests()
        // half a second of voice, half a second of pause, in a quiet and in a loud room
        func room(_ level: Float) -> [Float] {
            var out: [Float] = []
            for i in 0..<64000 {
                let speaking = (i / 8000) % 2 == 0
                let voice: Float = speaking ? 0.1 * Float(sin(Double(i) * 0.06)) : 0
                out.append(voice + Float.random(in: -level...level))
            }
            return out
        }
        out.append(("a loud room is noisy, a quiet one is not", measure(room(0.05)).noisy && !measure(room(0.001)).noisy))
        return out
    }
}
