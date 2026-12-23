// ChirpAccounts.swift (v104). Marko, 23.12.2026: "for vox Please add a switch, which actually is the way to lock it on one account or
// go to a different account. Now we lock it to the account which has $300 there."
// Locked: every Chirp request goes to the picked account, no other key ever. Not locked: the next account, in the order shown, when
// one's free minutes are over. Accounts are the Google service account files in ~/Downloads/API, named by PROJECT, never the key.
// Which may be used is a setting of this Mac, not of this public code: defaults chirpAccounts (order), chirpTrial (credit pays: locked
// there = no stop), chirpAccount (picked), chirpLock. No chirpAccounts = as before v104, the one imported key.
import Foundation

enum ChirpAccounts {
    private static var d: UserDefaults { .standard }
    static var allowed: [String] { d.stringArray(forKey: "chirpAccounts") ?? [] }
    static var trial: [String] { d.stringArray(forKey: "chirpTrial") ?? [] }
    static var managed: Bool { !allowed.isEmpty }
    static var locked: Bool {
        get { d.object(forKey: "chirpLock") as? Bool ?? true }
        set { d.set(newValue, forKey: "chirpLock") }
    }
    static var picked: String {
        get { d.string(forKey: "chirpAccount") ?? allowed.first ?? "" }
        set { d.set(newValue, forKey: "chirpAccount") }
    }

    private static let lock = NSRecursiveLock()
    private static var cache: (at: Date, keys: [String: String]) = (.distantPast, [:])
    /// project -> the file's text
    static func found() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(cache.at) < 30 { return cache.keys }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/API")
        var out: [String: String] = [:]
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension.lowercased() == "json" {
            guard let t = try? Data(contentsOf: u) else { continue }
            let j = json(t)
            if j["type"] as? String == "service_account", let p = j["project_id"] as? String { out[p] = String(data: t, encoding: .utf8) }
        }
        cache = (Date(), out)
        return out
    }

    /// the accounts a request may go to, in order (pure)
    static func order(locked: Bool, picked: String, allowed: [String], trial: [String], found: Set<String>, seconds: Double, limit: Double, used: (String) -> Double) -> [String] {
        let may = allowed.filter(found.contains)
        if locked { return may.filter { $0 == picked && (trial.contains($0) || used($0) + seconds <= limit) } }
        return may.filter { used($0) + seconds <= limit }
    }
    static func open(seconds: Double = 0, margin: Double = EnglishRoad.margin) -> [String] {
        order(locked: locked, picked: picked, allowed: allowed, trial: trial, found: Set(found().keys), seconds: seconds, limit: 3600 - margin, used: { used($0) })
    }
    static func entries() -> [KeyEntry] { let f = found(); return open().compactMap { p in f[p].map { KeyEntry(key: $0, title: p) } } }

    // MARK: the seconds sent this month, per account (this Mac only)
    static func used(_ p: String, _ now: Date = Date()) -> Double {
        guard let v = d.dictionary(forKey: "chirpUsed")?[p] as? [String: Double], (v["start"] ?? 0) >= Quota.windowStart(.monthly, now).timeIntervalSince1970 else { return 0 }
        return v["seconds"] ?? 0
    }
    /// counted BEFORE the request; false = not allowed there any more, not sent
    static func reserve(_ p: String, _ seconds: Double) -> Bool {
        guard managed else { return Quota.reserveChirp(seconds) }
        lock.lock(); defer { lock.unlock() }
        guard open(seconds: seconds).contains(p) else { return false }
        var all = d.dictionary(forKey: "chirpUsed") ?? [:]
        all[p] = ["start": Quota.windowStart(.monthly).timeIntervalSince1970, "seconds": used(p) + seconds]
        d.set(all, forKey: "chirpUsed")
        return true
    }

    // MARK: the page
    static func options() -> [[String: Any]] {
        let f = found(), out = f.keys.filter { !allowed.contains($0) }.sorted()
        return allowed.map { SettingsPage.option($0, $0 + (trial.contains($0) ? " · trial credit" : "") + (f[$0] == nil ? " · file missing" : ""), f[$0] != nil) }
            + out.map { SettingsPage.option($0, $0 + " · kept out", false) }
    }
    static var line: String {
        guard managed else { return "One imported Google key." }
        let min = allowed.map { "\($0) \(Int((used($0) / 60).rounded(.up))) min" }.joined(separator: ", ")
        let stop = locked && trial.contains(picked) ? "No stop: the trial credit pays." : "Stops at \(Int((3600 - EnglishRoad.margin) / 60)) minutes a month on each account."
        return "Sent this month from this Mac: \(min). \(stop)"
    }

    static func selfTests() -> [(String, Bool)] {
        var sent: [String: Double] = [:]
        func ask(_ locked: Bool, _ picked: String, trial: [String] = ["two"], found: Set<String> = ["one", "two", "out"]) -> String? {
            let p = order(locked: locked, picked: picked, allowed: ["one", "two"], trial: trial, found: found, seconds: 1800, limit: 3480, used: { sent[$0] ?? 0 }).first
            if let p { sent[p, default: 0] += 1800 }
            return p
        }
        var out: [(String, Bool)] = []
        out.append(("locked on the trial account: three requests, all there, no stop", [ask(true, "two"), ask(true, "two"), ask(true, "two")] == ["two", "two", "two"]))
        sent = [:]
        out.append(("not locked: after the first account's stop the next one, then none", [ask(false, "one"), ask(false, "one"), ask(false, "one")] == ["one", "two", nil]))
        sent = [:]
        out.append(("locked on an account without credit: its stop stays, no other account", [ask(true, "one"), ask(true, "one")] == ["one", nil]))
        out.append(("an account kept out is never used, also when picked", ask(true, "out") == nil))
        out.append(("the picked file is gone: no other key", ask(true, "two", found: ["one"]) == nil))
        return out
    }
}
