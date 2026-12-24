// (v14: no chain of engines any more, see run; the file name stays) THE CHAIN (ported from TTT's FallbackRunner / EngineChain, 10.11.2026): the engine picked for the language goes first; when
// every key of it fails (the ring has already tried them all, wrapping to key 1), the walk goes on through TTT's order for
// that language: free engines only, with a key, with free quota left in their window; paid ones (Soniox, ElevenLabs) only
// when picked. Whisper Turbo on this Mac is the last of the free ones. The status line says every step.
import Foundation

enum Chain {
    static func run(_ h: HearEngine, source: URL, note: Hear.Note) -> Result<String, EngineError> {
        guard let pcm = Audio.pcm16k(source), pcm.count > 8000 else { return .failure(EngineError("nothing recorded")) }
        let seconds = Double(pcm.count) / 16000
        let wav = Ears.wav16(pcm)
        // v14 (Marko, 10.11.2026: "If key is exhausted, go in the next key of the same provider. Change models automatically never
        // do that."): only the engine picked runs. Its keys rotate inside Ring (same provider only); a network error or timeout
        // waits 3 s and tries the same engine again, up to 10 times, the status shown; then the take stops and stays in History.
        // v104: the hard stop at Chirp's free minutes, at every piece of a take, in every language (S, 23.12.2026: "never a paid one")
        let id = ModelRoad.engine(h.id, lang: h.lang, seconds: seconds)
        if id != h.id { appendLog("engine \(h.id): its free minutes are used up, \(id) writes this one") }
        guard let spec = Catalog.byId(id) else { return .failure(EngineError("unknown model \(h.id)")) }
        if note.live { return live(id, h, source: source, wav: wav, seconds: seconds, note: note) }      // v120
        var tries = 0
        let runStart = Date()
        var test = UserDefaults.standard.integer(forKey: "testNetFail")     // test mode: the first N attempts fail as if offline
        while true {
            tries += 1
            let t0 = Date()
            let r: Result<String, EngineError>
            if test > 0 { test -= 1; r = .failure(EngineError("The Internet connection appears to be offline. (test)")) }
            else { r = once(spec, source: source, wav: wav, lang: h.lang, seconds: seconds, note: note) }
            switch r {
            case .success:
                if spec.id != "google_chirp" || Frankfurt.runsThere(spec.id) && Frankfurt.on { Quota.add(spec, seconds: seconds) }      // v104: Chirp is counted at each request (Adapters)
                if !note.piece, case .success(let said) = r { Stats.afterTake(spec.id, h.lang, text: said, secs: Date().timeIntervalSince(runStart)) }   // v24
                note.used = spec.short + " " + h.lang.uppercased()
                appendLog(String(format: "engine %@ (%@) %.1f s, attempt %d", spec.id, h.lang, Date().timeIntervalSince(t0), tries))
                return r
            case .failure(let e):
                appendLog("engine \(spec.id) attempt \(tries) failed: \(e.message)")
                if !isNetwork(e.message) { return r }
                if tries >= maxTries { return .failure(EngineError("\(spec.short): no answer after \(maxTries) tries, 3 s apart; the take is kept in History")) }
                let said = "\(spec.short): no connection, trying again in 3 s (\(tries) of \(maxTries))"
                Ring.lastMove = said
                onStatus?(said)
                Thread.sleep(forTimeInterval: 3)
            }
        }
    }

