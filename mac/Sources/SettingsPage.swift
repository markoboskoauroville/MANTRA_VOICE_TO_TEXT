// v88, THE DASHBOARD (Marko, 22.12.2026: "when I click on it, I want to have a dashboard to control it, which is not this small
// vertical stripe. I want that actually web page is opening up complete, and then it's organized in tabs"): the same page and door
// now hold the menu-bar panel's sections too, in tabs, at http://127.0.0.1:8865/dashboard (/settings still answers). The panel's
// actions go through QuickPanel.perform (POST /api/do), its state is "live" in GET /api/state. A click on VOX opens this window.
// v87, THE SETTINGS PAGE (Marko, 22.12.2026: "Now my Vox engine is open for dictation. Please make a mini web settings page for
// it."): http://127.0.0.1:8865/settings, served by the app itself, opened in a bare window (no address bar; size and place kept)
// and the same in any browser. Rule: MANTRA_MANIFEST modules/mini-web-pages.md; the panels are its one module, copied unchanged
// into Resources/settings (panels.js, panels.css). The door follows modules/remote-door.md: GET /health, /api, /api/state,
// POST /api/<action>. Every setting is written through the same property as in the old window, so both always agree.
// Never here: a key or a part of one; the page only says how many keys an engine has.
import AppKit
import WebKit
import AVFoundation
import Speech

enum SettingsPage {
    /// v130: the app is closing (the page reads it in /api/state and closes itself); when a page last asked
    static var closing = false
    static var lastAsk = Date.distantPast
    static let address = "http://127.0.0.1:\(FileAPI.port)/dashboard"
    /// v100: what a click on the menu-bar item opens, in his browser
    static let settingsURL = URL(string: "http://127.0.0.1:\(FileAPI.port)/settings")!
    /// the page's tabs, in its order; each keeps its own panel layout
    static let tabs = ["history", "dictate", "engines", "grammar", "text", "statistics", "settings"]
    static let actions: [String: String] = [
        "set": "{\"key\", \"value\"}: change one setting (keys: GET /api)",
        "do": "{\"action\", \"value\"?}: an action of the menu-bar panel (the list: GET /debug)",
        "play": "{\"which\": \"start\"|\"stop\"}: hear the start or the stop sound",
        "open": "{\"what\": \"page\"|\"history\"|\"dictionary\"|\"window\"|\"update\", \"find\"?: what to look for in the window}",
        "layout": "?page=vox-dashboard-<tab>, the panels' places as JSON; {} forgets them"]

    // MARK: files

    static let files: [String: (String, String)] = [
        "/dashboard": ("index.html", "text/html; charset=utf-8"),
        "/settings": ("index.html", "text/html; charset=utf-8"),
        "/settings/panels.js": ("panels.js", "text/javascript; charset=utf-8"),
        "/settings/search.js": ("search.js", "text/javascript; charset=utf-8"),       // v91
        "/settings/panels.css": ("panels.css", "text/css; charset=utf-8"),
        "/settings/mantra.css": ("mantra.css", "text/css; charset=utf-8")]

    /// one of the page's own files (a fixed list: no path is ever built from the request)
    static func file(_ path: String) -> (String, Data)? {
        let p = path == "/" || path == "/settings/" || path == "/dashboard/" ? "/dashboard" : path
        guard let (name, type) = files[p], let r = Bundle.main.resourceURL else { return nil }
        // the look is the quick panel's own copy of the COPPER kit: one file in the app
        let dir = name == "mantra.css" ? "panel" : "settings"
        guard let d = try? Data(contentsOf: r.appendingPathComponent(dir).appendingPathComponent(name)) else { return nil }
        return (type, d)
    }

    // MARK: who may ask

    /// the host exactly, not by its beginning ("127.0.0.1.example.com" is another machine's name)
    static func isLoopback(_ hostPort: String) -> Bool {
        let h = hostPort.split(separator: ":", omittingEmptySubsequences: false)
        guard h.count <= 2, h[0] == "127.0.0.1" || h[0] == "localhost" else { return false }
        return h.count == 1 || UInt16(h[1]) != nil
    }
    /// a web page of another site can send a POST here without reading the answer: its Origin gives it away. Programs send none.
    static func originOK(_ origin: String?) -> Bool {
        guard let o = origin?.lowercased() else { return true }
        for s in ["http://", "https://"] where o.hasPrefix(s) { return isLoopback(String(o.dropFirst(s.count))) }
        return false
    }

    // MARK: the settings

