// NumberSpaces.swift (v114). Marko, 24.12.2026: "When I read numbers, I pause, I read next number, I pause ... What is typed is
// all numbers without any spaces in between. The pause always means space."
// Measured: Chirp itself writes "938" for "nine, three, eight" inside one piece; our joins and fixes keep every space. Asking it
// always for separate numbers is no way out: on a quiet piece it then invented "1 2 3 ... 20", and a phone number fell into digits.
// So: the words are Chirp's plain answer, always. Only when they hold digits side by side AND the sound has a pause beside a short
// burst of speech is it asked a second time, for the numbers apart with their times. That answer decides one thing alone: at which
// digit of the FIRST text one of his pauses lies. A space goes in there (or takes the place of the mark there); no word and no
// digit is ever added, lost or changed. Other digits, late or no answer: the first text stays as it was.
import Foundation

enum NumberSpaces {
    struct Burst: Equatable { let from: Double, to: Double }                 // speech, in seconds
    struct Number { let digits: String, from: Double, to: Double }
    static let pause = 0.2                                                   // s of quiet that part two bursts (a closed "t" is about 0.1)
    static let features: [String: Any] = ["enableWordTimeOffsets": true, "customPromptConfig": ["customPrompt":
        "Write every number that is spoken on its own as its own number, with a space between numbers. When there is a pause between two numbers never join their digits together."]]

    /// the stretches of speech of a 16 kHz mono 16-bit WAV (44 bytes of header: Ears.wav16)
    static func bursts(_ wav: Data) -> [Burst] {
        guard wav.count > 44 + 640 else { return [] }
        let dbs: [Float] = wav.subdata(in: 44..<wav.count).withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            return stride(from: 0, to: s.count - 319, by: 320).map { i in
                var sum: Float = 0
                for k in i..<(i + 320) { let x = Float(s[k]) / 32768; sum += x * x }
                return 10 * log10(max(sum / 320, 1e-12))
            }
        }
        guard !dbs.isEmpty else { return [] }
        let floor = max(-75, dbs.sorted()[dbs.count / 20]), threshold = min(-35, floor + 10)       // as the Chunker judges
        var runs: [(Int, Int)] = [], i = 0
        while i < dbs.count {
            guard dbs[i] > threshold else { i += 1; continue }
            var j = i
            while j < dbs.count, dbs[j] > threshold { j += 1 }
            if let last = runs.last, Double(i - last.1) * 0.02 < pause - 0.001 { runs[runs.count - 1].1 = j } else { runs.append((i, j)) }
            i = j
        }
        return runs.filter { $0.1 - $0.0 >= 3 }.map { Burst(from: Double($0.0) * 0.02, to: Double($0.1) * 0.02) }
    }

    /// is a second question worth it: digits side by side, and a pause with a short burst (a number) on one side
    static func worth(_ text: String, _ b: [Burst]) -> Bool {
        guard text.range(of: "[0-9][/:.,–-]?[0-9]", options: .regularExpression) != nil else { return false }
        return zip(b, b.dropFirst()).contains { min($0.to - $0.from, $1.to - $1.from) <= 1.0 }
    }

    static func numbers(_ d: Data) -> [Number] {
        func secs(_ v: Any?) -> Double { Double((v as? String ?? "0s").dropLast()) ?? 0 }
        let rs = (json(d)["results"] as? [[String: Any]]) ?? []
        return rs.flatMap { (($0["alternatives"] as? [[String: Any]])?.first?["words"] as? [[String: Any]]) ?? [] }.compactMap { w in
            let n = (w["word"] as? String ?? "").filter { $0.isASCII && $0.isNumber }
            return n.isEmpty ? nil : Number(digits: n, from: secs(w["startOffset"]), to: secs(w["endOffset"]))
        }
    }

    /// `text` with a space at each of his pauses between two digits; nil = the second answer has other digits
    static func spaced(_ text: String, _ said: [Number], _ b: [Burst]) -> String? {
        func digit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        let want = text.filter(digit)
        guard !want.isEmpty, said.map(\.digits).joined().hasPrefix(want) else { return nil }      // (Chirp may add a false number after the end)
        let quiet = zip(b, b.dropFirst()).map { ($0.to + $1.from) / 2 }
        var after = Set<Int>(), n = 0
        for (x, y) in zip(said, said.dropFirst()) {
            n += x.digits.count
            if quiet.contains(where: { $0 > (x.from + x.to) / 2 && $0 < (y.from + y.to) / 2 }) { after.insert(n) }
        }
        let cs = Array(text)
        var out = "", i = 0; n = 0
        while i < cs.count {
            out.append(cs[i])
            if digit(cs[i]) {
                n += 1
                if after.contains(n), i + 1 < cs.count {
                    if digit(cs[i + 1]) { out += " " }
                    else if i + 2 < cs.count, "/:.,-–".contains(cs[i + 1]), digit(cs[i + 2]) { out += " "; i += 1 }
                }
            }
            i += 1
        }
        return out
    }

    static func selfTests() -> [(String, Bool)] {
        func n(_ l: [(String, Double)]) -> [Number] { l.map { Number(digits: $0.0, from: $0.1, to: $0.1 + 0.4) } }
        func b(_ l: [Double]) -> [Burst] { l.map { Burst(from: $0, to: $0 + 0.4) } }
        let three = b([0, 1, 2])
        var wav = Data(count: 44)
        for i in 0..<Int(16000 * 2.4) {                                        // 0.4 s of tone, 0.6 s of quiet, three times
            let t = (Double(i) / 16000).truncatingRemainder(dividingBy: 1)
            withUnsafeBytes(of: Int16(t < 0.4 ? sin(Double(i) * 0.2) * 9000 : 0).littleEndian) { wav.append(contentsOf: $0) }
        }
        let heard = bursts(wav)
        return [("the pauses of a recording are found \(heard.map { ($0.from * 10).rounded() / 10 })", heard.count == 3 && abs(heard[1].from - 1) < 0.05),
                ("numbers with a pause between them stand apart", spaced("938", n([("9", 0), ("3", 1), ("8", 2)]), three) == "9 3 8"),
                ("a mark at a pause becomes a space, a number of two digits stays whole", spaced("5/12/7", n([("5", 0), ("12", 1), ("7", 2)]), three) == "5 12 7"),
                ("a phone number is parted at his pauses alone", spaced("Broj je 0915.", n([("0", 0), ("9", 0.1), ("1", 0.2), ("5", 1)]), b([0, 1])) == "Broj je 091 5."),
                ("a false number after the end adds nothing", spaced("42", n([("4", 0), ("2", 1), ("10", 9)]), b([0, 1])) == "4 2"),
                ("spaces that are there are not doubled", spaced("5, 12 7", n([("5", 0), ("12", 1), ("7", 2)]), three) == "5, 12 7"),
                ("other digits change nothing", spaced("938", n([("9", 0), ("4", 1)]), three) == nil),
                ("asked twice only for digits side by side at a pause", worth("938", three) && !worth("9 3 8", three) && !worth("nine", three)
                    && !worth("1,250 euros", b([0])) && !worth("", []))]
    }
}