    /// v120: live dictation: the model picked, then the next provider (Fallback). Each attempt has a note of its own: a late one must not write into the winner's.
    private static func live(_ id: String, _ h: HearEngine, source: URL, wav: Data, seconds: Double, note: Hear.Note) -> Result<String, EngineError> {
        let ids = Fallback.walk(id, order: Fallback.order) { Catalog.available($0) && Quota.canAfford($0, seconds: seconds) && !($0.id == "whisper" && Fallback.earsRetired) }
        let t0 = Date(), lock = NSLock()
        var notes: [String: Hear.Note] = [:], moved: String?
        let o = Fallback.run(ids, limit: { Fallback.limit($0, seconds) }, stop: note.stop, said: { s in
            appendLog("fallback: \(s) (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(String(format: "%.0f", seconds)) s of speech)")
            moved = s; onStatus?(s)
        }) { id in
            guard let spec = Catalog.byId(id) else { return .failure(EngineError("unknown model \(id)")) }
            let own = Hear.Note(piece: note.piece), t = Date()
            let r = once(spec, source: source, wav: wav, lang: h.lang, seconds: seconds, note: own)
            lock.lock(); notes[id] = own; lock.unlock()
            if case .failure(let e) = r { appendLog(String(format: "engine %@ failed after %.1f s: %@", id, Date().timeIntervalSince(t), e.message)) }
            return r
        }
        guard case .success(let said) = o.result, let spec = Catalog.byId(o.id) else { return o.result }
        if spec.id != "google_chirp" || Frankfurt.runsThere(spec.id) && Frankfurt.on { Quota.add(spec, seconds: seconds) }
        if !note.piece { Stats.afterTake(spec.id, h.lang, text: said, secs: Date().timeIntervalSince(t0)) }
        lock.lock(); let won = notes[o.id]; lock.unlock()
        note.lang = won?.lang; note.route = won?.route
        note.used = spec.short + " " + h.lang.uppercased()
        if let moved { Ring.lastMove = moved }
        appendLog(String(format: "engine %@ (%@) %.1f s", spec.id, h.lang, Date().timeIntervalSince(t0)))
        return o.result
    }

    static let maxTries = 10
    static var onStatus: ((String) -> Void)?
    static func isNetwork(_ m: String) -> Bool {
        let l = m.lowercased()
        return ["internet", "network", "timed out", "offline", "no answer", "could not connect", "connection", "keys tried for"].contains { l.contains($0) }
    }

    static func once(_ s: EngineSpec, source: URL, wav: Data, lang: String, seconds: Double, note: Hear.Note) -> Result<String, EngineError> {
        // v120 test: `defaults write com.mantra.voicetotext testDeadEngine google_chirp` (or all): that model stands at an address that never answers
        if let dead = UserDefaults.standard.string(forKey: "testDeadEngine"), dead == s.id || dead == "all" {
            return .failure(EngineError("\(s.short): " + (call(Adapters.request("https://10.255.255.1/", method: "GET"), timeout: 30).error ?? "no answer") + " no connection (test)"))
        }
        // v20: a cloud engine goes through Frankfurt first (the relay does its keys and retries); direct only when the relay does not answer
        // v81: Frankfurt or direct, whichever was faster lately, the other as the hedge when the first is late (Routes)
        if Frankfurt.runsThere(s.id) { return Routes.run(s, source: source, wav: wav, lang: lang, seconds: seconds, note: note) }
        note.route = "this Mac"
        return direct(s, source: source, wav: wav, lang: lang, seconds: seconds, note: note)
    }

    /// `clip`: the small copy for the engines that take it (v81, Upload); nil or another engine: the WAV as always
    static func direct(_ s: EngineSpec, source: URL, wav: Data, lang: String, seconds: Double, clip: Clip? = nil, note: Hear.Note) -> Result<String, EngineError> {
        switch s.id {
        case "parakeet": return Ears.server(source, lang: lang, model: "parakeet", note: note)
        case "whisper":
            if Ears.current == .server { return Ears.server(source, lang: lang, note: note) }
            let r = Whisper.transcribe(source, lang: lang)
            note.lang = Whisper.lastLang
            return r
        case "groq_turbo": return Adapters.groq(model: "whisper-large-v3-turbo", wav, lang: lang, clip: clip)
        case "groq_v3": return Adapters.groq(model: "whisper-large-v3", wav, lang: lang, clip: clip)
        case "cloudflare": return Adapters.cloudflare(wav, lang: lang)
        case "gemini": return Adapters.gemini(wav, lang: lang)
        case "deepgram": return Adapters.deepgram(wav, lang: lang)
        case "assemblyai": return Assembly.transcribe(wav, lang: lang, note: note)
        case "speechmatics": return Adapters.speechmatics(wav, lang: lang)
        case "google_v1": return Adapters.googleV1(wav, lang: lang, seconds: seconds)
        case "google_chirp": return Adapters.chirp(wav, lang: lang)
        case "google_transcribe": return Adapters.googleTranscribe(wav, lang: lang)
        case "soniox": return Adapters.soniox(wav, lang: lang)
        case "elevenlabs": return Adapters.elevenlabs(wav, lang: lang)
        default: return .failure(EngineError("unknown model \(s.id)"))
        }
    }
}
