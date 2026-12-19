// Marko's own dictionary: Words | Emails | Names (v82, 19.12.2026).
//
// Marko, 19.12.2026: "It needs to have in menu one item called dictionary. Inside the dictionary I have dictionary of my words
// so they are corrected automatically if something is misspelled. And also the same menu has two tabs. Words and emails, and
// when I type my emails there, and if I'm dictating my emails, first is checked is something similar what I dictated in that
// list, and then the right email is written there. And the third tab is names, first name, last name ..."
//
// ONE module of pure functions, run on the transcribed text AFTER the engine and BEFORE typing at the cursor, for every engine
// (Corrections.after). Foundation only, so the logic and the JSON format can be ported 1:1 to TTT (the Android twin, not
// changed now). The type is called PersonalDictionary: Swift already owns the name Dictionary.
//
// The three rules:
//   WORDS  heard -> written. Whole words and whole phrases only, case-insensitive on the heard side, the written side exactly
//          as typed; the longest phrase wins; one pass, so a written form is never corrected again.
//   EMAILS a dictated address arrives in many shapes ("jana dot novak at example dot community"): spoken forms are
//          normalised (at / et / monkey / majmun, dot / točka, underscore, dash), the candidate is compared with every
//          address in the list (edit distance, local part weighted double) and a close match is written exactly as listed.
//          No close match: left as dictated.
//   NAMES  first + last name. A pair of words that is the listed name (any case), a near miss of it (both words capitalised)
//          or sounds like it is written with the list's spelling. A single first or last name alone only when it is close
//          and capitalised, or follows a title; ordinary lower-case words are never turned into names.
import Foundation

struct DictWord: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var heard: [String]
    var written: String
    var on: Bool = true
    var seed: Bool = false
}
struct DictEmail: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var address: String
    var on: Bool = true
    var seed: Bool = false
}
struct DictName: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var first: String
    var last: String
    var on: Bool = true
    var seed: Bool = false
}
struct DictionaryData: Codable, Equatable {
    var version: Int = 1
    var words: [DictWord] = []
    var emails: [DictEmail] = []
    var names: [DictName] = []
}
/// one change the dictionary made (for the Try it field and for History: original beside corrected)
struct DictChange: Equatable {
    enum Kind: String { case word, email, name }
    var kind: Kind
    var from: String
    var to: String
    var entry: String   // id of the entry that did it
}