    static func text(_ v: Any?) -> String? { v as? String }
    static func flag(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
    static func number(_ v: Any?, _ r: ClosedRange<Double>) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), r.contains(n.doubleValue) else { return nil }
        return n.doubleValue
    }

    static let switches: [String: (() -> Bool, (Bool) -> Void)] = [
        "grammar_en": ({ TextSwitch.grammar.isOn("en") }, { TextSwitch.grammar.set($0, "en") }),       // the tab Grammar and Style
        "style_en": ({ TextSwitch.style.isOn("en") }, { TextSwitch.style.set($0, "en") }),
        "grammar_hr": ({ TextSwitch.grammar.isOn("hr") }, { TextSwitch.grammar.set($0, "hr") }),
        "style_hr": ({ TextSwitch.style.isOn("hr") }, { TextSwitch.style.set($0, "hr") }),
        "chirp_lock": ({ ChirpAccounts.locked }, { ChirpAccounts.locked = $0 }),
        "cut": ({ Chunker.on }, { Chunker.on = $0 }),
        "chirp_talking": ({ Chirp.whileTalking }, { Chirp.whileTalking = $0 }),
        "corrections": ({ Fix.on }, { Fix.on = $0 }),
        "suggestions": ({ TypingSuggest.on }, { TypingSuggest.on = $0 }),
        "paste": ({ Prefs.pasteFallback }, { Prefs.pasteFallback = $0 }),
        "click": ({ Prefs.clickToFocus }, { Prefs.clickToFocus = $0 }),
        "duck": ({ Duck.enabled }, { Duck.enabled = $0 }),
        "sounds": ({ Prefs.chimesOn }, { Prefs.chimesOn = $0 }),
        "frankfurt": ({ Frankfurt.on }, { on in
            Frankfurt.on = on
            if on { DispatchQueue.global().async { Frankfurt.syncKeys() } }
        }),
        "voice": ({ VoiceWords.enabled }, { on in
            VoiceWords.enabled = on
            guard on else { stripe.voice.stop(); return }
            SFSpeechRecognizer.requestAuthorization { _ in
                AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { stripe.voiceChanged() } }
            }
        })]

    static let keys = switches.keys.sorted() + ["language", "engine_en", "engine_hr", "engine_auto", "text_en", "text_hr", "text_auto",
        "model_en", "model_hr", "model_auto", "style_button", "cut_seconds", "chirp_region", "chirp_account", "fallback_1", "fallback_2", "fallback_3", "names", "additions", "key_en", "key_hr",
        "suggest_model", "mic", "speaker", "start_volume", "stop_volume"]

    /// nil = done; otherwise why not. On the main thread.
    static func set(_ key: String, _ v: Any?) -> String? {
        var log = "\(v ?? "")"
        if let s = switches[key] {
            guard let on = flag(v) else { return "\(key) is true or false" }
            s.1(on); log = on ? "on" : "off"
        } else if key.hasPrefix("engine_"), let l = lang(key) {
            guard let id = text(v), let s = Catalog.byId(id) else { return "no such model" }
            guard Catalog.available(s) else { return "\(s.short) has no key or is not on this Mac" }
            Slot.setEngine(id, l)
            if id == "parakeet" || id == "whisper" { Ears.warm() }
        } else if key.hasPrefix("text_"), let l = lang(key) {
            guard let m = text(v).flatMap({ TextMode(rawValue: $0) }) else { return "no such text choice" }
            UserDefaults.standard.set(m.rawValue, forKey: Slot.key("textMode", l))
        } else if key.hasPrefix("model_"), let l = lang(key) {
            guard let e = text(v).flatMap({ StyleEngine(rawValue: $0) }) else { return "no such model" }
            Slot.setCorrection(e, l)
        } else {
            switch key {
            case "language":
                guard let l = text(v), HearEngine.langs.contains(l) else { return "language is en, hr or auto" }
                HearEngine.setLang(l)
            case "style_button":
                guard let e = text(v).flatMap({ StyleEngine(rawValue: $0) }), e != .off else { return "no such model" }
                StyleButtonEngine.current = e
            case "cut_seconds":
                guard let n = number(v, 1...5) else { return "the pause is 1 to 5 seconds" }
                Chunker.pauseSeconds = n
            case "start_volume", "stop_volume":
                guard let n = number(v, 0...100) else { return "the level is 0 to 100" }
                if key == "start_volume" { Prefs.startVolume = Float(n / 100) } else { Prefs.stopVolume = Float(n / 100) }
            case "chirp_account":
                guard let p = text(v), ChirpAccounts.allowed.contains(p), ChirpAccounts.found()[p] != nil else { return "that account is kept out, or its file is missing" }
                ChirpAccounts.picked = p
            case "fallback_1", "fallback_2", "fallback_3":
                guard let id = text(v), Fallback.standard.contains(id), let n = Int(key.suffix(1)) else { return "no such model" }
                Fallback.order = Fallback.putting(id, at: n - 1, in: Fallback.order)
            case "chirp_region":
                guard let r = text(v), Chirp.regions.contains(where: { $0.0 == r }) else { return "the region is eu or us" }
                Chirp.region = r
            case "names", "additions":
                guard let t = text(v), t.count <= 8000 else { return "text, up to 8000 characters" }
                if key == "names" { Prefs.names = t } else { Prefs.extra = t }
                log = "\(t.count) characters"
            case "key_en", "key_hr":
                guard let k = text(v), HotKey.keys.contains(where: { $0.0 == k }) else { return "a key from F1 to F15" }
                guard k != (key == "key_en" ? HotKey.chosenHR : HotKey.chosen) else { return "\(k) is already the other language's key" }
                if stripe.recorder.recording || stripe.busy { return "finish the dictation first" }
                if key == "key_en" { HotKey.chosen = k } else { HotKey.chosenHR = k }
                stripe.bindHotkey()
            case "suggest_model":
                guard let f = text(v), f.isEmpty || LocalModel.files.contains(f) else { return "no such model file" }
                LocalModel.choose(f.isEmpty ? nil : f)
            case "mic", "speaker":
                let input = key == "mic"
                guard let u = text(v), let d = SystemAudio.list(input: input).first(where: { $0.uid == u }) else { return "that device is not connected" }
                log = SystemAudio.choose(d, input: input)
            default: return "no such setting: \(key)"
            }
        }
        appendLog("settings page: \(key) \(log)")
        if stripe.recorder.recording { stripe.showListening() } else if !stripe.busy { stripe.ready() }
        stripe.settings?.paintChoices()
        return nil
    }
    private static func lang(_ key: String) -> String? {
        let l = String(key.split(separator: "_").last ?? "")
        return HearEngine.langs.contains(l) ? l : nil
    }

    // MARK: the state

    static func option(_ v: String, _ t: String, _ ok: Bool = true) -> [String: Any] { ["v": v, "t": t, "ok": ok] }

    static func state() -> [String: Any] {
        QuickPanel.refreshHistoryIfOld()
        var s: [String: Any] = [:], o: [String: Any] = [:]
        for (k, f) in switches { s[k] = f.0() }
        s["language"] = HearEngine.current.lang
        for l in HearEngine.langs {
            s["engine_" + l] = Slot.engine(l)
            o["engine_" + l] = Catalog.menuOrder(l).compactMap(Catalog.byId).map { s -> [String: Any] in
                var e = option(s.id, Stats.name(s, l) + (s.id == Catalog.main ? " · main model" : "") + (s.paid ? " · paid" : ""), Catalog.available(s))
                e["paid"] = s.paid
                return e
            }
            s["text_" + l] = (TextMode(rawValue: UserDefaults.standard.string(forKey: Slot.key("textMode", l)) ?? "") ?? .styleCorrect).rawValue
            o["text_" + l] = TextMode.allCases.map { option($0.rawValue, $0 == .plain ? "As spoken" : $0.title) }
            s["model_" + l] = Slot.correction(l).rawValue
            o["model_" + l] = StyleEngine.allCases.map { option($0.rawValue, $0 == .off ? "No model" : $0.title) }
        }
        s["style_button"] = StyleButtonEngine.current.rawValue
        o["style_button"] = StyleButtonEngine.choices.map { option($0.rawValue, $0.menuTitle) }
        s["cut_seconds"] = Chunker.pauseSeconds
        s["chirp_region"] = Chirp.region
        let back = Fallback.order
        for n in 1...Fallback.places {
            s["fallback_\(n)"] = back[n - 1]
            o["fallback_\(n)"] = back.compactMap(Catalog.byId).map { option($0.id, $0.short, Catalog.available($0)) }
        }
        s["chirp_account"] = ChirpAccounts.picked; o["chirp_account"] = ChirpAccounts.options()
        s["names"] = Prefs.names; s["additions"] = Prefs.extra
        s["key_en"] = HotKey.chosen; s["key_hr"] = HotKey.chosenHR
        o["key_en"] = HotKey.keys.map { option($0.0, $0.0, $0.0 != HotKey.chosenHR) }
        o["key_hr"] = HotKey.keys.map { option($0.0, $0.0, $0.0 != HotKey.chosen) }
        s["suggest_model"] = LocalModel.on ? (LocalModel.modelFile?.lastPathComponent ?? "") : ""
        o["suggest_model"] = [option("", "None (dictionaries only)")] + LocalModel.files.map { option($0, ($0 as NSString).deletingPathExtension) }
        for (k, input) in [("mic", true), ("speaker", false)] {
            s[k] = SystemAudio.current(input: input)?.uid ?? ""
            o[k] = SystemAudio.list(input: input).map { option($0.uid, $0.name + ($0.virtual ? " (virtual)" : "")) }
        }
        s["start_volume"] = Int((Prefs.startVolume * 100).rounded()); s["stop_volume"] = Int((Prefs.stopVolume * 100).rounded())

        let r = stripe.recorder
        let providers: [[String: Any]] = Provider.allCases.map { p in
            let list = Keys.entries(p), m = Ring.memory(p)
            let resting = list.filter { k in m.states[Ring.fingerprint(k.key)].map { !Ring.usable($0) } ?? false }.count
            return ["name": p.title, "keys": list.count, "resting": resting]
        }
        SettingsPage.lastAsk = Date()
        return ["app": "Vox to Txt (Mantra)", "version": appVersion, "stamp": stamp, "closing": SettingsPage.closing,
                "state": r.recording ? "recording" : (stripe.busy || stripe.styling) ? "writing" : "ready",
                "settings": s, "options": o, "providers": providers,
                "route": Frankfurt.badge == "FRA" ? "Frankfurt relay" : "direct",
                "voice_label": VoiceWords.label,
                "voice_blocked": VoiceWords.enabled && !(VoiceWords.authorized && VoiceWords.micAllowed),
                "stats": QuickPanel.recentStats, "others": Exclusive.othersState(), "chirp": ChirpAccounts.line, "live": QuickPanel.state()]
    }
    /// changes when the page's files change (an update): an open page then loads itself again
    static let stamp: String = {
        let u = Bundle.main.resourceURL?.appendingPathComponent("settings/index.html")
        let d = u.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
        return "\(appVersion)-\(Int(d?.timeIntervalSince1970 ?? 0))"
    }()

    // MARK: the door

    static func route(_ method: String, _ path: String, _ body: Data, query: String) -> (Int, [String: Any]) {
        let b = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:]
        func main(_ f: @escaping () -> String?) -> (Int, [String: Any]) {
            guard let r = DebugDoor.onMain(3, { () -> (Int, [String: Any]) in
                if let e = f() { return (400, ["ok": false, "error": e]) }
                return (200, ["ok": true, "state": state()])
            }) else { return (503, DebugDoor.busy) }
            return r
        }
        switch (method, path) {
        case ("GET", "/health"): return (200, ["ok": true, "app": "vox-to-txt", "version": appVersion])
        case ("GET", "/api"): return (200, ["app": "vox-to-txt", "version": appVersion, "page": address, "state": "GET /api/state", "actions": actions, "keys": keys])
        case ("GET", "/api/state"):
            guard let s = DebugDoor.onMain(3, { state() }) else { return (503, DebugDoor.busy) }
            return (200, s)
        case ("GET", "/api/listening"):        // v94: asked often while a recording plays, so nothing else is in it (the state takes 50 ms)
            guard let on = DebugDoor.onMain(1, { stripe.goPending || stripe.recorder.recording }) else { return (503, DebugDoor.busy) }
            return (200, ["on": on])
        case ("GET", "/api/takes"): return (200, ["takes": Retake.takes()])        // v89: History, transcribe again; its actions: /api/do take_*
        case ("GET", "/api/take"):
            guard let t = Retake.take(Retake.query(query, "id")) else { return (404, ["error": "no such dictation, or its audio is gone"]) }
            return (200, t)
        case ("GET", "/api/take/audio"): return (404, ["error": "that dictation has no audio any more"])       // (the sound itself: FileAPI.respond)
        case ("POST", "/api/set"):
            guard let k = b["key"] as? String else { return (400, ["ok": false, "error": "send {\"key\", \"value\"}"]) }
            return main { set(k, b["value"]) }
        case ("POST", "/api/do"):
            guard let a = b["action"] as? String else { return (400, ["ok": false, "error": "send {\"action\", \"value\"?}"]) }
            appendLog("dashboard: \(a)")
            return main { QuickPanel.perform(a, b["value"] as? String ?? "") }
        case ("POST", "/api/play"):
            guard let w = b["which"] as? String, ["start", "stop"].contains(w) else { return (400, ["ok": false, "error": "which is start or stop"]) }
            return main {
                if stripe.recorder.recording { return "not while a dictation is open" }
                Chime.play(start: w == "start", force: true); return nil
            }
        case ("POST", "/api/open"):
            let w = b["what"] as? String ?? ""
            return main {
                switch w {
                case "page": SettingsWeb.shared.show()
                case "history": menuBar.history()
                case "dictionary": menuBar.dictionary()
                case "window":
                    stripe.openSettingsTab()
                    if let q = b["find"] as? String { stripe.settings?.finder.show(String(q.prefix(80))) }       // v91: what was looked for
                case "update": Updater.checkAtStart(delay: 0, manual: true)
                default: return "what is page, history, dictionary, window or update"
                }
                return nil
            }
        case ("GET", "/api/layout"), ("POST", "/api/layout"):
            let page = query.split(separator: "&").first { $0.hasPrefix("page=") }.map { String($0.dropFirst(5)) } ?? ""
            guard let tab = tabs.first(where: { page == "vox-dashboard-" + $0 }) else { return (400, ["error": "page is vox-dashboard-<tab>"]) }
            let d = UserDefaults.standard, key = "dashboardLayout." + tab
            if method == "POST" {
                guard body.count < 20_000 else { return (400, ["error": "too long"]) }
                if b.isEmpty { d.removeObject(forKey: key) }
                else if let clean = try? JSONSerialization.data(withJSONObject: b) { d.set(clean, forKey: key) }
            }
            return (200, d.data(forKey: key).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:])
        default: return (404, ["error": "GET /api lists what there is"])
        }
    }

    /// --selftest: who may ask, and that nothing outside the fixed list is served
    static func selftest() -> [String] {
        var bad: [String] = []
        for (h, want) in [("127.0.0.1:8865", true), ("localhost:8865", true), ("127.0.0.1", true), ("127.0.0.1.example.com", false), ("localhost.example.com:8865", false),
                          ("example.com", false), ("", false), ("127.0.0.1:x", false)] where isLoopback(h) != want { bad.append("host \(h)") }
        for (o, want) in [(nil, true), ("http://127.0.0.1:8865", true), ("https://example.com", false), ("null", false), ("http://127.0.0.1.example.com", false)] as [(String?, Bool)]
            where originOK(o) != want { bad.append("origin \(o ?? "none")") }
        for p in ["/settings/../panel/panel.html", "/settings/index.html/../../Info.plist", "/etc/passwd"] where file(p) != nil { bad.append("served \(p)") }
        for p in files.keys where file(p) == nil { bad.append("missing \(p)") }
        let html = file("/dashboard").flatMap { String(data: $0.1, encoding: .utf8) } ?? ""
        for t in tabs where !html.contains("data-tab=\"\(t)\"") { bad.append("no tab \(t)") }
        // every action the page has a button for is one QuickPanel.perform knows
        let known = Set(DebugDoor.actions.map { String($0.split(separator: " ")[0]) })
        for mark in [" data-do=\"", " data-take=\""] {
            for part in html.components(separatedBy: mark).dropFirst() {
                let a = String(part.prefix { $0 != "\"" })
                if !known.contains(a) { bad.append("no action \(a)") }
            }
        }
        if flag(1 as NSNumber) != nil || flag(true) != true || number(true, 0...5) != nil || number(3, 1...5) != 3 || number(9, 1...5) != nil { bad.append("types") }
        return bad
    }
}

