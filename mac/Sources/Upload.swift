// v81 THE SMALL COPY THAT GOES UP (Marko, 15.12.2026: "To record my voice in a full quality, then using FFmpeg, reduce it to
// minimal file size, which is good enough for voice recognition."). The take is recorded and kept lossless at the microphone's
// own rate (Recorder, History); what travels is a lossless mono 16 kHz FLAC file (v81 decision: Opus changed 1.5 to 3 words in 100) made by ffmpeg from that original. Measured on
// 15.12.2026: the uncompressed WAV (32 KB per second of speech) was the slow tail of long takes on a loaded line.
//   ffmpeg: found by its full path, started without a shell, with a time limit.
//   ffmpeg missing or failing: Apple's own AAC encoder; that failing too: the WAV as before. The take always goes through.
// Only the engines proven to take the small file get it (Groq, real calls of 15.12.2026); every other engine gets the WAV.
import AVFoundation
import Foundation

struct Clip {
    let data: Data
    let ext: String            // wav | flac | m4a
    let mime: String
    let label: String          // for the log: "WAV", "Opus 16", "AAC 32"
    static func wav(_ d: Data) -> Clip { Clip(data: d, ext: "wav", mime: "audio/wav", label: "WAV") }
}

enum Upload {
    static let ffmpegPaths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
    static var ffmpeg: String? { ffmpegPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// the switch (no control on screen: `defaults write com.mantra.voicetotext uploadSmall -bool false` sends the WAV again)
    static var on: Bool { UserDefaults.standard.object(forKey: "uploadSmall") == nil ? true : UserDefaults.standard.bool(forKey: "uploadSmall") }
    /// Opus bit rate in kbit/s: the smallest that kept the recognition in the comparison of 15.12.2026 (TAKEOVER, v81)
    static var kbit: Int { let v = UserDefaults.standard.integer(forKey: "uploadKbit"); return (6...64).contains(v) ? v : defaultKbit }
    static let defaultKbit = 24   // (unused since the FLAC default: Opus is not made any more)
    /// takes shorter than this go up as the WAV: starting the encoder costs more than the few kilobytes save
    static let shortest = 2.0

    /// which engines get the small copy
    static func wanted(_ s: EngineSpec) -> Bool { on && s.id.hasPrefix("groq_") }

    /// the copy to send: Opus by ffmpeg from the original file, else AAC by Apple from the 16 kHz samples, else the WAV
    static func small(source: URL, wav: Data, seconds: Double) -> Clip {
        guard seconds >= shortest else { return .wav(wav) }
        let t0 = Date()
        if let d = flac(source, limit: 3 + seconds * 0.1), d.count < wav.count {
            appendLog(String(format: "upload: FLAC 16 kHz mono, %d KB instead of %d KB, encoded in %.2f s", d.count / 1000, wav.count / 1000, Date().timeIntervalSince(t0)))
            return Clip(data: d, ext: "flac", mime: "audio/flac", label: "FLAC")
        }
        if let d = aac(wav16: wav), d.count < wav.count {
            appendLog(String(format: "upload: ffmpeg not used (%@), Apple AAC 32 kbit/s, %d KB instead of %d KB, %.2f s", ffmpeg == nil ? "not installed" : "it failed", d.count / 1000, wav.count / 1000, Date().timeIntervalSince(t0)))
            return Clip(data: d, ext: "m4a", mime: "audio/mp4", label: "AAC 32")
        }
        appendLog("upload: no encoder worked, the WAV goes up as before")
        return .wav(wav)
    }

    /// ffmpeg, full path, no shell, a time limit; nil on any failure
    static func flac(_ source: URL, limit: TimeInterval) -> Data? {
        guard let ff = ffmpeg else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("vox-up-\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: out) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ff)
        p.arguments = ["-nostdin", "-v", "error", "-y", "-i", source.path, "-vn", "-ac", "1", "-ar", "16000",
                       "-c:a", "flac", out.path]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return nil }
        if done.wait(timeout: .now() + limit) == .timedOut { p.terminate(); return nil }
        guard p.terminationStatus == 0, let d = try? Data(contentsOf: out), d.count > 200, d.prefix(4) == Data("fLaC".utf8) else { return nil }
        return d
    }

    /// Apple's encoder: AAC 32 kbit/s in M4A from the 16 kHz mono 16-bit WAV made for the engines; nil on any failure
    static func aac(wav16: Data) -> Data? {
        guard wav16.count > 44 + 3200 else { return nil }
        let n = (wav16.count - 44) / 2
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)), let ch = buf.floatChannelData else { return nil }
        buf.frameLength = AVAudioFrameCount(n)
        wav16.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                let lo = UInt16(raw[44 + i * 2]), hi = UInt16(raw[44 + i * 2 + 1])
                ch[0][i] = Float(Int16(bitPattern: lo | (hi << 8))) / 32768
            }
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("vox-up-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: out) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000]
        do {
            let f = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try f.write(from: buf)
        } catch { return nil }                                   // (the file is closed when `f` leaves the block)
        guard let d = try? Data(contentsOf: out), d.count > 200 else { return nil }
        return d
    }
}
