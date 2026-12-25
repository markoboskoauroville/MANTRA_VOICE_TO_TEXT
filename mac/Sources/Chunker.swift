// v86, CUT AT PAUSES (Marko, 20.12.2026, word for word in momentaryupdates.md: "If there is silence for more than 2 seconds,
// you need to send this part, compress it and send it for transcription and store it. And when I continue dictating, you also
// store the next part ... if my internet breaks I have everything I dictated so far ... and also it speeds up the process").
//
// While a take records, the same microphone samples the pill's wave gets (MicBands) come here too. A pause of more than
// `pauseSeconds` (default 2.0, panel: 1 to 5 s) after some speech closes a CHUNK: the cut lands inside the silence (at most
// 0.5 s after the last word, a breath is shorter than the pause so it never cuts), the chunk is written at once to
// Application Support/Voice to Text (Mantra)/chunks/<take>/chunk-NN.wav and sent in the background through the same Hear.run
// as a whole take (Upload compresses it, the retries are Chain's). The chunks are written down one at a time, in order, on
// one serial queue. At stop only the last chunk is left; the texts are joined IN ORDER and the rest of the take (dictionary,
// correction, style, typing ONCE) is unchanged. A chunk that still fails after its retries: the whole recording is written down
// the old way, and if that fails too the take goes to History with its audio and the chunk texts that did arrive.
// The full recording is still made as before (Recorder's AIFF): the chunks never replace it.
// v128, Chirp 3 alone: NOT cut at pauses. A piece goes out every 20 s by the clock, with 2 s of the one before (mode `clock`, ChunkJoin.swift).
// Switch `cutAtPauses` (default on), `cutPauseSeconds` (1...5, default 2). Takes with no cut go exactly the old way.
import Foundation
import AVFoundation