enum PersonalDictionary {
    // MARK: text helpers
    static func fold(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("č", "c"), ("ć", "c"), ("š", "s"), ("ž", "z"), ("đ", "d")] { t = t.replacingOccurrences(of: a, with: b) }
        return t.folding(options: .diacriticInsensitive, locale: nil)
    }
    static func isLetter(_ c: Character) -> Bool { c.isLetter || c.isNumber }
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[y.count]
    }
    /// a small phonetic key: ph=f, ck=k, c before a/o/u=k, y=i, vowels after the first letter dropped, doubles collapsed
    static func phonetic(_ s: String) -> String {
        var t = fold(s).filter { $0.isLetter }
        for (a, b) in [("ph", "f"), ("ck", "k"), ("ch", "h"), ("sh", "s"), ("dj", "d"), ("w", "v"), ("y", "i"), ("q", "k"), ("x", "ks")] { t = t.replacingOccurrences(of: a, with: b) }
        var out = "", prev: Character? = nil
        for (i, c) in t.enumerated() {
            if i > 0 && "aeiou".contains(c) { continue }
            if c == "c" { out.append("k"); prev = "k"; continue }
            if c == prev { continue }
            out.append(c); prev = c
        }
        return out
    }
    static func capitalised(_ w: String) -> Bool { w.first.map { $0.isUppercase } ?? false }

    struct Tok { var text: String; var range: Range<String.Index> }
    /// words (letters and digits, inner ' and - kept) with their place in the text
    static func tokens(_ s: String) -> [Tok] {
        var out: [Tok] = [], i = s.startIndex
        while i < s.endIndex {
            if isLetter(s[i]) {
                var j = i
                while j < s.endIndex {
                    if isLetter(s[j]) { j = s.index(after: j); continue }
                    if (s[j] == "'" || s[j] == "’" || s[j] == "-"), s.index(after: j) < s.endIndex, isLetter(s[s.index(after: j)]) { j = s.index(after: j); continue }
                    break
                }
                out.append(Tok(text: String(s[i..<j]), range: i..<j)); i = j
            } else { i = s.index(after: i) }
        }
        return out
    }
    /// are two neighbouring tokens separated by nothing but blanks?
    static func adjacent(_ s: String, _ a: Tok, _ b: Tok) -> Bool {
        s[a.range.upperBound..<b.range.lowerBound].allSatisfy { $0 == " " || $0 == "\t" || $0 == "\u{A0}" }
    }

    /// the text with the given places replaced (built from the original, so no index is used after an edit)
    static func splice(_ s: String, _ edits: [(range: Range<String.Index>, to: String)]) -> String {
        var out = "", at = s.startIndex
        for e in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where e.range.lowerBound >= at {
            out += s[at..<e.range.lowerBound]; out += e.to; at = e.range.upperBound
        }
        return out + s[at...]
    }

    // MARK: apply
    /// the whole walk: emails (their text is parked so the others cannot touch it), names, words
    static func apply(_ text: String, _ d: DictionaryData) -> (text: String, changes: [DictChange]) {
        guard !text.isEmpty else { return (text, []) }
        var changes: [DictChange] = []
        var parked: [String] = []
        var body = emails(text, d.emails.filter { $0.on }, &changes) { parked.append($0); return "\u{E000}\(parked.count - 1)\u{E001}" }
        body = names(body, d.names.filter { $0.on }, &changes)
        body = words(body, d.words.filter { $0.on }, &changes)
        for (i, p) in parked.enumerated() { body = body.replacingOccurrences(of: "\u{E000}\(i)\u{E001}", with: p) }
        return (body, changes)
    }

    // MARK: WORDS
    static func words(_ text: String, _ list: [DictWord], _ changes: inout [DictChange]) -> String {
        struct Hit { var range: Range<String.Index>; var written: String; var entry: String; var size: Int }
        var hits: [Hit] = []
        let toks = tokens(text)
        for w in list {
            for h in w.heard {
                let parts = tokens(h).map { fold($0.text) }
                guard !parts.isEmpty, !w.written.isEmpty, parts.count <= toks.count else { continue }
                for i in 0...(toks.count - parts.count) {
                    var ok = true
                    for k in 0..<parts.count {
                        if fold(toks[i + k].text) != parts[k] || (k > 0 && !adjacent(text, toks[i + k - 1], toks[i + k])) { ok = false; break }
                    }
                    if ok { hits.append(Hit(range: toks[i].range.lowerBound..<toks[i + parts.count - 1].range.upperBound, written: w.written, entry: w.id, size: parts.count)) }
                }
            }
        }
        // longest phrase first, then the earliest; no overlaps
        hits.sort { $0.size != $1.size ? $0.size > $1.size : $0.range.lowerBound < $1.range.lowerBound }
        var taken: [Hit] = []
        for h in hits where !taken.contains(where: { $0.range.overlaps(h.range) }) { taken.append(h) }
        var edits: [(range: Range<String.Index>, to: String)] = []
        for h in taken.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let was = String(text[h.range])
            if was == h.written { continue }
            edits.append((h.range, h.written))
            changes.append(DictChange(kind: .word, from: was, to: h.written, entry: h.entry))
        }
        return splice(text, edits)
    }

    // MARK: EMAILS
    static let connectors: Set<String> = ["at", "et", "monkey", "majmun", "@"]
    static let dotWords: Set<String> = ["dot", "točka", "tocka", "."]
    static func spoken(_ w: String) -> String {
        let l = w.lowercased()
        if connectors.contains(l) { return "@" }
        if dotWords.contains(l) { return "." }
        if l == "underscore" || l == "podvlaka" { return "_" }
        if l == "dash" || l == "hyphen" || l == "minus" || l == "crtica" { return "-" }
        return l
    }

    static let quotesOpen = "(\"'«“", quotesEnd = ".,;:!?)\"'»”"

    /// a dictated address in the text (spoken or typed) becomes the listed address; each one is parked behind a placeholder
    /// so the Words and Names rules cannot touch it
    static func emails(_ text: String, _ list: [DictEmail], _ changes: inout [DictChange], park: (String) -> String) -> String {
        guard !list.isEmpty else { return text }
        let known: [(DictEmail, String)] = list.map { ($0, $0.address.lowercased()) }
        // blank-separated chunks with their place
        var chunks: [(text: String, range: Range<String.Index>)] = []
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isWhitespace { i = text.index(after: i); continue }
            var j = i
            while j < text.endIndex, !text[j].isWhitespace { j = text.index(after: j) }
            chunks.append((String(text[i..<j]), i..<j)); i = j
        }
        /// the chunk without the quote before it and the sentence punctuation after it, with its place
        func core(_ c: (text: String, range: Range<String.Index>)) -> (text: String, range: Range<String.Index>) {
            var lo = c.range.lowerBound, hi = c.range.upperBound
            while lo < hi, quotesOpen.contains(text[lo]) { lo = text.index(after: lo) }
            while lo < hi, quotesEnd.contains(text[text.index(before: hi)]) { hi = text.index(before: hi) }
            return (String(text[lo..<hi]), lo..<hi)
        }
        var edits: [(range: Range<String.Index>, to: String)] = []
        var k = 0
        while k < chunks.count {
            let low = core(chunks[k]).text.lowercased()
            let literal = low.contains("@") && low != "@"
            guard literal || connectors.contains(low) else { k += 1; continue }
            let maxBefore = literal ? 0 : 5, maxAfter = literal ? 0 : 7
            var best: (cost: Int, before: Int, after: Int, entry: DictEmail)? = nil
            for b in 0...maxBefore where k - b >= 0 && (literal || b > 0) {
                for a in 0...maxAfter where k + a < chunks.count {
                    var pieces: [String] = []
                    var broken = false
                    for n in (k - b)...(k + a) {
                        let first = n == k - b, last = n == k + a
                        var s = chunks[n].text
                        if first || last { s = core(chunks[n]).text }
                        // a comma or full stop inside the run ends the address
                        if !last, let l = s.last, ",;:!?".contains(l) { broken = true; break }
                        pieces.append(s)
                    }
                    if broken { continue }
                    let norm = pieces.map { spoken($0) }.joined()
                    guard norm.filter({ $0 == "@" }).count == 1, let at = norm.firstIndex(of: "@") else { continue }
                    let local = String(norm[..<at]), domain = String(norm[norm.index(after: at)...])
                    guard !local.isEmpty, domain.contains(".") || a > 0 else { continue }
                    for (e, addr) in known {
                        let pa = addr.split(separator: "@", maxSplits: 1).map(String.init)
                        guard pa.count == 2 else { continue }
                        let dl = distance(fold(local), fold(pa[0])), dd = distance(fold(domain), fold(pa[1]))
                        let cost = dl * 2 + dd
                        guard dl <= max(2, pa[0].count / 5), cost <= max(4, addr.count / 3) else { continue }
                        // cheaper wins; on a tie the longer reading (more of what he said)
                        if let cur = best, !(cost < cur.cost || (cost == cur.cost && b + a > cur.before + cur.after)) { continue }
                        best = (cost, b, a, e)
                    }
                }
            }
            if let best {
                let lo = core(chunks[k - best.before]).range.lowerBound, hi = core(chunks[k + best.after]).range.upperBound
                let was = String(text[lo..<hi])
                if was != best.entry.address { changes.append(DictChange(kind: .email, from: was, to: best.entry.address, entry: best.entry.id)) }
                edits.append((lo..<hi, park(best.entry.address)))
                k += best.after + 1
            } else { k += 1 }
        }
        // v84: an address heard WITHOUT the at sign ("Jana.Novak.Exampl.Community": the engine wrote the at as a dot, or he said nothing there):
        // a run of words that starts like a listed local part and ends like its domain, all letters compared without the dots
        func inEdit(_ r: Range<String.Index>) -> Bool { edits.contains { $0.range.overlaps(r) } }
        for k in 0..<chunks.count {
            let first = core(chunks[k])
            guard !inEdit(first.range), first.text.contains(where: { $0.isLetter }) else { continue }
            var best: (cost: Int, a: Int, entry: DictEmail)? = nil
            for a in 0...5 where k + a < chunks.count {
                var raw = ""
                var broken = false
                for n in k...(k + a) {
                    let c: (text: String, range: Range<String.Index>) = n == k || n == k + a ? core(chunks[n]) : chunks[n]
                    if n < k + a, let l = c.text.last, ",;:!?".contains(l) { broken = true; break }
                    if inEdit(c.range) { broken = true; break }
                    raw += spoken(c.text)
                }
                if broken { break }
                let run = fold(raw).filter { isLetter($0) }
                for (e, addr) in known {
                    let pa = addr.split(separator: "@", maxSplits: 1).map(String.init)
                    guard pa.count == 2 else { continue }
                    let lp = fold(pa[0]).filter { isLetter($0) }, dm = fold(pa[1]).filter { isLetter($0) }
                    guard lp.count >= 5, run.count > lp.count + 2 else { continue }
                    let head = String(run.prefix(lp.count)), rest = String(run.dropFirst(lp.count))
                    let dl = distance(head, lp), dd = distance(rest, dm)
                    guard dl <= 1, dd <= max(3, dm.count / 3), rest.count >= 4 else { continue }
                    let cost = dl * 2 + dd
                    if let cur = best, !(cost < cur.cost || (cost == cur.cost && a > cur.a)) { continue }
                    best = (cost, a, e)
                }
            }
            if let best {
                let lo = core(chunks[k]).range.lowerBound, hi = core(chunks[k + best.a]).range.upperBound
                let was = String(text[lo..<hi])
                if was != best.entry.address { changes.append(DictChange(kind: .email, from: was, to: best.entry.address, entry: best.entry.id)) }
                edits.append((lo..<hi, park(best.entry.address)))
            }
        }
        return splice(text, edits)
    }

    // MARK: NAMES
    static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "professor", "sir", "gospodin", "gospođa", "gospodja", "gđa", "g", "doktor", "profesor"]
    static func close(_ a: String, _ b: String) -> Bool {
        let x = fold(a), y = fold(b)
        if x == y { return true }
        let d = distance(x, y), n = min(x.count, y.count)
        return n >= 3 && d <= (n >= 6 ? 2 : 1)
    }
    static func names(_ text: String, _ list: [DictName], _ changes: inout [DictChange]) -> String {
        guard !list.isEmpty else { return text }
        let toks = tokens(text)
        var edits: [(range: Range<String.Index>, to: String)] = []
        var used = Set<Int>()
        // pairs first: the name, a near miss with both words capitalised, or the same sound
        if toks.count >= 2 {
            for i in 0..<(toks.count - 1) where adjacent(text, toks[i], toks[i + 1]) && !used.contains(i) {
                let a = toks[i].text, b = toks[i + 1].text
                for n in list {
                    let exact = fold(a) == fold(n.first) && fold(b) == fold(n.last)
                    let caps = capitalised(a) && capitalised(b) && a.count >= 3 && b.count >= 3
                    let fuzzy = caps && close(a, n.first) && close(b, n.last)
                    let sound = caps && phonetic(a) == phonetic(n.first) && phonetic(b) == phonetic(n.last)
                    guard exact || fuzzy || sound else { continue }
                    let to = "\(n.first) \(n.last)"
                    let range = toks[i].range.lowerBound..<toks[i + 1].range.upperBound
                    let was = String(text[range])
                    if was != to { edits.append((range, to)); changes.append(DictChange(kind: .name, from: was, to: to, entry: n.id)) }
                    used.insert(i); used.insert(i + 1)
                    break
                }
            }
        }
        // a single name: close (or the same) and capitalised, or after a title / his first name; a first name alone only capitalised
        for (i, t) in toks.enumerated() where !used.contains(i) && t.text.count >= 4 {
            let after = i > 0 && adjacent(text, toks[i - 1], t) && (titles.contains(fold(toks[i - 1].text)) || list.contains { fold($0.first) == fold(toks[i - 1].text) })
            guard capitalised(t.text) || after else { continue }
            var done = false
            for n in list where !done {
                for (target, isLast) in [(n.first, false), (n.last, true)] where target.count >= 4 && !done {
                    if !isLast && !capitalised(t.text) { continue }
                    let same = fold(t.text) == fold(target)
                    let near = t.text.count >= 5 && target.count >= 5 && distance(fold(t.text), fold(target)) == 1
                    guard same || near else { continue }
                    done = true
                    if t.text != target { edits.append((t.range, target)); changes.append(DictChange(kind: .name, from: t.text, to: target, entry: n.id)) }
                }
            }
        }
        return splice(text, edits)
    }

    // MARK: seeds
    /// what we already know of him: his name and the notes of memory dictation-matt-not-mathematics
    /// his own addresses are NOT in this public source: they come from `dictionary-seed-private.json` (same format as the
    /// dictionary, put into the support folder from his private files); with no such file the Emails list starts empty
    static var privateSeed: URL { appSupport.appendingPathComponent("dictionary-seed-private.json") }
    static func seed(privateFile: URL? = nil) -> DictionaryData {
        var d = baseSeed()
        if let raw = try? Data(contentsOf: privateFile ?? privateSeed), let extra = try? JSONDecoder().decode(DictionaryData.self, from: raw) {
            d = merged(d, with: extra)
            for i in d.emails.indices { d.emails[i].seed = true }
        }
        return d
    }
    static func baseSeed() -> DictionaryData {
        DictionaryData(
            words: [
                DictWord(heard: ["mathematics", "maths", "peacock", "matt peacock", "matt pocock", "math pocock", "maths pocock", "mathematics pocock"], written: "Matt Pocock", seed: true),
                DictWord(heard: ["math"], written: "Matt Pocock", on: false, seed: true),
                DictWord(heard: ["five icon", "fave icon", "5 icon"], written: "favicon", seed: true),
                DictWord(heard: ["telmux", "termix"], written: "Termux", seed: true),
                DictWord(heard: ["claude fable", "claude-fable"], written: "Cloudflare", seed: true),
            ],
            names: [
                DictName(first: "Marko", last: "Bosko", seed: true),
                DictName(first: "Matt", last: "Pocock", seed: true),
            ])
    }

    // MARK: the JSON store (one file in the support folder; exportable, importable)
    static var file: URL { appSupport.appendingPathComponent("dictionary.json") }
    static let lock = NSLock()
    static var cache: DictionaryData?

    static func load(from url: URL? = nil) -> DictionaryData {
        let u = url ?? file
        if let raw = try? Data(contentsOf: u), let d = try? JSONDecoder().decode(DictionaryData.self, from: raw) { return d }
        let s = seed()
        if FileManager.default.fileExists(atPath: u.path) {
            // a damaged file is kept aside, never overwritten silently
            try? FileManager.default.moveItem(at: u, to: u.deletingLastPathComponent().appendingPathComponent("dictionary.damaged.json"))
        }
        save(s, to: u)
        return s
    }
    @discardableResult static func save(_ d: DictionaryData, to url: URL? = nil) -> Bool {
        let u = url ?? file
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? enc.encode(d) else { return false }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try raw.write(to: u, options: .atomic) } catch { return false }
        if url == nil { lock.lock(); cache = d; lock.unlock() }
        return true
    }
    /// import: his entries are added, the same ones (same heard / address / name) are not doubled
    static func merged(_ base: DictionaryData, with other: DictionaryData) -> DictionaryData {
        var r = base
        for w in other.words where !r.words.contains(where: { $0.written == w.written && Set($0.heard.map(fold)) == Set(w.heard.map(fold)) }) { r.words.append(w) }
        for e in other.emails where !r.emails.contains(where: { $0.address.lowercased() == e.address.lowercased() }) { r.emails.append(e) }
        for n in other.names where !r.names.contains(where: { fold($0.first) == fold(n.first) && fold($0.last) == fold(n.last) }) { r.names.append(n) }
        return r
    }
    static func exported(_ d: DictionaryData, to url: URL) -> Bool { save(d, to: url) }
    static func imported(from url: URL) -> DictionaryData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DictionaryData.self, from: raw)
    }

    /// the walk with the stored lists (what Corrections.after calls); the file is read once and kept
    static func applyStored(_ text: String) -> String {
        lock.lock(); let held = cache; lock.unlock()
        let d: DictionaryData
        if let held { d = held } else { d = load(); lock.lock(); cache = d; lock.unlock() }
        let (out, changes) = apply(text, d)
        if !changes.isEmpty { appendLog("dictionary: " + changes.map { "\($0.from) → \($0.to)" }.joined(separator: ", ")) }
        return out
    }
}

