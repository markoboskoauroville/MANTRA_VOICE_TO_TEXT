// v112 THE ALARM LOG (Marko, 23.12.2026: "ALSO BUILT IN ALARM WHICH WRITES A LOG IF TRANSCRIPTION IS TAKING TOO LONG OR FAILS SO FOR
// NEXT BUILD YOU CAN FIX BUG AND IMPROVE APP"). A log only: no notice, no sound. One line per take that was slow or failed.
// Waited = from the release of the key until the text is ready to be typed (the words and the correction).
import AVFoundation

enum WaitAlarm {
    /// Measured 23.12.2026 on his last 60 takes: words median 1.3 s, 95 % within 5.1 s; over 10 s from release to typed: one (49.9 s).
    static let limit: TimeInterval = 10
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/voice-to-text-mantra-alarm.log")

    static func line(at: Date, take: String, model: String, audio: Double, waited: Double, what: String) -> String {
        let f = ISO8601DateFormatter(); f.timeZone = .current
        let one = what.components(separatedBy: .newlines).joined(separator: " ")
        return f.string(from: at) + String(format: " | take %@ | model %@ | audio %.1f s | waited %.1f s | %@", take, model, audio, waited, one)
    }

    static func write(_ line: String, to file: URL = WaitAlarm.file) {
        let d = Data((line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: file) }
    }

    static func seconds(_ audio: URL) -> Double {
        guard let f = try? AVAudioFile(forReading: audio), f.fileFormat.sampleRate > 0 else { return 0 }
        return Double(f.length) / f.fileFormat.sampleRate
    }

    /// One take being waited for. It writes at most one line, whichever way the take ends.
    final class Watch {
        private let take: String, model: String, audio: Double, since: Date, limit: TimeInterval, file: URL
        private let lock = NSLock()
        private var wordsAt: Date?, done = false, cancelled = false

        init(take: String, model: String, audio: Double, since: Date, limit: TimeInterval = WaitAlarm.limit, file: URL = WaitAlarm.file) {
            self.take = take; self.model = model; self.audio = audio; self.since = since; self.limit = limit; self.file = file
        }

        /// the words are there, the correction begins
        func words() { lock.lock(); wordsAt = Date(); lock.unlock() }

        /// the text is ready, or the take failed
        func end(error: String? = nil) {
            lock.lock(); defer { lock.unlock() }
            guard !done else { return }
            done = true
            if let error { put(error) } else if !cancelled && waited > limit { put("slow (\(split))") }
        }

        /// Esc: after the limit he gave up on a slow take; before it, only a failure still counts
        func cancel() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true
            if !done && waited > limit { done = true; put("slow, cancelled with Esc (\(split))") }
        }

        private var waited: TimeInterval { Date().timeIntervalSince(since) }
        private var split: String {
            guard let w = wordsAt else { return "still waiting for the words" }
            return String(format: "words %.1f s, correction %.1f s", w.timeIntervalSince(since), Date().timeIntervalSince(w))
        }
        private func put(_ what: String) {
            WaitAlarm.write(WaitAlarm.line(at: Date(), take: take, model: model, audio: audio, waited: waited, what: what), to: file)
        }
    }

    // MARK: --selftest (its own file, fake models)
    static func selfTests() -> [(String, Bool)] {
        /// a take heard by `model`, with a limit of 0.2 s; the lines it left
        func lines(esc: Bool = false, _ model: () -> Result<String, EngineError>) -> [String] {
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("vox-alarm-\(UUID().uuidString).log")
            defer { try? FileManager.default.removeItem(at: f) }
            let w = Watch(take: "T-1", model: "Fake EN", audio: 4.2, since: Date(), limit: 0.2, file: f)
            let r = model()
            if esc { w.cancel() }
            switch r {
            case .success: w.words(); w.end()
            case .failure(let e): w.end(error: e.message)
            }
            w.end()                                                   // a second end writes nothing
            return ((try? String(contentsOf: f, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        func full(_ l: [String], _ what: String) -> Bool {
            guard l.count == 1 else { return false }
            let p = l[0].components(separatedBy: " | ")
            return p.count == 6 && ISO8601DateFormatter().date(from: p[0]) != nil && p[1] == "take T-1" && p[2] == "model Fake EN"
                && p[3] == "audio 4.2 s" && p[4].hasPrefix("waited 0.") && p[5].hasPrefix(what)
        }
        let late = { () -> Result<String, EngineError> in Thread.sleep(forTimeInterval: 0.3); return .success("words") }
        return [("alarm: a model that answers late writes one line with every field", full(lines(late), "slow (words 0.")),
                ("alarm: a model that fails writes one line with the error text", full(lines { .failure(EngineError("no answer\nfrom the fake")) }, "no answer from the fake")),
                ("alarm: late and failed is one line, the error", full(lines { _ = late(); return .failure(EngineError("timed out")) }, "timed out")),
                ("alarm: Esc on a late one is one line", full(lines(esc: true, late), "slow, cancelled with Esc")),
                ("alarm: a quick answer, or a quick one he cancels, writes nothing", lines { .success("words") }.isEmpty && lines(esc: true) { .success("words") }.isEmpty)]
    }
}