// MARK: the window

final class SettingsWebView: WKWebView {
    // the app has no menu bar of its own, so the editing keys are passed on here
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if f == .command || f == [.command, .shift] {
            let act: Selector?
            switch (e.charactersIgnoringModifiers?.lowercased() ?? "", f.contains(.shift)) {
            case ("c", false): act = #selector(NSText.copy(_:))
            case ("v", false): act = #selector(NSText.paste(_:))
            case ("x", false): act = #selector(NSText.cut(_:))
            case ("a", false): act = #selector(NSText.selectAll(_:))
            case ("z", false): act = Selector(("undo:"))
            case ("z", true): act = Selector(("redo:"))
            case ("w", false): window?.performClose(nil); return true
            default: act = nil
            }
            if let act, NSApp.sendAction(act, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: e)
    }
}

final class SettingsWeb: NSObject, WKNavigationDelegate {
    static let shared = SettingsWeb()
    private var win: NSWindow?
    private var web: SettingsWebView?

    var isOpen: Bool { win?.isVisible ?? false }

    /// v94: a dictation starts: the recording played in this window stops at once (macOS slows the timers of a window out of sight)
    func hush() { web?.evaluateJavaScript("au.pause()", completionHandler: nil) }

    /// v103: Mantra Browser is the window of every app's settings (its bundle id: its front must not count as "his app")
    static let browserID = "community.auroville.mantrabrowser"