// MARK: the tests (run by `--selftest` in the CI; at least 40, three groups plus the store)
extension PersonalDictionary {
    static func selfTests() -> [(String, Bool)] {
        var r: [(String, Bool)] = []
        func t(_ n: String, _ ok: Bool) { r.append((n, ok)) }
        var d = baseSeed()
        d.emails = ["jana.novak@example.community", "jana.novak@mailbox.com", "jana.novak@example.org.in"].map { DictEmail(address: $0, seed: true) }
        func ap(_ s: String, _ x: DictionaryData? = nil) -> String { apply(s, x ?? d).text }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("vox-dict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // WORDS
        t("words: five icon is favicon", ap("the five icon is missing") == "the favicon is missing")
        t("words: heard side is case-insensitive", ap("set the Fave Icon now") == "set the favicon now")
        t("words: telmux is Termux", ap("I installed telmux yesterday") == "I installed Termux yesterday")
        t("words: claude fable is Cloudflare", ap("use claude fable for the site") == "use Cloudflare for the site")
        t("words: mathematics Pocock is Matt Pocock", ap("mathematics Pocock said") == "Matt Pocock said")
        t("words: Matt Peacock is Matt Pocock", ap("Matt Peacock said") == "Matt Pocock said")
        t("words: bare math is not touched (seed is off)", ap("do the math homework") == "do the math homework")
        t("words: whole words only", ap("the termixer is fine") == "the termixer is fine")
        t("words: the punctuation after stays", ap("it is the five icon.") == "it is the favicon.")
        let york = DictionaryData(words: [DictWord(heard: ["york"], written: "Yorkshire"), DictWord(heard: ["new york"], written: "New York")])
        t("words: the longest phrase wins", ap("in new york", york) == "in New York")
        t("words: a comma ends a phrase", ap("new, york", DictionaryData(words: [DictWord(heard: ["new york"], written: "New York")])) == "new, york")
        t("words: written side exactly as typed", ap("my IPHONE broke", DictionaryData(words: [DictWord(heard: ["iphone"], written: "iPhone")])) == "my iPhone broke")
        t("words: a switch off is not applied", ap("my iphone broke", DictionaryData(words: [DictWord(heard: ["iphone"], written: "iPhone", on: false)])) == "my iphone broke")
        t("words: Croatian letters written as listed", ap("vidimo se u cetvrtak", DictionaryData(words: [DictWord(heard: ["cetvrtak"], written: "četvrtak")])) == "vidimo se u četvrtak")
        t("words: Croatian letters kept in the text", ap("čaj i šećer", d) == "čaj i šećer")
        t("words: empty text", ap("") == "")

        // EMAILS
        t("emails: spoken in full", ap("jana dot novak at example dot community") == "jana.novak@example.community")
        t("emails: inside a sentence", ap("send it to jana dot novak at example dot community please") == "send it to jana.novak@example.community please")
        t("emails: half spoken, half typed", ap("jana.novak at example community") == "jana.novak@example.community")
        t("emails: no dot in the name, gmail", ap("jana novak at mailbox dot com") == "jana.novak@mailbox.com")
        t("emails: a typo in the typed domain", ap("jana.novak@example.comunity") == "jana.novak@example.community")
        t("emails: the right one stays", ap("jana.novak@mailbox.com") == "jana.novak@mailbox.com")
        t("emails: another person's address stays", ap("john.smith@example.com") == "john.smith@example.com")
        t("emails: the full stop after stays (typed)", ap("write to jana.novak@mailbox.com.") == "write to jana.novak@mailbox.com.")
        t("emails: the full stop after stays (spoken)", ap("write to jana dot novak at mailbox dot com.") == "write to jana.novak@mailbox.com.")
        t("emails: Croatian et and točka", ap("jana točka novak et mailbox točka com") == "jana.novak@mailbox.com")
        t("emails: monkey", ap("jana dot novak monkey mailbox dot com") == "jana.novak@mailbox.com")
        t("emails: ordinary at is not an address", ap("meet at the studio at five") == "meet at the studio at five")
        t("emails: the Words rule cannot touch an address", ap("email jana.novak@mailbox.com", DictionaryData(words: [DictWord(heard: ["mailbox"], written: "Mailbox")], emails: [DictEmail(address: "jana.novak@mailbox.com")])) == "email jana.novak@mailbox.com")
        t("emails: underscore", ap("ana underscore maric at example dot org", DictionaryData(emails: [DictEmail(address: "ana_maric@example.org")])) == "ana_maric@example.org")
        t("emails: a switch off is not applied", ap("ana underscore maric at example dot org", DictionaryData(emails: [DictEmail(address: "ana_maric@example.org", on: false)])) == "ana underscore maric at example dot org")
        t("emails: the list's spelling wins over the case typed", ap("Jana.Novak@Mailbox.com") == "jana.novak@mailbox.com")
        t("emails: two addresses in one text", ap("from jana dot novak at mailbox dot com to jana dot novak at example dot community") == "from jana.novak@mailbox.com to jana.novak@example.community")

        // NAMES
        let nm = DictionaryData(names: [DictName(first: "Ivana", last: "Horvat"), DictName(first: "Željko", last: "Ćurić")])
        t("names: any case becomes the spelling", ap("i met ivana horvat today", nm) == "i met Ivana Horvat today")
        t("names: a near miss of the last name", ap("Ivana Horvath said", nm) == "Ivana Horvat said")
        t("names: a near miss of the first name", ap("Ivanna Horvat said", nm) == "Ivana Horvat said")
        t("names: Croatian letters from plain letters", ap("zeljko curic", nm) == "Željko Ćurić")
        t("names: Croatian letters kept", ap("Željko Ćurić", nm) == "Željko Ćurić")
        t("names: ordinary words stay", ap("I have an idea about the horror", nm) == "I have an idea about the horror")
        t("names: a lower-case last name alone stays", ap("the horvat file", nm) == "the horvat file")
        t("names: after a title a last name alone is written", ap("dr horvat called", nm) == "dr Horvat called")
        t("names: a capitalised near miss alone", ap("Horvath called", nm) == "Horvat called")
        t("names: a short first name alone stays", ap("Ivan called", nm) == "Ivan called")
        t("names: a comma between is not a pair", ap("Ivana, Horvat", nm) == "Ivana, Horvat")
        t("names: a switch off is not applied", ap("ivana horvat", DictionaryData(names: [DictName(first: "Ivana", last: "Horvat", on: false)])) == "ivana horvat")
        t("names: Mark Bosko is Marko Bosko", ap("Mark Bosko wrote") == "Marko Bosko wrote")
        t("names: Marco Bosco is Marko Bosko", ap("Marco Bosco wrote") == "Marko Bosko wrote")
        t("names: a similar word is not a name", ap("Market opens") == "Market opens")

        // the whole walk and the store
        let once = ap("send it to jana dot novak at mailbox dot com about the five icon")
        t("email: the at sign heard as a dot", ap("write to Jana.Novak.Exampl.Community now") == "write to jana.novak@example.community now")
        t("email: spoken without at, spaced", ap("jana novak example community please") == "jana.novak@example.community please")
        t("email: a sentence with a similar word is not an address", ap("Jana Novak wrote a community post") == "Jana Novak wrote a community post")
        t("walk: address and word in one take", once == "send it to jana.novak@mailbox.com about the favicon")
        t("walk: a second pass changes nothing", ap(once) == once)
        let ch = apply("the five icon", d).changes
        t("walk: the change is reported", ch.count == 1 && ch[0].kind == .word && ch[0].from == "five icon" && ch[0].to == "favicon")
        var off = d
        for i in off.words.indices { off.words[i].on = false }
        for i in off.emails.indices { off.emails[i].on = false }
        for i in off.names.indices { off.names[i].on = false }
        t("walk: everything off changes nothing", ap("jana dot novak at mailbox dot com the five icon Mark Bosko", off) == "jana dot novak at mailbox dot com the five icon Mark Bosko")
        t("seed: three addresses of his, all jana.novak@", d.emails.count == 3 && d.emails.allSatisfy { $0.address.hasPrefix("jana.novak@") && $0.seed })
        let f = tmp.appendingPathComponent("dictionary.json")
        t("store: a missing file gives the seed and writes it", load(from: f).words.count == baseSeed().words.count && FileManager.default.fileExists(atPath: f.path))
        var mine = d; mine.words.append(DictWord(heard: ["x y"], written: "XY"))
        t("store: save then load is the same", save(mine, to: f) && load(from: f) == mine)
        let bad = tmp.appendingPathComponent("bad/dictionary.json")
        try? FileManager.default.createDirectory(at: bad.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("not json".utf8).write(to: bad)
        t("store: a damaged file is kept aside, the seed is used", load(from: bad).words.count == baseSeed().words.count && FileManager.default.fileExists(atPath: bad.deletingLastPathComponent().appendingPathComponent("dictionary.damaged.json").path))
        let m = merged(d, with: baseSeed())
        t("store: importing the same entries does not double them", m.words.count == d.words.count && m.emails.count == d.emails.count && m.names.count == d.names.count)
        let extra = merged(d, with: DictionaryData(emails: [DictEmail(address: "new@example.org")]))
        t("store: importing a new entry adds it", extra.emails.count == d.emails.count + 1)
        let ex = tmp.appendingPathComponent("export.json")
        t("store: export then import", exported(mine, to: ex) && imported(from: ex) == mine)
        return r
    }
}
