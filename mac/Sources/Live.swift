// v95 SEND WHILE HE TALKS (Marko, 22.12.2026: "put AssemblyAI at the top", "Assemble AI is working still very slow through
// Vox2Text"). Measured on v94: of the 3 to 10 s after release, all but about 1 s was AssemblyAI's upload, queue and job.
// English: AssemblyAI's live endpoint (sync.assemblyai.com/v1/transcribe/live, at most 120 s a request) gets the voice while it
// is spoken, so at release only the last moment is left. A whole English recording goes to /v1/transcribe (one request, the
// answer in it). Croatian is not in that model: Chunker sends pieces of 15 to 40 s to universal-2. AUTO keeps the old way.
// The recording on disk is never touched: a live request that fails or is late is replaced by its piece from the disk.
// Switch: `defaults write com.mantra.voicetotext sendWhileTalking -bool false` = as v94 (also off with "cut at pauses" off).
import AVFoundation
import Foundation

enum Live {
    static var on: Bool { UserDefaults.standard.object(forKey: "sendWhileTalking") as? Bool ?? true }
    static let base = "https://sync.assemblyai.com/v1/transcribe"
    static let patience: TimeInterval = 4             // after the end of the voice; the slowest of 15 measured was 0.9 s
    static let boundary = "----vox-to-txt-live"
    static let tail = Data("\r\n--\(boundary)--\r\n".utf8)

    /// the config part must come before the audio part
    static func head(_ config: [String: Any], mime: String) -> Data {
        let c = String(data: Adapters.jsonBody(config), encoding: .utf8) ?? "{}"
        return Data(("--\(boundary)\r\nContent-Disposition: form-data; name=\"config\"\r\nContent-Type: application/json\r\n\r\n\(c)\r\n"
            + "--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"audio\"\r\nContent-Type: \(mime)\r\n\r\n").utf8)
    }
    static func request(_ url: String, key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "Authorization")
        r.setValue("universal-3-6-pro", forHTTPHeaderField: "X-AAI-Model")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.setValue("VoiceToTextMantra/\(appVersion) (macOS)", forHTTPHeaderField: "User-Agent")
        return r
    }
    static func text(_ d: Data) -> String? { (json(d)["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// a whole English recording in one request, over the keys as every engine
    static func whole(_ wav: Data) -> Result<String, EngineError> {
        Ring.run(.assemblyai) { key -> Ring.Outcome<String> in
            var r = request(base, key: key)
            r.httpBody = head(["language_codes": ["en"]], mime: "audio/wav") + wav + tail
            return .from(call(r, timeout: 40), text)
        }
    }
}

/// the microphone's samples to 16 kHz 16-bit mono, piece by piece, with the filter's state kept between the calls
final class Resampler {
    private let from: AVAudioFormat, to: AVAudioFormat, conv: AVAudioConverter
    init?(rate: Double) {
        guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let t = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let c = AVAudioConverter(from: f, to: t) else { return nil }
        from = f; to = t; conv = c
    }
    func push(_ s: [Float], last: Bool = false) -> Data {
        guard let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(max(s.count, 1))),
              let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(s.count) * 16000 / from.sampleRate) + 4096) else { return Data() }
        input.frameLength = AVAudioFrameCount(s.count)
        if let ch = input.floatChannelData { s.withUnsafeBufferPointer { b in if let p = b.baseAddress { ch[0].update(from: p, count: s.count) } } }
        var given = s.isEmpty
        var err: NSError?
        conv.convert(to: output, error: &err) { _, status in
            if given { status.pointee = last ? .endOfStream : .noDataNow; return nil }
            given = true; status.pointee = .haveData; return input
        }
        guard output.frameLength > 0, let p = output.int16ChannelData else { return Data() }
        return Data(bytes: p[0], count: Int(output.frameLength) * 2)
    }
}

/// one request of the live endpoint: opened when the voice starts, fed while it goes on, finished at a pause or at release
final class LiveRequest {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
    let key: KeyEntry
    private let out: OutputStream
    private let queue = DispatchQueue(label: "vox-live")       // the writes may wait for the line: never on the microphone's queue
    private let answered = DispatchGroup()
    private let resampler: Resampler
    private var task: URLSessionDataTask?
    private var answer: Ring.Outcome<String>?
    private var broken = false                                  // only on `queue`