final class Chunker {
    static let shared = Chunker()

    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "cutAtPauses") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "cutAtPauses") }
    }
    static var pauseSeconds: Double {
        get { let v = UserDefaults.standard.double(forKey: "cutPauseSeconds"); return v >= 1 && v <= 5 ? v : 2.0 }
        set { UserDefaults.standard.set(max(1, min(5, newValue)), forKey: "cutPauseSeconds") }
    }
    static let folder = Keys.folder.appendingPathComponent("chunks")
    static let longest: Double = 180            // a chunk with no pause at all is cut at its quietest moment after 3 minutes

    struct Piece { let index: Int; let file: URL; let seconds: Double; var text: String?; var error: String?; var failedAt: Date?; var tookSecs: Double = 0; var live: LiveRequest? = nil
        var laps = false, inWord = false, faint = false }        // v128: speech in the sound shared with the piece before; he was speaking at that cut; hardly any speech in it

    private let lock = NSLock()
    private let work = DispatchQueue(label: "vox-chunks")        // one chunk at a time, in order
    // v95: how a take is cut. `classic` = v86, one piece after the other at a long pause. AssemblyAI: `live` (English) sends every
    // moment as it is spoken and changes to a new request at a short pause, `pieces` (Croatian) sends each piece at its pause.
    // v128, Chirp 3 in every language: `clock` (Marko, 25.12.2026: "I do not want you to cut at sentence and pauses ... I want you to cut every
    // 20 seconds by time and overlap"). It replaces v99's `sentences`, a cut at every pause of 0.4 s.
    enum Mode { case classic, live, pieces, clock
        static func of(_ h: HearEngine) -> Mode {
            if h.id == "google_chirp" { return .clock }
            return !Live.on || h.id != "assemblyai" ? .classic : h.lang == "en" ? .live : h.lang == "hr" ? .pieces : .classic
        }
        var after: Double { self == .live ? 60 : 15 }          // s before the first short pause may cut
        var limit: Double { self == .live ? 110 : 40 }         // the live endpoint refuses 120 s
    }
    static let every = 20.0, overlap = 2.0                      // v128, measured 25.12.2026 (private repository, tools/vtf/vc20): 2 s is the shortest with whole words in it at every seam
    /// the switch of the engine: Chirp has its own ("Chirp 3 while you talk"), the others "Cut at pauses"
    static func wanted(_ h: HearEngine) -> Bool { h.id == "google_chirp" ? Chirp.whileTalking : on }
    static let shortPause = 0.3                                 // cut in its middle: 0.15 s of quiet on both sides
    /// how much of the end is not sent yet, so that a cut can still fall there
    static func hold(_ seconds: Double) -> Double { seconds < 58 ? 0 : seconds < 105 ? 0.15 : 2 }
    private let side = DispatchQueue(label: "vox-pieces", attributes: .concurrent)      // AssemblyAI's pieces do not wait for each other
    private var running = DispatchGroup()                       // a new one for each take: a thrown-away take holds up nobody
    private var mode = Mode.classic
    private var request: LiveRequest?, asked = false, sent = 0, closed = false
    private var notes = Hear.Heard(result: .success(""))        // language, engine and route of the last piece
    private var active = false
    private var paused = false
    private var short = false                   // v116: the recording began after the voice: the pieces are the whole take
    private var rate: Double = 0
    private var samples: [Float] = []           // since the last cut
    private var taken: [Float] = []             // before it, back to the first word: only for a change of language (VG1c)
    private var lap = 0                         // v128: how many of `samples` the piece before has too
    private var spoke: [Bool] = []              // the frames of the last 2 s: speech or not
    private var laps = false, inWord = false    // at the last cut
    private var catching = false                // the voice so far is being cut again: fewer, longer pieces
    private var dir: URL?
    private var stopper = Fallback.Stop()       // v121: ends the wait of every piece of this take
    private var closedAt = Date.distantFuture
    private var pieces: [Piece] = []
    private var hear: HearEngine?
    // the silence detector (20 ms frames)
    private var frame: [Float] = []
    private var floorDB: Float = -60
    private var silentFrames = 0, speechFrames = 0
    private var silenceStartSample = 0          // index in `samples` where the running silence began
    private var frameDBs: [Float] = []          // the last frames (for a forced cut at the quietest moment)
    private(set) var cutsLog: [String] = []

    var cuts: Int { lock.lock(); defer { lock.unlock() }; return pieces.count }

    // MARK: recording side (Recorder and MicBands)

    func begin(_ engine: HearEngine, force: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        reset(engine); active = force || Chunker.wanted(engine); paused = false; short = false; rate = 0
    }

    /// v116: the recording was started again, its first moment is only here: the take is written down from the pieces, also with no cut
    func fileIsShort() { lock.lock(); short = true; lock.unlock() }

    /// nothing heard yet, in a folder of its own (lock held)
    private func reset(_ engine: HearEngine) {
        samples = []; taken = []; pieces = []; hear = engine; frame = []
        lap = 0; spoke = []; laps = false; inWord = false
        floorDB = -60; silentFrames = 0; speechFrames = 0; silenceStartSample = 0; frameDBs = []; cutsLog = []
        stopper.pull(); stopper = Fallback.Stop(); closedAt = .distantFuture
        request?.cancel(); request = nil; asked = false; sent = 0; closed = false; running = DispatchGroup(); mode = Mode.of(engine); notes = Hear.Heard(result: .success(""))
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        dir = Chunker.folder.appendingPathComponent(f.string(from: Date()))
    }

    /// VG1c (Marko, 23.12.2026: "If I make a mistake, I can press F2 in the middle of dictation to change language to Croatian"):
    /// the whole take is meant in the other language, from its first word. The pieces were sent in the old one, so everything said
    /// so far is cut and sent again (never as one file: Chirp refuses more than 60 s); an old answer finds no piece and is lost.
    func change(_ engine: HearEngine) {
        lock.lock(); defer { lock.unlock() }
        guard active, !closed, engine != hear else { return }
        let t0 = Date(), all = taken + samples, sentBefore = pieces.count, old = dir, was = running
        request?.cancel(); pieces.forEach { $0.live?.cancel() }
        reset(engine)
        if rate > 0 {
            catching = true
            all.withUnsafeBufferPointer { b in if let p = b.baseAddress { eat(p, count: b.count, stride: 1) } }
            catching = false
        }
        if let old { was.notify(queue: work) { try? FileManager.default.removeItem(at: old) } }
        appendLog(String(format: "chunks: the take is %@ now, %.1f s cut again in %.2f s (%d pieces sent before, %d now)", engine.title,
                         rate > 0 ? Double(all.count) / rate : 0, Date().timeIntervalSince(t0), sentBefore, pieces.count))
    }

    func setPaused(_ p: Bool) {
        lock.lock(); defer { lock.unlock() }
        paused = p
        // a live request must not wait open through a pause of minutes
        if p, active, mode == .live, !samples.isEmpty { cut(at: samples.count, why: "paused") }
    }

    /// the take was thrown away (Esc, too quiet): nothing more is sent, the files go
    func discard() {
        lock.lock(); active = false; stopper.pull(); let d = dir; request?.cancel(); request = nil; pieces.forEach { $0.live?.cancel() }; samples = []; taken = []; pieces = []; dir = nil; lock.unlock()
        work.async { if let d { try? FileManager.default.removeItem(at: d) } }
    }

    /// mono float samples of the microphone, on MicBands' queue
    func feed(_ p: UnsafePointer<Float>, count n: Int, stride: Int, rate r: Double) {
        lock.lock(); defer { lock.unlock() }
        guard active, !paused, n > 0, r > 0 else { return }
        if rate == 0 { rate = r }
        guard r == rate else { return }
        eat(p, count: n, stride: stride)
    }

    private func eat(_ p: UnsafePointer<Float>, count n: Int, stride: Int) {          // (lock held)
        let per = max(1, Int(rate * 0.02))
        for i in 0..<n {
            let s = p[i * stride]
            samples.append(s); frame.append(s)
            if frame.count >= per { judge(); frame.removeAll(keepingCapacity: true) }
        }
        if mode == .live { pump(Chunker.hold(Double(samples.count) / rate)) }
    }

    /// what was spoken since the last call goes to the open request (lock held)
    private func pump(_ hold: Double) {
        if !asked { asked = true; request = LiveRequest(rate: rate) }
        let end = samples.count - Int(hold * rate)
        guard end > sent else { return }
        request?.send(Array(samples[sent..<end])); sent = end
    }

    /// one 20 ms frame: speech or silence; a long enough silence after speech is a cut (lock held)
    private func judge() {
        var sum: Float = 0
        for s in frame { sum += s * s }
        let db = 10 * log10(max(sum / Float(frame.count), 1e-12))
        // the room's floor follows the quietest frames, rises only slowly (0.5 dB a second)
        floorDB = db < floorDB ? db : min(floorDB + 0.01, db)
        floorDB = max(floorDB, -75)                       // v96: digital silence is not a room, a pause must still count as one
        let threshold = min(-35, floorDB + 10)
        frameDBs.append(db); if frameDBs.count > 200 { frameDBs.removeFirst(frameDBs.count - 200) }
        if db > threshold {
            speechFrames += 1; silentFrames = 0
        } else {
            if silentFrames == 0 { silenceStartSample = samples.count - frame.count }
            silentFrames += 1
        }
        if mode == .clock {                                     // v128: by the clock alone, whatever is said or not said
            spoke.append(db > threshold); if spoke.count > Int(Chunker.overlap / 0.02) { spoke.removeFirst() }
            if Double(samples.count - lap) / rate >= Chunker.every { cut(at: samples.count, why: "20 s by the clock") }
            return
        }
        if mode != .classic {
            let secs = Double(samples.count) / rate
            if secs >= max(mode.after, catching ? 30 : 0), Double(silentFrames) * 0.02 >= Chunker.shortPause {
                cut(at: samples.count - Int(rate * Chunker.shortPause / 2), why: "short pause")
            } else if secs >= mode.limit {                      // no pause: the quietest frame of the last 2 s
                let last = Array(frameDBs.suffix(95)), qi = last.indices.min(by: { last[$0] < last[$1] }) ?? 0
                cut(at: samples.count - (last.count - 1 - qi) * Int(rate * 0.02), why: "no pause")
            }
            return
        }
        let pause = Chunker.pauseSeconds
        let spokenEnough = Double(speechFrames) * 0.02 >= 0.4
        if spokenEnough, Double(silentFrames) * 0.02 >= pause {
            let cutAt = min(samples.count, silenceStartSample + Int(rate * min(0.5, pause / 2)))
            cut(at: cutAt, why: String(format: "pause %.1f s", Double(silentFrames) * 0.02))
            return
        }
        if Double(samples.count) / rate >= Chunker.longest {
            // no pause at all for three minutes: the quietest frame of the last 4 s
            let last = Array(frameDBs.suffix(200))
            let qi = last.indices.min(by: { last[$0] < last[$1] }) ?? (last.count - 1)
            let back = (last.count - 1 - qi) * Int(rate * 0.02)
            cut(at: max(Int(rate), samples.count - back), why: "3 minutes without a pause")
        }
    }

    /// closes a chunk at sample `at` (lock held); the rest stays for the next one
    private func cut(at: Int, why: String) {
        guard let d = dir, let h = hear else { return }
        let end = max(at, sent)
        if mode == .live {
            if !asked { pump(0) }
            if end > sent { request?.send(Array(samples[sent..<end])) }
            request?.finish()
        }
        let part = Array(samples[0..<end])
        let keep = mode == .clock ? min(end, Int(Chunker.overlap * rate)) : 0          // v128: the next piece begins with the last 2 s of this one
        samples.removeFirst(end - keep); taken += part.dropLast(keep)
        let words = speechFrames, before = (laps, inWord)
        lap = keep; laps = spoke.contains(true); inWord = spoke.suffix(5).contains(true)
        if mode == .clock, words == 0 {                         // 20 s of quiet: nothing to write down, Chirp invents words for it
            cutsLog.append(String(format: "%.1f s of quiet, not sent", Double(part.count) / rate)); silentFrames = 0; return
        }
        speechFrames = 0; silentFrames = 0; silenceStartSample = 0
        let idx = pieces.count + 1
        let url = d.appendingPathComponent(String(format: "chunk-%02d.wav", idx))
        let secs = Double(part.count) / rate
        pieces.append(Piece(index: idx, file: url, seconds: secs, live: request, laps: before.0, inWord: before.1, faint: mode == .clock && Double(words) * 0.02 < 0.4))
        let q = request; request = nil; asked = false; sent = 0
        cutsLog.append(String(format: "chunk %d: %.1f s (%@)", idx, secs, why))
        let r = rate
        dispatch(idx, part, rate: r, url: url, engine: h, live: q)
    }

    var probe: ((Double) -> Void)?                               // the self test: only the length of each piece, nothing is sent
    private func dispatch(_ idx: Int, _ part: [Float], rate: Double, url: URL, engine: HearEngine, live: LiveRequest?) {
        if let probe { probe(Double(part.count) / rate); return }
        let s = stopper
        (mode == .classic ? work : side).async(group: running) { [self] in send(idx, part, rate: rate, url: url, engine: engine, live: live, stop: s) }
    }

    // MARK: writing down (the serial queue)

    static func write(_ part: [Float], rate: Double, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(max(part.count, 1))) else { return false }
        buf.frameLength = AVAudioFrameCount(part.count)
        if let ch = buf.floatChannelData { part.withUnsafeBufferPointer { src in if let b = src.baseAddress { ch[0].update(from: b, count: part.count) } } }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try f.write(from: buf)
            return true
        } catch { appendLog("chunks: cannot write \(url.lastPathComponent): \(error.localizedDescription)"); return false }
    }

    private func send(_ idx: Int, _ part: [Float], rate: Double, url: URL, engine: HearEngine, live: LiveRequest?, stop: Fallback.Stop? = nil) {
        if let live {
            let t0 = Date()
            switch live.wait() {
            case .success(let t):
                setResult(url, t, nil, Date().timeIntervalSince(t0), Hear.Heard(result: .success(t), lang: "en", used: engine.title, route: "live"))
                Quota.add(engine.spec, seconds: Double(part.count) / rate)
                appendLog(String(format: "live: %d (%.1f s) written down %.2f s after its end", idx, Double(part.count) / rate, Date().timeIntervalSince(t0)))
                return
            case .failure(let e): appendLog("live: \(idx) failed (\(e.message)): sent again from the disk")
            }
        }
        // the take was thrown away, or its language changed while this piece waited its turn (VG2a): nothing is sent
        lock.lock(); let mine = pieces.contains { $0.file == url }, over = closed; lock.unlock()
        guard mine else { return }
        guard Chunker.write(part, rate: rate, to: url) else { setResult(url, nil, "not written to disk", 0); return }
        if !over { Chain.onStatus = nil }        // (v121: after the key he sees which model goes on) no status of an earlier take on the pill while he talks
        let t0 = Date()
        let said = Hear.run(engine, wav: url, piece: true, live: true, stop: stop), r = said.result
        let took = Date().timeIntervalSince(t0)
        switch r {
        case .success(let t): setResult(url, t, nil, took, said); try? t.write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        case .failure(let e): setResult(url, nil, e.message, took)
        }
        appendLog(String(format: "chunks: %d written down in %.1f s: %@", idx, took, { if case .failure(let e) = r { return "FAILED " + e.message }; return "ok" }()))
    }

    private func note(_ h: Hear.Heard) { lock.lock(); notes = h; lock.unlock() }
    private func setResult(_ url: URL, _ text: String?, _ err: String?, _ took: Double, _ said: Hear.Heard? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard let i = pieces.firstIndex(where: { $0.file == url }) else { return }       // (a piece of a take thrown away)
        if let said { notes = said }
        pieces[i].text = text; pieces[i].error = err; pieces[i].failedAt = err == nil ? nil : Date(); pieces[i].tookSecs = took
    }

    // MARK: the end of the take (Stripe.process, off the main thread)

    struct Outcome { var parts: [String] = []; var dead = false; let text: String?; let partial: String; let chunks: Int; let failed: [Int]; let log: [String]; let lang, used, route: String? }

    /// the voice has ended: what is left goes out at once (called first of all; collect() then only waits)
    func close() {
        lock.lock(); defer { lock.unlock() }
        guard active, !closed else { return }
        closed = true; closedAt = Date()
        defer { active = false; samples = []; taken = [] }
        guard rate > 0, !samples.isEmpty, mode == .live || short || !pieces.isEmpty || !taken.isEmpty else { return }
        if speechFrames == 0, !pieces.isEmpty { request?.cancel(); request = nil; return }                  // only quiet since the last cut: nothing to wait for
        let missing = Int(rate * 0.6) - samples.count                     // an engine refuses less than half a second
        if mode != .live, missing > 0 { samples += [Float](repeating: 0, count: missing) }
        cut(at: samples.count, why: "the end")
    }

    /// nil: the take had no cut (or chunking is off): the old way. Otherwise the last piece is written down, all are waited
    /// for (a failed one is tried once more), and the texts are joined in order; `text` nil = a piece failed (use the whole file)
    func collect(stop: Fallback.Stop? = nil) -> Outcome? {
        close()
        lock.lock(); let d0 = dir, h0 = hear, none = pieces.isEmpty, group = running, ended = closedAt; stop?.join(stopper); lock.unlock()
        guard !none, let d = d0, let h = h0 else { return nil }
        while group.wait(timeout: .now() + 0.1) == .timedOut { if stop?.pulled == true { break } }      // every piece (v120: or Stop)
        lock.lock()
        guard dir == d0 else { lock.unlock(); return nil }           // v120: stopped, and the next take has begun
        var list = pieces; pieces = []; dir = nil; let byClock = mode == .clock; lock.unlock()      // taken once: never the text of the next take
        for i in list.indices where list[i].text == nil && list[i].faint { list[i].text = ""; list[i].error = nil }      // v128: hardly a sound in it, no words found: not a failure
        // v121: no model answered after he had ended the take = not asked all over again; one that failed earlier is tried once more
        var dead = list.contains { $0.error?.hasPrefix(Fallback.none) == true && ($0.failedAt ?? ended) >= ended }
        for i in list.indices where list[i].text == nil && !dead && stop?.pulled != true && FileManager.default.fileExists(atPath: list[i].file.path) {
            appendLog("chunks: \(list[i].index) once more (\(list[i].error ?? "?"))")
            let said = Hear.run(h, wav: list[i].file, piece: true, live: true, stop: stop)
            if case .success(let t) = said.result {
                note(said); list[i].text = t; list[i].error = nil }
            else if case .failure(let e) = said.result, e.message.hasPrefix(Fallback.none) { dead = true }
        }
        let failed = list.filter { $0.text == nil }.map(\.index)
        let parts = list.compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let joined = byClock ? ChunkJoin.all(list.map { ($0.text, $0.laps, $0.inWord) }) : parts.joined(separator: " ")
        lock.lock(); let log = cutsLog, n = notes; lock.unlock()
        appendLog("chunks: \(list.count) pieces, " + (failed.isEmpty ? "all written down" : "not written down: \(failed)") + " · " + log.joined(separator: "; "))
        work.async { try? FileManager.default.removeItem(at: d) }        // the whole recording is in History
        return Outcome(parts: parts, dead: dead, text: failed.isEmpty && !joined.isEmpty && !Hear.invented(joined) ? joined : nil, partial: joined, chunks: list.count, failed: failed, log: log, lang: n.lang, used: n.used, route: n.route)
    }

    // MARK: the measurement without a voice: --chunk-test <audio> [engine] [lang]

    /// plays a recording through the chunker in real time (as a microphone would), then compares the time from "stop" to the
    /// text with the whole file written down the old way
    static func test(_ file: URL, engine: HearEngine, only: Bool = false) -> Int32 {
        guard let f = try? AVAudioFile(forReading: file),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: f.processingFormat.sampleRate, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { print("cannot read \(file.path)"); return 2 }
        do { try f.read(into: buf) } catch { print("cannot read \(file.path): \(error)"); return 2 }
        _ = fmt
        guard let ch = buf.floatChannelData else { print("not float audio"); return 2 }
        let n = Int(buf.frameLength), rate = f.processingFormat.sampleRate
        if engine.id == "google_chirp", let k = Ring.order(.chirp).first?.key { Chirp.prepare(k) }     // as at key down
        let c = Chunker()
        c.begin(engine, force: true)
        print(String(format: "file %.1f s at %.0f Hz, engine %@, pause %.1f s", Double(n) / rate, rate, engine.title, pauseSeconds))
        let step = 1024
        let t0 = Date()
        var i = 0
        while i < n {
            let k = min(step, n - i)
            c.feed(ch[0] + i, count: k, stride: 1, rate: rate)
            i += k
            let due = t0.addingTimeInterval(Double(i) / rate)
            let wait = due.timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
        let stop = Date()
        let out = c.collect()
        let chunked = Date().timeIntervalSince(stop)
        for l in out?.log ?? [] { print("  " + l) }
        print(String(format: "IN PIECES: %.2f s from stop to text (%d pieces%@)", chunked, out?.chunks ?? 0, (out?.failed.isEmpty ?? true) ? "" : ", failed \(out!.failed)"))
        print("  text: " + (out?.text ?? out?.partial ?? "(no cut: the old way)"))
        for (n, p) in (out?.parts ?? []).enumerated() { print("  piece \(n + 1): " + p) }
        if only { return out?.text == nil ? 1 : 0 }
        let w0 = Date()
        let whole = Hear.run(engine, wav: file).result
        let wholeSecs = Date().timeIntervalSince(w0)
        print(String(format: "WHOLE FILE: %.2f s from stop to text", wholeSecs))
        if case .success(let t) = whole { print("  text: " + t) } else if case .failure(let e) = whole { print("  failed: " + e.message) }
        return 0
    }

    // MARK: --selftest (no network, no key)

    static func selfTests() -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        // a dictation (en) started while "Transcribe again" (hr) runs: each keeps its own language, engine and route
        let started = DispatchSemaphore(value: 0), second = DispatchSemaphore(value: 0), end = DispatchGroup()
        var again: Hear.Heard?
        let nowhere = URL(fileURLWithPath: "/dev/null")
        DispatchQueue.global().async(group: end) {
            again = Hear.run(HearEngine(id: "groq_v3", lang: "auto"), wav: nowhere) { _, _, n in
                n.lang = "hr"; n.used = "A"; n.route = "ra"; started.signal(); second.wait(); return .success("prvi") }
        }
        started.wait()
        let take = Hear.run(HearEngine(id: "assemblyai", lang: "auto"), wav: nowhere) { _, _, n in n.lang = "en"; n.used = "B"; n.route = "rb"; return .success("one") }
        second.signal(); end.wait()
        out.append(("a dictation started during 'again' keeps its own language, engine and route",
                    take.lang == "en" && take.used == "B" && take.route == "rb" && again?.lang == "hr" && again?.used == "A" && again?.route == "ra"))
        out.append(("AUTO uses the language heard, a chosen one stays", take.language("auto") == "en" && take.language("hr") == "hr"))
        // 48 kHz to 16 kHz in small steps: the length stays, nothing is lost at the end
        let tone = (0..<96000).map { Float(sin(Double($0) * 0.05)) * 0.3 }
        var data = Data()
        if let r = Resampler(rate: 48000) {
            for i in stride(from: 0, to: tone.count, by: 1024) { data += r.push(Array(tone[i..<min(i + 1024, tone.count)])) }
            data += r.push([], last: true)
        }
        out.append(("2 s of 48 kHz become 2 s of 16 kHz (\(data.count / 2) samples)", abs(data.count / 2 - 32000) < 100))
        let ok = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\n{\"tex\r\n8\r\nt\":\"a\"}\n\r\n0\r\n\r\n", len = "HTTP/1.1 401 No\r\nContent-Length: 2\r\n\r\n{}"
        out.append(("the live answer is read in chunks and by length, half an answer waits",
                    LiveRequest.parse(Data(ok.utf8), closed: false)?.body == "{\"text\":\"a\"}\n" && LiveRequest.parse(Data(ok.utf8).prefix(60), closed: false) == nil && LiveRequest.parse(Data(len.utf8), closed: false)?.status == 401))
        // the cuts of a long Croatian take: 90 s with a pause of 0.6 s every 10 s, no engine asked
        let c = Chunker()
        var cuts: [Double] = []
        c.probe = { cuts.append($0) }
        c.begin(HearEngine(id: "assemblyai", lang: "hr"), force: true)
        let rate = 16000.0
        let sound = (0..<Int(90 * rate)).map { i -> Float in
            let t = Double(i) / rate
            return t.truncatingRemainder(dividingBy: 10) > 9.4 ? Float.random(in: -0.0005...0.0005) : Float(sin(Double(i) * 0.2)) * 0.3 }
        sound.withUnsafeBufferPointer { p in for i in stride(from: 0, to: sound.count, by: 512) { c.feed(p.baseAddress! + i, count: min(512, sound.count - i), stride: 1, rate: rate) } }
        var at = 0.0
        let ends = cuts.map { s -> Double in at += s; return at.truncatingRemainder(dividingBy: 10) }
        out.append(("Croatian pieces of 15 to 40 s, each cut in the middle of a pause \(cuts.map { Int($0) })", Mode.of(HearEngine(id: "assemblyai", lang: "hr")) != .pieces || (cuts.count >= 3 && cuts.allSatisfy { $0 >= 15 && $0 <= 40 } && ends.allSatisfy { $0 > 9.5 && $0 < 9.95 })))
        c.discard()
        for want in [0, 1] {                                         // v116: 3 s with no pause: only a restarted recording is sent as a piece
            let c = Chunker(); var sent = 0
            c.probe = { _ in sent += 1 }
            c.begin(HearEngine(id: "groq_turbo", lang: "en"), force: true)
            if want == 1 { c.fileIsShort() }
            sound.withUnsafeBufferPointer { p in c.feed(p.baseAddress!, count: Int(3 * rate), stride: 1, rate: rate) }
            c.close(); c.discard()
            out.append(("a take with no cut, recording started again: \(want == 1): \(sent) pieces", sent == want))
        }
        out.append(("AUTO and other engines are cut as before", Mode.of(HearEngine(id: "assemblyai", lang: "auto")) == .classic && Mode.of(HearEngine(id: "groq_turbo", lang: "en")) == .classic))
        // v128, Chirp 3: 65 s with a pause of 0.6 s every 5 s: a piece every 20 s by the clock, 2 s of the one before in each, no cut at a pause
        func talk(_ secs: Double, quiet: ClosedRange<Double> = -1 ... -1) -> [Float] {
            (0..<Int(secs * rate)).map { i in
                let t = Double(i) / rate
                return t.truncatingRemainder(dividingBy: 5) > 4.4 || quiet.contains(t) ? Float.random(in: -0.0005...0.0005) : Float(sin(Double(i) * 0.2)) * 0.3 }
        }
        func pieces(_ lang: String, _ s: [Float]) -> [Double] {
            let q = Chunker(); var out: [Double] = []
            q.probe = { out.append(($0 * 10).rounded() / 10) }
            q.begin(HearEngine(id: "google_chirp", lang: lang), force: true)
            s.withUnsafeBufferPointer { p in for i in stride(from: 0, to: s.count, by: 512) { q.feed(p.baseAddress! + i, count: min(512, s.count - i), stride: 1, rate: rate) } }
            q.close(); q.discard(); return out
        }
        let long = talk(65), by = ["en", "hr", "auto"].map { pieces($0, long) }
        out.append(("Chirp 3: a piece every 20 s by the clock, 2 s of it heard twice, in every language \(by[0])", by.allSatisfy { $0 == [20, 22, 22, 7] }))
        out.append(("Chirp 3: under 20 s nothing is cut, 20 s of quiet are not sent", pieces("en", talk(19.4)).isEmpty && pieces("en", talk(65, quiet: 20...40.5)) == [20, 22, 7]))
        out += ChunkJoin.selfTests()
        // VG1c: 40 s of Chirp English, then the Croatian key, then 19.4 s more: every second is sent in Croatian, no old word stays
        let m = Chunker()
        var parts: [Double] = []
        m.probe = { parts.append($0) }
        m.begin(HearEngine(id: "google_chirp", lang: "en"), force: true)
        func speak(_ s: ArraySlice<Float>) { Array(s).withUnsafeBufferPointer { p in for i in stride(from: 0, to: p.count, by: 512) { m.feed(p.baseAddress! + i, count: min(512, p.count - i), stride: 1, rate: rate) } } }
        speak(sound.prefix(Int(40 * rate)))
        let before = parts.count, oldFile = m.pieces.first?.file
        parts = []
        m.change(HearEngine(id: "google_chirp", lang: "hr"))
        if let oldFile {
            m.setResult(oldFile, "old english words", nil, 0)
            m.send(1, [Float](repeating: 0, count: 16000), rate: rate, url: oldFile, engine: HearEngine(id: "google_chirp", lang: "en"), live: nil)
            out.append(("a piece of the old language is not sent any more", !FileManager.default.fileExists(atPath: oldFile.path)))
        }
        speak(talk(19.4)[...])
        m.close()
        let total = parts.reduce(0, +), clean = m.pieces.allSatisfy { $0.text == nil && $0.file != oldFile }
        out.append(("a language changed in mid take: all of it is sent again in the new one, no old word stays \(before) then \(parts.map { Int($0) })",
                    before == 2 && m.hear?.lang == "hr" && clean && abs(total - 59.4 - 2 * Double(parts.count - 1)) < 0.1 && parts.count == 3))
        m.discard()
        out.append(("Chirp 3 is never cut at a pause, in no language", ["en", "hr", "auto"].allSatisfy { Mode.of(HearEngine(id: "google_chirp", lang: $0)) == .clock }))
        let l = Stages.lines([Stages.Take(lang: "en", engine: "assemblyai", closing: 100, words: 400, text: 50, typing: 50)])
        out.append(("the statistics say the time from release to typed", l.count == 1 && l[0].hasPrefix("English, release to typed: 0.6 s")))
        out.append(("Gemini Transcribe 1 is first in every list and the default", ["en", "hr", "auto"].allSatisfy { Catalog.menuOrder($0).first == Catalog.main && Catalog.order($0).first == Catalog.main } && Catalog.ranked().first == Catalog.main && Catalog.main == "google_transcribe"))
        return out
    }
}
