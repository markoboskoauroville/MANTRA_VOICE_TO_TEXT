// v95 SEND WHILE HE TALKS (Marko, 22.12.2026: "put AssemblyAI at the top", "Assemble AI is working still very slow through
// Vox2Text"). Measured on v94: of the 3 to 10 s after release, all but about 1 s was AssemblyAI's upload, queue and job.
// English: AssemblyAI's live endpoint (sync.assemblyai.com/v1/transcribe/live, at most 120 s a request) gets the voice while it
// is spoken, so at release only the last moment is left. A whole English recording goes to /v1/transcribe (one request, the
// answer in it). Croatian is not in that model: Chunker sends pieces of 15 to 40 s to universal-2. AUTO keeps the old way.
// The recording on disk is never touched: a live request that fails or is late is replaced by its piece from the disk.
// Switch: `defaults write com.mantra.voicetotext sendWhileTalking -bool false` = as v94 (also off with "cut at pauses" off).
import AVFoundation
import Foundation
import Network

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

    /// a whole English recording in one request, ONE try with the key in use and little patience: twice in the tests of v96 this
    /// door stood still for 30 s and then said 504. Whatever goes wrong, the upload and job (over all keys) takes the recording.
    static func whole(_ wav: Data) -> Result<String, EngineError> {
        guard let k = Ring.order(.assemblyai).first else { return .failure(EngineError("no key")) }
        if UserDefaults.standard.integer(forKey: "testDropKeys") > 0 { return .failure(EngineError("connection lost (test)")) }
        var r = request(base, key: k.key)
        r.httpBody = head(["language_codes": ["en"]], mime: "audio/wav") + wav + tail
        switch Ring.Outcome<String>.from(call(r, timeout: 6 + Double(wav.count) / 32000 / 15), text) {
        case .ok(let t): Ring.mark(.assemblyai, k, .ok, "worked", current: true); return .success(t)
        case .fail(let f):
            let v = Classify.verdict(f)
            if [.dead, .noCredit, .cool].contains(v) { Ring.mark(.assemblyai, k, v, f.short, rest: v == .cool ? Classify.rest(f) : nil) }
            return .failure(EngineError(f.short))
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

/// one request of the live endpoint: opened when the voice starts, fed while it goes on, finished at a pause or at release.
/// v96: HTTP/1.1 with a chunked body on a connection of our own. URLSession with a body stream (v95, never installed) got no
/// answer on any test clip, while the same bytes by curl were answered in 0.4 s.
final class LiveRequest {
    let key: KeyEntry
    private let line: NWConnection
    private let queue = DispatchQueue(label: "vox-live")       // resampling, sending and receiving: never on the microphone's queue
    private let answered = DispatchGroup()
    private let resampler: Resampler
    private var answer: Ring.Outcome<String>?                  // written once on `queue`, read after `answered`
    private var got = Data(), over = false, up = 0

    init?(rate: Double) {
        guard let k = Ring.order(.assemblyai).first, let r = Resampler(rate: rate), let url = URL(string: Live.base + "/live"), let host = url.host else { return nil }
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        key = k; resampler = r
        line = NWConnection(host: NWEndpoint.Host(host), port: .https, using: NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp))
        answered.enter()
        line.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed(let e), .waiting(let e): self?.end(status: 0, body: "network: \(e.localizedDescription)", headers: [:])
            default: break
            }
        }
        var h = "POST \(url.path) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n"
        for (n, v) in Live.request(url.absoluteString, key: k.key).allHTTPHeaderFields ?? [:] { h += "\(n): \(v)\r\n" }
        line.start(queue: queue)
        raw(Data((h + "\r\n").utf8))
        raw(LiveRequest.chunk(Live.head(["language_codes": ["en"], "sample_rate": 16000, "channels": 1], mime: "audio/pcm")))
        read()
    }
    deinit { line.stateUpdateHandler = nil; line.cancel(); if !over { answered.leave() } }

    static func chunk(_ d: Data) -> Data { d.isEmpty ? Data() : Data((String(d.count, radix: 16) + "\r\n").utf8) + d + Data("\r\n".utf8) }
    private func raw(_ d: Data) {
        guard !d.isEmpty else { return }
        line.send(content: d, completion: .contentProcessed { [weak self] e in if e == nil { self?.up += d.count } })     // refused in the middle: the answer is waiting
    }
    func send(_ s: [Float]) { queue.async { [self] in if !over { raw(LiveRequest.chunk(resampler.push(s))) } } }
    func finish() {
        queue.async { [self] in
            if !over { raw(LiveRequest.chunk(resampler.push([], last: true)) + LiveRequest.chunk(Live.tail) + Data("0\r\n\r\n".utf8)) }
        }
    }
    func cancel() { queue.async { [self] in end(status: 0, body: "network: cancelled", headers: [:]) } }

    private func read() {
        line.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] d, _, done, err in
            guard let self, !self.over else { return }
            if let d { self.got += d }
            if let a = LiveRequest.parse(self.got, closed: done || err != nil) { self.end(status: a.status, body: a.body, headers: a.headers) }
            else if done || err != nil { self.end(status: 0, body: "network: the connection was closed", headers: [:]) }
            else { self.read() }
        }
    }
    private func end(status: Int, body: String, headers: [AnyHashable: Any]) {          // on `queue`
        guard !over else { return }
        over = true
        answer = Ring.Outcome<String>.from((status, Data(body.utf8), headers, status == 0 ? body : nil), Live.text)
        line.cancel()
        answered.leave()
    }

    /// a whole HTTP/1.1 answer (by length, by chunks, or up to the end of the connection); nil = more is to come
    static func parse(_ d: Data, closed: Bool) -> (status: Int, headers: [AnyHashable: Any], body: String)? {
        guard let gap = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: d[d.startIndex..<gap.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = head[0].split(separator: " ")
        guard first.count > 1, let status = Int(first[1]) else { return nil }
        var h: [String: String] = [:]
        for l in head.dropFirst() { if let c = l.firstIndex(of: ":") { h[l[..<c].lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces) } }
        var rest = Data(d[gap.upperBound...])
        if status == 100 { return parse(rest, closed: closed) }
        if (h["transfer-encoding"] ?? "").lowercased().contains("chunked") {
            var body = Data()
            while let nl = rest.range(of: Data("\r\n".utf8)) {
                let size = String(decoding: rest[rest.startIndex..<nl.lowerBound], as: UTF8.self).split(separator: ";").first.flatMap { Int($0, radix: 16) } ?? 0
                if size == 0 { return (status, h, String(decoding: body, as: UTF8.self)) }
                guard rest.distance(from: nl.upperBound, to: rest.endIndex) >= size + 2 else { return nil }
                body += rest[nl.upperBound..<(nl.upperBound + size)]
                rest = Data(rest[(nl.upperBound + size + 2)...])
            }
            return nil
        }
        if let n = h["content-length"].flatMap({ Int($0) }) { return rest.count >= n ? (status, h, String(decoding: rest.prefix(n), as: UTF8.self)) : nil }
        return closed ? (status, h, String(decoding: rest, as: UTF8.self)) : nil
    }

    /// the words, or why not; a key that was refused is put to rest as in the ring, so the next request takes the next one
    func wait() -> Result<String, EngineError> {
        let patience = queue.sync { up } == 0 ? 1 : Live.patience        // the line never opened: straight to the disk copy
        guard answered.wait(timeout: .now() + patience) == .success, let a = answer else {
            defer { cancel() }
            return .failure(EngineError(String(format: "no answer in %.0f s, %d KB sent, line %@", patience, up / 1000, "\(line.state)")))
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
    /// v98: `after`: ms the app still waited after the paste before it put his clipboard back (the text is already in the box)
    static func line(_ t: Take, after: Int = 0) -> String {
        "stages (\(t.engine) \(t.lang)): closing the recording \(t.closing), words \(t.words), corrections \(t.text), typing \(t.typing), release to typed \(t.total) ms"
            + (after > 0 ? " (then the clipboard put back, \(after) ms)" : "")
    }
    static func add(_ t: Take, after: Int = 0) {
        appendLog(line(t, after: after))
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
