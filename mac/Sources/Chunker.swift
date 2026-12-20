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

    struct Piece { let index: Int; let file: URL; let seconds: Double; var text: String?; var error: String?; var tookSecs: Double = 0 }

    private let lock = NSLock()
    private let work = DispatchQueue(label: "vox-chunks")        // one chunk at a time, in order
    private var active = false
    private var paused = false
    private var rate: Double = 0
    private var samples: [Float] = []           // since the last cut
    private var dir: URL?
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
        active = force || Chunker.on; paused = false; rate = 0; samples = []; pieces = []; hear = engine; frame = []
        floorDB = -60; silentFrames = 0; speechFrames = 0; silenceStartSample = 0; frameDBs = []; cutsLog = []
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        dir = Chunker.folder.appendingPathComponent(f.string(from: Date()))
    }

    func setPaused(_ p: Bool) { lock.lock(); paused = p; lock.unlock() }

    /// the take was thrown away (Esc, too quiet): nothing more is sent, the files go
    func discard() {
        lock.lock(); active = false; let d = dir; samples = []; pieces = []; dir = nil; lock.unlock()
        work.async { if let d { try? FileManager.default.removeItem(at: d) } }
    }

    /// mono float samples of the microphone, on MicBands' queue
    func feed(_ p: UnsafePointer<Float>, count n: Int, stride: Int, rate r: Double) {
        lock.lock(); defer { lock.unlock() }
        guard active, !paused, n > 0, r > 0 else { return }
        if rate == 0 { rate = r }
        guard r == rate else { return }
        let per = max(1, Int(rate * 0.02))
        for i in 0..<n {
            let s = p[i * stride]
            samples.append(s); frame.append(s)
            if frame.count >= per { judge(); frame.removeAll(keepingCapacity: true) }
        }
    }

    /// one 20 ms frame: speech or silence; a long enough silence after speech is a cut (lock held)
    private func judge() {
        var sum: Float = 0
        for s in frame { sum += s * s }
        let db = 10 * log10(max(sum / Float(frame.count), 1e-12))
        // the room's floor follows the quietest frames, rises only slowly (0.5 dB a second)
        floorDB = db < floorDB ? db : min(floorDB + 0.01, db)
        let threshold = min(-35, floorDB + 10)
        frameDBs.append(db); if frameDBs.count > 200 { frameDBs.removeFirst(frameDBs.count - 200) }
        if db > threshold {
            speechFrames += 1; silentFrames = 0
        } else {
            if silentFrames == 0 { silenceStartSample = samples.count - frame.count }
            silentFrames += 1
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
        let part = Array(samples[0..<at])
        samples.removeFirst(at)
        speechFrames = 0; silentFrames = 0; silenceStartSample = 0
        let idx = pieces.count + 1
        let url = d.appendingPathComponent(String(format: "chunk-%02d.wav", idx))
        let secs = Double(part.count) / rate
        pieces.append(Piece(index: idx, file: url, seconds: secs))
        cutsLog.append(String(format: "chunk %d: %.1f s (%@)", idx, secs, why))
        let r = rate
        work.async { [weak self] in self?.send(idx, part, rate: r, url: url, engine: h) }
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

    private func send(_ idx: Int, _ part: [Float], rate: Double, url: URL, engine: HearEngine) {
        guard Chunker.write(part, rate: rate, to: url) else { setResult(idx, nil, "not written to disk", 0); return }
        Chain.onStatus = nil                     // no status of an earlier take on the pill while he talks
        let t0 = Date()
        let r = Hear.run(engine, wav: url)
        let took = Date().timeIntervalSince(t0)
        switch r {
        case .success(let t): setResult(idx, t, nil, took); try? t.write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        case .failure(let e): setResult(idx, nil, e.message, took)
        }
        appendLog(String(format: "chunks: %d written down in %.1f s: %@", idx, took, { if case .failure(let e) = r { return "FAILED " + e.message }; return "ok" }()))
    }

    private func setResult(_ idx: Int, _ text: String?, _ err: String?, _ took: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let i = pieces.firstIndex(where: { $0.index == idx }) else { return }
        pieces[i].text = text; pieces[i].error = err; pieces[i].tookSecs = took
    }

    // MARK: the end of the take (Stripe.process, off the main thread)

    struct Outcome { let text: String?; let partial: String; let chunks: Int; let failed: [Int]; let log: [String] }

    /// nil: the take had no cut (or chunking is off): the old way. Otherwise the last piece is written down, all are waited
    /// for (a failed one is tried once more), and the texts are joined in order; `text` nil = a piece failed (use the whole file)
    func collect() -> Outcome? {
        lock.lock()
        guard active, !pieces.isEmpty, let d = dir, let h = hear, rate > 0 else { active = false; let dd = dir; lock.unlock(); if let dd { work.async { try? FileManager.default.removeItem(at: dd) } }; return nil }
        active = false
        let tail = samples; samples = []
        let idx = pieces.count + 1, r = rate
        let url = d.appendingPathComponent(String(format: "chunk-%02d.wav", idx))
        if Double(tail.count) / r >= 0.3 { pieces.append(Piece(index: idx, file: url, seconds: Double(tail.count) / r)); cutsLog.append(String(format: "chunk %d: %.1f s (the end)", idx, Double(tail.count) / r)) }
        let hasTail = pieces.last?.index == idx
        lock.unlock()
        if hasTail { work.async { [weak self] in self?.send(idx, tail, rate: r, url: url, engine: h) } }
        work.sync {}                                                  // every piece, in order
        lock.lock(); var list = pieces; lock.unlock()
        for i in list.indices where list[i].text == nil && FileManager.default.fileExists(atPath: list[i].file.path) {
            appendLog("chunks: \(list[i].index) once more (\(list[i].error ?? "?"))")
            if case .success(let t) = Hear.run(h, wav: list[i].file) { list[i].text = t; list[i].error = nil }
        }
        let failed = list.filter { $0.text == nil }.map(\.index)
        let parts = list.compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let joined = parts.joined(separator: " ")
        lock.lock(); let log = cutsLog; lock.unlock()
        appendLog("chunks: \(list.count) pieces, " + (failed.isEmpty ? "all written down" : "not written down: \(failed)") + " · " + log.joined(separator: "; "))
        work.async { try? FileManager.default.removeItem(at: d) }        // the whole recording is in History
        return Outcome(text: failed.isEmpty && !joined.isEmpty ? joined : nil, partial: joined, chunks: list.count, failed: failed, log: log)
    }

    // MARK: the measurement without a voice: --chunk-test <audio> [engine] [lang]

    /// plays a recording through the chunker in real time (as a microphone would), then compares the time from "stop" to the
    /// text with the whole file written down the old way
    static func test(_ file: URL, engine: HearEngine) -> Int32 {
        guard let f = try? AVAudioFile(forReading: file),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: f.processingFormat.sampleRate, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { print("cannot read \(file.path)"); return 2 }
        do { try f.read(into: buf) } catch { print("cannot read \(file.path): \(error)"); return 2 }
        _ = fmt
        guard let ch = buf.floatChannelData else { print("not float audio"); return 2 }
        let n = Int(buf.frameLength), rate = f.processingFormat.sampleRate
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
        print(String(format: "CUT AT PAUSES: %.2f s from stop to text (%d pieces%@)", chunked, out?.chunks ?? 0, (out?.failed.isEmpty ?? true) ? "" : ", failed \(out!.failed)"))
        print("  text: " + (out?.text ?? out?.partial ?? "(no cut: the old way)"))
        let w0 = Date()
        let whole = Hear.run(engine, wav: file)
        let wholeSecs = Date().timeIntervalSince(w0)
        print(String(format: "WHOLE FILE (before): %.2f s from stop to text", wholeSecs))
        if case .success(let t) = whole { print("  text: " + t) } else if case .failure(let e) = whole { print("  failed: " + e.message) }
        return 0
    }
}