    init?(rate: Double) {
        guard let k = Ring.order(.assemblyai).first, let r = Resampler(rate: rate) else { return nil }
        var i: InputStream?, o: OutputStream?
        Stream.getBoundStreams(withBufferSize: 1 << 18, inputStream: &i, outputStream: &o)
        guard let i, let o else { return nil }
        key = k; out = o; resampler = r
        var req = Live.request(Live.base + "/live", key: k.key)
        req.httpBodyStream = i
        answered.enter()
        let bell = answered                                     // left even when nobody waits any more
        task = LiveRequest.session.dataTask(with: req) { [weak self] data, resp, err in
            let h = resp as? HTTPURLResponse
            self?.answer = Ring.Outcome<String>.from((h?.statusCode ?? 0, data ?? Data(), h?.allHeaderFields ?? [:], err?.localizedDescription), Live.text)
            bell.leave()
        }
        out.open()
        task?.resume()
        write(Live.head(["language_codes": ["en"], "sample_rate": 16000, "channels": 1], mime: "audio/pcm"))
    }
    deinit { task?.cancel() }

    private func write(_ make: @autoclosure @escaping () -> Data) {
        queue.async { [self] in
            guard !broken else { return }
            let d = make()
            d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                var at = 0
                while at < d.count {
                    let n = out.write(p + at, maxLength: d.count - at)
                    if n <= 0 { broken = true; return }
                    at += n
                }
            }
        }
    }
    func send(_ s: [Float]) { let r = resampler; write(r.push(s)) }
    func finish() {
        let r = resampler
        write(r.push([], last: true) + Live.tail)
        queue.async { [self] in out.close() }
    }
    func cancel() { task?.cancel(); queue.async { [self] in broken = true; out.close() } }

    /// the words, or why not; a key that was refused is put to rest as in the ring, so the next request takes the next one
    func wait() -> Result<String, EngineError> {
        guard answered.wait(timeout: .now() + Live.patience) == .success, let a = answer else {
            cancel()
            return .failure(EngineError(String(format: "no answer in %.0f s", Live.patience)))
        }
        if UserDefaults.standard.integer(forKey: "testDropKeys") > 0 { return .failure(EngineError("connection lost (test)")) }
        switch a {
        case .ok(let t): Ring.mark(.assemblyai, key, .ok, "worked", current: true); return .success(t)
        case .fail(let f):
            let v = Classify.verdict(f)
            if [.dead, .noCredit, .cool].contains(v) { Ring.mark(.assemblyai, key, v, f.short, rest: v == .cool ? Classify.rest(f) : nil) }
            return .failure(EngineError("\(Ring.name(.assemblyai, key)) \(v.rawValue): \(f.short)"))
        }
    }
}

/// v95: where the time goes from the release of the key to the text in the box, take by take (ms), medians in Statistics
enum Stages {
    struct Take: Codable { let lang: String; let engine: String; let closing, words, text, typing: Int; var total: Int { closing + words + text + typing } }
    private static let key = "takeStages", lock = NSLock()
    static func all() -> [Take] { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Take].self, from: $0) } ?? [] }
    static func add(_ t: Take) {
        appendLog("stages (\(t.engine) \(t.lang)): closing the recording \(t.closing), words \(t.words), corrections \(t.text), typing \(t.typing), release to typed \(t.total) ms")
        lock.lock(); defer { lock.unlock() }
        if let d = try? JSONEncoder().encode(Array((all() + [t]).suffix(60))) { UserDefaults.standard.set(d, forKey: key) }
    }
    static func median(_ v: [Int]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : Double(s[(s.count - 1) / 2] + s[s.count / 2]) / 2000 }
    static func lines(_ takes: [Take] = all()) -> [String] {
        [("en", "English"), ("hr", "Croatian"), ("auto", "Auto")].compactMap { l, name in
            let t = Array(takes.filter { $0.lang == l }.suffix(20))
            guard !t.isEmpty else { return nil }
            return String(format: "%@, release to typed: %.1f s (middle of the last %d; closing the recording %.1f, words %.1f, corrections %.1f, typing %.1f)",
                          name, median(t.map(\.total)), t.count, median(t.map(\.closing)), median(t.map(\.words)), median(t.map(\.text)), median(t.map(\.typing)))
        }
    }
}
