// ChunkJoin.swift (v128). The pieces of a Chirp take overlap by 2 s (Chunker, mode `clock`): the words both pieces heard are written once.
// The end of one text is laid over the beginning of the next: the longest run of the same words counts, words only one of them has at
// its edge speak against it (they are the halves of cut words). Marks after the last shared word are the later piece's, it knows how the
// sentence goes on. No shared word: both texts stay, only a half word at the cut goes. Measured with tools/vtf/vc20 (private repository).
import Foundation

enum ChunkJoin {
    static func key(_ w: String) -> String { String(w.lowercased().filter { $0.isLetter || $0.isNumber }) }
    /// the marks after the last letter
    static func tail(_ w: String) -> String { String(w.reversed().prefix { !($0.isLetter || $0.isNumber) }.reversed()) }

    /// `most`: how many words the shared sound can hold; `inWord`: he was speaking when `a` ended, its last word may be half a word
    static func two(_ a: String, _ b: String, most: Int = 10, inWord: Bool) -> (text: String, same: Int) {
        func words(_ t: String) -> [String] { t.split(whereSeparator: \.isWhitespace).map(String.init) }
        let A = words(a), B = words(b), KA = A.map(key), KB = B.map(key), head = min(B.count, most)
        guard let end = A.last, !B.isEmpty else { return ((A + B).joined(separator: " "), 0) }
        func same(_ i: Int, _ j: Int) -> Bool {
            if !KA[i].isEmpty, KA[i] == KB[j] { return true }
            return inWord && i == A.count - 1 && KA[i].count >= 3 && KB[j].hasPrefix(KA[i])       // "mic" is the start of "microphones"
        }
        var best: (score: Int, i: Int, j: Int, n: Int)?
        for i in max(0, A.count - most)..<A.count {
            for j in 0..<head {
                var n = 0
                while i + n < A.count, j + n < head, same(i + n, j + n) { n += 1 }
                let score = n * 2 - (A.count - i - n) - j
                if n > 0, score >= 0, score > (best?.score ?? -1) { best = (score, i, j, n) }
            }
        }
        guard let m = best else { return (((inWord && tail(end).isEmpty ? Array(A.dropLast()) : A) + B).joined(separator: " "), 0) }
        let x = m.i + m.n - 1, y = m.j + m.n - 1
        let last = KA[x] == KB[y] ? String(A[x].dropLast(tail(A[x]).count)) + tail(B[y]) : B[y]
        return ((Array(A[..<x]) + [last] + Array(B[(y + 1)...])).joined(separator: " "), m.n)
    }

    /// the texts in order; nil = that piece was not written down (its neighbours are then only put side by side)
    static func all(_ list: [(text: String?, laps: Bool, inWord: Bool)]) -> String {
        var out = "", seams: [Int] = []
        for (n, p) in list.enumerated() {
            let t = (p.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if n > 0, p.laps, !t.isEmpty, !out.isEmpty, !(list[n - 1].text ?? "").isEmpty {
                let j = two(out, t, inWord: p.inWord); out = j.text; seams.append(j.same)
            } else if !t.isEmpty { out += (out.isEmpty ? "" : " ") + t }
        }
        if !seams.isEmpty { appendLog("chunks: words heard twice at each seam, written once: \(seams)") }
        return out
    }

    static func selfTests() -> [(String, Bool)] {
        func j(_ a: String, _ b: String, _ cut: Bool = true) -> String { two(a, b, inWord: cut).text }
        return [
            ("seam: words heard twice stand once, the comma of the later piece", j("The sound check begins in the afternoon.", "check begins in the afternoon, so nobody") == "The sound check begins in the afternoon, so nobody"),
            ("seam: half a word at the cut goes", j("when you can bring the mic", "tell me when you can bring the microphones. After") == "when you can bring the microphones. After"
                && j("U petak u", "večeru. U petak ujutro fotograf") == "U petak ujutro fotograf" && j("store this screen", "screenshot because she") == "store this screenshot because she"
                && j("we are in the ho", "hotel now") == "we are in the hotel now"),
            ("seam: a whole word before a full stop never goes", j("into the big hall.", "My sister will") == "into the big hall. My sister will"),
            ("seam: a word said twice on purpose stays twice", j("it was a very very long", "a very very long day") == "it was a very very long day"),
            ("seam: nothing said in the shared sound: both stay as they are", all([("remove those rocks. And", false, false), ("and let us go", false, false)]) == "remove those rocks. And and let us go"),
            ("seam: a piece not written down breaks no other", all([("one two", false, false), (nil, true, true), ("two three", true, true)]) == "one two two three")]
    }
}
