// ModelRoad.swift (v111, 23.12.2026). Which model really writes a take: the one picked, and past Chirp 3's free minutes the next
// FREE one of the language's order, never a paid one. (v104 to v110 this file also held another dictation program beside Vox; Marko,
// 23.12.2026, had it removed: both languages go Vox's own road, Chirp 3 is the main model.)
import Foundation

enum ModelRoad {
    // Chirp's free minutes: Google may bill after them, so every language stops at 58 of the 60 (one counter)
    static let margin = 120.0
    static func engine(_ picked: String, lang: String, seconds: Double, canAfford: (EngineSpec, Double) -> Bool, available: (EngineSpec) -> Bool) -> String {
        guard picked == "google_chirp", let c = Catalog.byId(picked), !canAfford(c, seconds + margin) || !available(c) else { return picked }
        return Catalog.order(lang).first { id in
            guard id != picked, let s = Catalog.byId(id), !s.paid, !s.onlyPicked else { return false }
            return available(s) && canAfford(s, seconds)
        } ?? "whisper"
    }
    /// the engine a take of Vox's own really uses
    static func engine(_ picked: String, lang: String, seconds: Double = 0) -> String {
        engine(picked, lang: lang, seconds: seconds, canAfford: { Quota.canAfford($0, seconds: $1) }, available: Catalog.available)
    }

    static func selfTests() -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        let all: (EngineSpec) -> Bool = { _ in true }
        out.append(("Chirp with free minutes left stays", engine("google_chirp", lang: "en", seconds: 20, canAfford: { _, _ in true }, available: all) == "google_chirp"))
        let stop = engine("google_chirp", lang: "en", seconds: 20, canAfford: { s, _ in s.id != "google_chirp" && s.id != "assemblyai" }, available: all)
        out.append(("Chirp's free minutes used up: the next free engine of the English order", stop == "parakeet"))
        let last = engine("google_chirp", lang: "en", seconds: 20, canAfford: { s, _ in s.paid }, available: all)
        out.append(("never a paid engine", last == "whisper"))
        let hr = ["hr", "auto"].map { engine("google_chirp", lang: $0, seconds: 20, canAfford: { s, _ in s.id != "google_chirp" }, available: { $0.id != "assemblyai" }) }
        out.append(("Croatian and AUTO stop at the same minutes, their own order, never a paid one", hr == ["groq_v3", "groq_v3"]))
        out.append(("Chirp: a request past the limit is not sent and not counted", !Quota.reserveChirp(5, limit: -1)))
        let free = Catalog.byId("google_transcribe")
        out.append(("Gemini Transcribe 1 is the main model, never a stand-in for another, never on the relay", free?.onlyPicked == true
            && !Fallback.full([]).contains("google_transcribe") && !Frankfurt.runsThere("google_transcribe")
            && engine("google_chirp", lang: "en", seconds: 20, canAfford: { s, _ in s.id == "google_transcribe" }, available: all) == "whisper"))
        let ks = [KeyEntry(key: "a", title: "one"), KeyEntry(key: "b", title: "two")]
        out.append(("only keys proven free are used, none named = none", Keys.provenFree(ks, [Ring.fingerprint("b")]) == [ks[1]] && Keys.provenFree(ks, []).isEmpty))
        out.append(("Gemini Transcribe 1: the parts are joined with a space", Adapters.transcribed(Data(#"{"candidates":[{"content":{"parts":[{"text":"One.","audioTranscription":{"text":"One."}},{"text":"Dva."}]}}]}"#.utf8)) == "One. Dva."))
        out.append(("an engine he picked himself is not changed", engine("soniox", lang: "en", seconds: 20, canAfford: { _, _ in false }, available: all) == "soniox"))
        return out
    }
}