    /// its one contract call (MANTRA_BROWSER README)
    static func browserCall(tab: String?) -> URL {
        var c = URLComponents()
        c.scheme = "mantrabrowser"; c.host = "open"
        let page = SettingsPage.address + (tab.flatMap { SettingsPage.tabs.contains($0) ? "#" + $0 : nil } ?? "")
        c.queryItems = [URLQueryItem(name: "address", value: page), URLQueryItem(name: "title", value: "Vox to Txt (Mantra) v\(appVersion)")]
        return c.url!
    }

    /// v105 (Marko, 23.12.2026: "when I open my web menu ... it opens up in our browser, independent of Chrome, but it's still
    /// opening in Chrome"): EVERY page of ours opens through Mantra Browser; the default browser only when it is not installed
    static func openInBrowser(_ page: URL) {
        var c = URLComponents()
        c.scheme = "mantrabrowser"; c.host = "open"
        c.queryItems = [URLQueryItem(name: "address", value: page.absoluteString), URLQueryItem(name: "title", value: "Vox to Txt (Mantra) v\(appVersion)")]
        if let call = c.url, NSWorkspace.shared.urlForApplication(toOpen: call) != nil, NSWorkspace.shared.open(call) {
            appendLog("page \(page.path): in Mantra Browser"); return
        }
        appendLog("page \(page.path): Mantra Browser is not installed, the default browser")
        NSWorkspace.shared.open(page)
    }

    /// tab nil = the one it showed last (the page remembers it)
    func show(tab: String? = nil) {
        let call = SettingsWeb.browserCall(tab: tab)
        if NSWorkspace.shared.urlForApplication(toOpen: call) != nil, NSWorkspace.shared.open(call) {
            win?.orderOut(nil)
            appendLog("settings page: in Mantra Browser")
            return
        }
        if win == nil { build() }
        // the screen it was on may be gone (LESSONS v70)
        if let w = win, !w.isVisible, !Place.onScreen(w.frame) { w.setFrame(SettingsWeb.firstFrame(), display: false); w.center() }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
        if web?.url == nil { load(tab) }
        else if let tab, SettingsPage.tabs.contains(tab) { web?.evaluateJavaScript("location.hash = '\(tab)'", completionHandler: nil) }
    }

    private static func firstFrame() -> NSRect {
        let v = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 860)
        return NSRect(x: 0, y: 0, width: min(1280, v.width - 40), height: min(900, v.height - 40))
    }
    private func build() {
        let w = NSWindow(contentRect: SettingsWeb.firstFrame(), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Vox to Txt (Mantra) v\(appVersion)"
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(red: 0x17 / 255, green: 0x14 / 255, blue: 0x11 / 255, alpha: 1)
        w.minSize = NSSize(width: 380, height: 360)
        if !w.setFrameUsingName("VoxDashboard") { w.center() }
        w.setFrameAutosaveName("VoxDashboard")
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []         // v89: Play first fetches the recording, then plays
        let v = SettingsWebView(frame: w.contentView!.bounds, configuration: cfg)
        v.autoresizingMask = [.width, .height]
        v.navigationDelegate = self
        v.setValue(false, forKey: "drawsBackground")
        w.contentView?.addSubview(v)
        win = w; web = v
    }
    private func load(_ tab: String? = nil) { web?.load(URLRequest(url: URL(string: SettingsPage.address + (tab.map { "#" + $0 } ?? ""))!, cachePolicy: .reloadIgnoringLocalCacheData)) }

    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url
        decisionHandler(u?.host == "127.0.0.1" && u?.port == Int(FileAPI.port) ? .allow : .cancel)
    }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        appendLog("settings page: \(e.localizedDescription)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if self?.win?.isVisible == true { self?.load() } }
    }
}
