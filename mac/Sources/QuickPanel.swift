// v85, THE QUICK PANEL (Marko, 20.12.2026, word for word in momentaryupdates.md: "when I click on the menu bar on the Voice to
// Text, I should have the option stop recording ... everything is one window ... Make a small web page, not this ugly drop-down
// menu: a tiny web page viewer as in the Hammerspoon Lua script (the star) ... two switches: grammar correction and style
// correction ... And then I will have action buttons ... it selects all, copies to the clipboard, does its magic and pastes it
// back corrected").
//
// A left or right click on the menu-bar item opens ONE small panel under it: a WKWebView with mac/Resources/panel/panel.html
// (COPPER kit, kit/mantra.css inlined). Model: the star's Lua pages (MANTRA_MOUSE/page.lua): the page draws one state JSON and
// every control sends one action. Here the bridge is a script message (no network): the page calls send(a, v) ->
// QuickPanel.perform(a, v); the app calls draw(state) twice a second while the panel is open.
// The debugging layer (MANTRA_MANIFEST modules/debug-layer.md): GET /debug/state = QuickPanel.state(), POST /debug/do =
// QuickPanel.perform (the very function the page's buttons call), GET /debug/shot = the panel drawn offscreen to a PNG.
//
// v88: a click on VOX opens the DASHBOARD (SettingsPage.swift), which calls the same perform and shows the same state. This small
// panel opens only through the door (POST /debug/do open). The dashboard is an ordinary window, so "the app he was in" is the last
// other app that was in front (watchFront), and an action waits until that app is back in front (inHisApp).
//
// Focus: the panel is a non-activating panel: opening it leaves his app in front (the front box and its app are captured at
// open, Correct.capture). Before an action types or selects, the panel gives the keys back (ordered out and in again, not key)
// and his app is brought to the front.
import AppKit
import WebKit
import Carbon

final class QuickWeb: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }      // the first click acts, the panel is never "activated"
}

final class QuickPanelWindow: NSPanel {
    var keyAllowed = true
    override var canBecomeKey: Bool { keyAllowed }
    override var canBecomeMain: Bool { false }
}

final class QuickPanel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = QuickPanel()
    static let width: CGFloat = 340

    private var win: QuickPanelWindow?
    private var web: QuickWeb?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var pageHeight: CGFloat = 700
    private var anchorTop: NSPoint?                    // the point under the item the panel hangs from
    private var loaded = false
    var isOpen: Bool { win?.isVisible ?? false }

    // the action in progress (for the page's button) and its last result line
    static var fixKind: Correct.Kind?
    static var fixStart: Date?
    static var fixLine = ""
    static var fixOK: Bool?
    static var frontApp: String?                       // the app that was in front when the panel opened
    static var frontPid: pid_t = 0

    /// v88: remembers the app he was in; Vox itself and helpers without windows of their own do not count
    static func watchFront() {
        func note(_ app: NSRunningApplication?) {
            guard let f = app, f.processIdentifier != getpid(), f.bundleIdentifier != SettingsWeb.browserID, f.activationPolicy == .regular else { return }
            frontApp = f.localizedName; frontPid = f.processIdentifier
        }
        note(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            note(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    /// gives the front back to his app, waits until it is there (at most 1.5 s), then acts
    func inHisApp(_ act: @escaping () -> Void) {
        giveBackKeys()
        let pid = QuickPanel.frontPid, end = Date().addingTimeInterval(1.5)
        func look() {
            let there = pid == 0 || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            if !there && Date() < end { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: look); return }
            if !there { appendLog("dashboard: \(QuickPanel.frontApp ?? "the app") did not come back to the front") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: act)
        }
        look()
    }

    // MARK: the page

    static func pageHTML(state: [String: Any]) -> String {
        let dir = Bundle.main.resourceURL?.appendingPathComponent("panel")
        var html = (dir.flatMap { try? String(contentsOf: $0.appendingPathComponent("panel.html"), encoding: .utf8) })
            ?? "<html><body style='background:#171411;color:#f3ecdf;font:13px system-ui;padding:14px'>panel.html is missing from the app</body></html>"
        let css = (dir.flatMap { try? String(contentsOf: $0.appendingPathComponent("mantra.css"), encoding: .utf8) }) ?? ""
        html = html.replacingOccurrences(of: "<link rel=\"stylesheet\" href=\"mantra.css\">", with: "<style>\n" + css + "\n</style>")
        let js = "<script>window.VOX_STATE=" + json(state) + ";</script>"
        return html.replacingOccurrences(of: "</head>", with: js + "</head>")
    }

    static func json(_ o: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s.replacingOccurrences(of: "</", with: "<\\/")
    }

    private func build() {
        guard win == nil else { return }
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "vox")
        let w = QuickWeb(frame: NSRect(x: 0, y: 0, width: QuickPanel.width, height: pageHeight), configuration: cfg)
        w.navigationDelegate = self
        w.setValue(false, forKey: "drawsBackground")
        let p = QuickPanelWindow(contentRect: NSRect(x: 0, y: 0, width: QuickPanel.width, height: pageHeight),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true; p.level = .popUpMenu; p.hidesOnDeactivate = false
        p.backgroundColor = .clear                       // the page paints --bg #171411 inside the rounded corners
        p.isOpaque = false; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.acceptsMouseMovedEvents = true                  // the hover highlight (Pressable controls highlight)
        p.contentView = w
        p.contentView?.wantsLayer = true
        p.contentView?.layer?.cornerRadius = 14; p.contentView?.layer?.masksToBounds = true
        p.setAccessibilityLabel("Vox to Txt (Mantra) quick panel")
        win = p; web = w
    }

    // MARK: open and close

    /// the menu-bar item's click (left or right)
    func toggle(from button: NSStatusBarButton?) { isOpen ? close() : open(from: button) }

    func open(from button: NSStatusBarButton?) {
        build()
        guard let p = win, let w = web else { return }
        // the app in front and its box, BEFORE anything of ours can change them
        Correct.capture()
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != getpid(), f.bundleIdentifier != SettingsWeb.browserID {
            QuickPanel.frontApp = f.localizedName; QuickPanel.frontPid = f.processIdentifier
        }
        // where: under the item that was clicked (with two displays the bar is drawn on each: the mouse says which one)
        let m = NSEvent.mouseLocation
        if let scr = NSScreen.screens.first(where: { $0.frame.contains(m) }), m.y > scr.frame.maxY - 40 {
            anchorTop = NSPoint(x: m.x, y: scr.visibleFrame.maxY - 2)
        } else if let bw = button?.window {
            anchorTop = NSPoint(x: bw.frame.midX, y: bw.frame.minY - 2)
        } else if let s = NSScreen.main {
            anchorTop = NSPoint(x: s.visibleFrame.maxX - QuickPanel.width / 2 - 8, y: s.visibleFrame.maxY - 2)
        }
        place()
        if !loaded {
            w.loadHTMLString(QuickPanel.pageHTML(state: QuickPanel.state()), baseURL: nil)
            loaded = true
        } else { push() }
        p.keyAllowed = true
        p.orderFrontRegardless()                         // shown, not activated: his app stays in front
        QuickPanel.refreshHistory()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); timer = t
        watchOutside()
        appendLog("panel: open (front: \(QuickPanel.frontApp ?? "-"))")
    }

    func close() {
        guard let p = win, p.isVisible else { return }
        p.orderOut(nil)
        timer?.invalidate(); timer = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
    }

    /// keyboard back to his app: the panel stays on screen (to show the progress) but is no longer the key window
    func giveBackKeys() {
        if let p = win, p.isKeyWindow { p.keyAllowed = false; p.orderOut(nil); p.orderFrontRegardless() }
        if QuickPanel.frontPid != 0, let app = NSRunningApplication(processIdentifier: QuickPanel.frontPid),
           NSWorkspace.shared.frontmostApplication?.processIdentifier != QuickPanel.frontPid {
            if NSApp.isActive { NSApp.yieldActivation(to: app) }        // macOS 14: the active app hands the front over
            app.activate(options: [])
        }
    }

    private func place() {
        guard let p = win, let a = anchorTop else { return }
        let scr = NSScreen.screens.first(where: { NSPointInRect(NSPoint(x: a.x, y: a.y - 1), $0.frame) }) ?? NSScreen.main
        let vf = scr?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = QuickPanel.width
        let h = min(pageHeight, a.y - vf.minY - 8)
        let x = max(vf.minX + 6, min(a.x - w / 2, vf.maxX - w - 6))
        p.setFrame(NSRect(x: x, y: a.y - h, width: w, height: h), display: true)
    }

    private func watchOutside() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        // a click in another app closes the panel
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            guard let self, !Correct.working else { return }
            self.close()
        }) { monitors.append(g) }
        // a click in one of our own other windows (Settings) closes it; the menu-bar item toggles it itself; Esc closes it
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] e in
            guard let self, let p = self.win else { return e }
            if e.type == .keyDown { if e.keyCode == UInt16(kVK_Escape), p.isKeyWindow { self.close(); return nil }; return e }
            if e.window !== p, e.window?.className.contains("StatusBar") != true, !Correct.working { self.close() }
            return e
        }) { monitors.append(l) }
    }

    private var lastState = ""
    private func tick() {
        // the dictation's words must land in his box: when a take is being written down, the panel goes
        if stripe.busy && !Correct.working { close(); return }
        QuickPanel.refreshHistoryIfOld()
        push()
    }

    func push() {
        guard isOpen || !loaded, let w = web else { return }
        let s = QuickPanel.json(QuickPanel.state())
        if s == lastState { return }
        lastState = s
        w.evaluateJavaScript("draw(" + s + ")", completionHandler: nil)
    }

    // MARK: the page's messages

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let a = d["a"] as? String else { return }
        let v = d["v"] as? String ?? ""
        if a == "height" {
            if let h = Double(v), h > 100, abs(CGFloat(h) - pageHeight) > 1 { pageHeight = CGFloat(h); if isOpen { place() } }
            return
        }
        appendLog("panel: \(a)\(v.isEmpty ? "" : " " + v)")
        if let err = QuickPanel.perform(a, v) { appendLog("panel: \(a) refused: \(err)") }
    }

    // MARK: every action (the page and the debug door call this)

    /// nil = done; otherwise the reason it was not done
    @discardableResult
    static func perform(_ a: String, _ v: String = "") -> String? {
        let p = shared
        func changed() {
            if !stripe.recorder.recording && !stripe.busy { stripe.ready() } else if stripe.recorder.recording { stripe.showListening() }
            stripe.settings?.paintChoices()
        }
        defer { p.lastState = ""; p.push() }
        switch a {
        case "open": p.open(from: MenuDisplay.shared.button)
        case "close": p.close()
        case "toggle": p.toggle(from: MenuDisplay.shared.button)
        case "record":
            if stripe.busy && !stripe.recorder.recording { return "the last dictation is still being written down" }
            if Correct.working { return "a fix is running" }
            if stripe.recorder.recording {
                p.close()                                  // STOP: the words must land in his box, not in the panel
                p.inHisApp { if stripe.recorder.recording { stripe.pressed() } }
            } else { p.inHisApp { if !stripe.recorder.recording && !stripe.busy { stripe.pressed() } } }
        case "grammar":
            if styleOn { return "grammar is included in style: switch style off first" }
            setMode(grammarOn ? .plain : .correct)
            changed()
        case "style":
            setMode(styleOn ? .correct : .styleCorrect)    // style off leaves grammar on (it was shown included)
            changed()
        case "fix_grammar", "fix_style":
            if Correct.working { return "a fix is already running" }
            if stripe.recorder.recording { return "finish the dictation first" }
            if stripe.busy || stripe.styling { return "wait, the last text is still being written" }
            let kind: Correct.Kind = a == "fix_grammar" ? .grammar : .style
            fixKind = kind; fixStart = Date(); fixLine = ""; fixOK = nil
            p.inHisApp { stripe.runCorrection(kind, whole: true) }
        case "fix_undo":
            if Correct.working { return "a fix is still running" }
            guard Correct.last != nil else { return "nothing to undo" }
            fixKind = nil; fixLine = ""; fixOK = nil
            p.inHisApp { stripe.undoCorrection() }
        case "type_history":
            guard let text = recentText[v], !text.isEmpty else { return "that dictation has no text" }
            if let no = typeAgain(text) { return no }
        case "take_again", "take_grammar", "take_style", "take_keep", "take_copy", "take_type", "take_undo", "take_test": return Retake.perform(a, v)      // v89
        case "cut": Chunker.on.toggle(); appendLog("panel: cut at pauses \(Chunker.on ? "on" : "off")")
        case "cut_seconds":
            guard let n = Double(v), n >= 1, n <= 5 else { return "the pause is 1 to 5 seconds" }
            Chunker.pauseSeconds = n; appendLog("panel: cut at pauses of \(n) s")
        case "retry_history":
            guard History.hasAudio(v) else { return "that dictation has no audio any more (audio is kept one day)" }
            if stripe.recorder.recording || stripe.busy { return "finish the dictation first" }
            p.close()
            retry(v)
        case "lang":
            guard HearEngine.langs.contains(v) else { return "language is en, hr or auto" }
            HearEngine.setLang(v); changed()
        case "engine":
            guard let s = Catalog.byId(v) else { return "unknown engine \(v)" }
            guard Catalog.available(s) else { return "\(s.short) has no key or is not on this Mac" }
            HearEngine.setEngine(v); appendLog("engine chosen in the panel: \(v) for \(HearEngine.current.lang)"); changed()
        case "mic":
            guard let d = SystemAudio.list(input: true).first(where: { $0.uid == v }) else { return "no such microphone" }
            appendLog("panel: " + SystemAudio.choose(d, input: true))
        case "suggestions": TypingSuggest.on.toggle()
        case "copy_unlanded": stripe.copyLast()
        case "dictionary": p.close(); menuBar.dictionary()
        case "history": p.close(); menuBar.history()
        case "settings": p.close(); menuBar.settings()
        case "pause":                              // v100: the floating bar's pause button, now on the Dictate tab
            guard stripe.recorder.recording else { return "no dictation is running" }
            stripe.togglePause()
        case "update": p.close(); Updater.checkAtStart(delay: 0, manual: true)
        case "quit", "use_other":
            if stripe.recorder.recording || stripe.busy { return "not while a dictation is open" }
            if Retake.job != nil { return "wait, a dictation is still being worked on" }
            p.close()
            if a == "use_other" { return Exclusive.use(v) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { menuBar.quit() }       // v102: the page gets its answer first
        default: return "unknown action \(a)"
        }
        return nil
    }

    /// words of an earlier dictation typed where he was; nil = on its way
    static func typeAgain(_ text: String) -> String? {
        if stripe.recorder.recording || stripe.busy { return "finish the dictation first" }
        shared.close()
        shared.inHisApp {
            stripe.lastText = text
            Typer.insert(text) { l in if l == .nowhere { stripe.notLanded("did not land") } }
            appendLog("panel: typed again from History (\(text.count) characters)")
        }
        return nil
    }

    /// v86: a dictation that was not written down (offline): its audio again through the engine chosen now; the text goes into
    /// History as a new version and is typed at the cursor of the app in front
    static func retry(_ id: String) {
        let lang = (recentLang[id] ?? HearEngine.current.lang)
        let h = HearEngine(id: Slot.engine(lang), lang: lang)
        stripe.say("writing down the dictation of \(recentTime[id] ?? "earlier") again…", Ink.amber)
        shared.giveBackKeys()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Hear.run(h, wav: History.audio(id)).result
            DispatchQueue.main.async {
                switch r {
                case .failure(let e): stripe.say("still not written down: " + e.message, Ink.red); appendLog("panel: retry \(id) failed: \(e.message)")
                case .success(let t):
                    let text = Fix.after(t, lang: lang, chat: nil)
                    if let d = try? Data(contentsOf: History.folder.appendingPathComponent(id).appendingPathComponent("entry.json")),
                       var e = try? History.coder().1.decode(Entry.self, from: d) {
                        var v = Version(at: Date(), hear: h.title, style: "retried from the panel", lang: lang, heard: t, text: text)
                        v.landed = "typed (retry)"
                        e.append(v); History.save(e)
                    }
                    stripe.lastText = text
                    Typer.insert(text) { l in if l == .nowhere { stripe.notLanded("did not land") } }
                    appendLog("panel: retry \(id) written down (\(text.count) characters) and typed")
                    refreshHistory()
                }
            }
        }
    }

    // MARK: the two switches = the text mode and the correction model of every language slot (global, Marko: "These are the global switches")

    static var grammarOn: Bool { StyleEngine.current != .off && [.correct, .styleCorrect].contains(TextMode.current) }
    static var styleOn: Bool { StyleEngine.current != .off && [.style, .styleCorrect].contains(TextMode.current) }

    static func setMode(_ m: TextMode) {
        let d = UserDefaults.standard
        for l in HearEngine.langs {
            d.set(m.rawValue, forKey: Slot.key("textMode", l))
            if m != .plain && Slot.correction(l) == .off { Slot.setCorrection(Slot.lastCorrection, l) }
        }
        appendLog("panel: dictation text mode \(m.rawValue) for EN, HR and AUTO (correction model \(StyleEngine.current.title))")
    }

    // MARK: the action's end (called from Stripe.correctDone)

    static func fixDone(_ ok: Bool, _ line: String) {
        if fixKind != nil || !line.isEmpty { fixLine = line; fixOK = ok }
        fixKind = nil; fixStart = nil
        shared.win?.keyAllowed = true
        shared.lastState = ""; shared.push()
    }

    // MARK: the state (everything the page shows)

    static func state() -> [String: Any] {
        let r = stripe.recorder
        let st = r.recording ? (r.paused ? "paused" : "recording") : Correct.working ? "fixing" : (stripe.busy || stripe.styling) ? "writing" : "idle"
        let h = HearEngine.current
        let engines: [[String: Any]] = stripe.engineItems().compactMap { i in
            guard let id = i.representedObject as? String else { return nil }
            return ["id": id, "label": i.title, "on": i.state == .on, "ok": i.isEnabled] as [String: Any]
        }
        let cur = SystemAudio.current(input: true)
        let mics: [[String: Any]] = SystemAudio.list(input: true).map { ["uid": $0.uid, "name": $0.name, "on": $0.uid == cur?.uid, "virtual": $0.virtual] as [String: Any] }
        var fix: [String: Any] = ["working": Correct.working, "undo": Correct.last != nil && !Correct.working, "line": fixLine]
        if let k = fixKind { fix["kind"] = k.rawValue }
        if let s = fixStart { fix["seconds"] = Int(Date().timeIntervalSince(s)) }
        if let a = frontApp { fix["app"] = a }
        if let o = fixOK { fix["ok"] = o }
        var stats = recentStats
        stats["lines"] = HotKey.lines() + Stages.lines() + (Ring.order(.assemblyai).first.map { ["AssemblyAI key in use: " + Ring.name(.assemblyai, $0)] } ?? []) + ["Route: " + (Frankfurt.badge == "FRA" ? "Frankfurt relay" : "direct")]
        let route = Frankfurt.badge == "FRA" ? "Frankfurt" : "direct"
        var o: [String: Any] = [:]
        o["version"] = appVersion; o["state"] = st; o["elapsed"] = Int(r.elapsed); o["lang"] = h.lang
        o["engine"] = ["id": h.id, "name": h.spec.short] as [String: Any]
        o["engines"] = engines
        o["route"] = "route: " + route
        o["hotkeys"] = "\(HotKey.chosen) English · \(HotKey.chosenHR) Croatian"
        o["grammar"] = grammarOn; o["style"] = styleOn; o["correction_model"] = StyleEngine.current.title
        o["unlanded"] = stripe.unlanded && !stripe.lastText.isEmpty
        o["suggestions"] = TypingSuggest.on
        o["limit"] = Correct.limit; o["fix"] = fix; o["history"] = recent
        o["mic"] = ["name": cur?.name ?? "—", "list": mics] as [String: Any]
        o["stats"] = stats; o["open"] = shared.isOpen; o["dashboard"] = SettingsWeb.shared.isOpen
        o["front"] = ["app": frontApp ?? "", "pid": Int(frontPid)] as [String: Any]
        o["take"] = Retake.live()                       // v89: the job of History's transcribe again
        o["cut"] = Chunker.on; o["cut_seconds"] = Chunker.pauseSeconds; o["chunks"] = r.recording ? Chunker.shared.cuts : 0
        return o
    }

    // MARK: the last five dictations and the counts (read off the main thread, cached)

    static var recent: [[String: Any]] = []
    static var recentText: [String: String] = [:]
    static var recentLang: [String: String] = [:]
    static var recentTime: [String: String] = [:]
    static var recentStats: [String: Any] = [:]
    private static var historyAt = Date.distantPast
    private static var historyBusy = false

    static func refreshHistoryIfOld() { if Date().timeIntervalSince(historyAt) > 10 { refreshHistory() } }

    static func refreshHistory() {
        guard !historyBusy else { return }
        historyBusy = true
        DispatchQueue.global(qos: .utility).async {
            let (list, texts, stats) = readHistory()
            DispatchQueue.main.async {
                recent = list; recentText = texts; recentStats = stats
                for r in list { if let id = r["id"] as? String { recentLang[id] = r["lang"] as? String; recentTime[id] = r["time"] as? String } }
                historyAt = Date(); historyBusy = false
                shared.lastState = ""; shared.push()
            }
        }
    }

    static func firstWords(_ t: String, _ n: Int = 4) -> String {
        let w = t.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        return w.prefix(n).joined(separator: " ") + (w.count > n ? "…" : "")
    }

    static func readHistory() -> ([[String: Any]], [String: String], [String: Any]) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: History.folder.path)) ?? []).filter { $0.first?.isNumber == true }.sorted(by: >)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        let today = f.string(from: Date()), weekStart = f.string(from: Date().addingTimeInterval(-6 * 86400))
        let dec = History.coder().1
        func entry(_ id: String) -> Entry? {
            (try? Data(contentsOf: History.folder.appendingPathComponent(id).appendingPathComponent("entry.json"))).flatMap { try? dec.decode(Entry.self, from: $0) }
        }
        var list: [[String: Any]] = [], texts: [String: String] = [:]
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        for id in names.prefix(12) where list.count < 5 {
            guard let e = entry(id) else { continue }
            let v = e.versions.first ?? e.latest
            let text = e.latest.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.style == History.pendingStyle { continue }                         // still being written down
            let (tag, failed, why) = History.tag(e)
            let shown: String = failed ? "(" + why + ")" : firstWords(text)
            let canRetry = e.latest.style.hasPrefix("failed") && History.hasAudio(id)
            let row: [String: Any] = ["id": id, "time": tf.string(from: v.at), "words": shown, "tag": tag, "failed": failed, "retry": canRetry, "lang": v.lang]
            list.append(row)
            if !failed { texts[id] = text }
        }
        let todays = names.filter { $0.hasPrefix(today) }
        var words = 0
        for id in todays.prefix(400) { if let e = entry(id) { words += e.latest.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count } }
        let week = names.filter { String($0.prefix(8)) >= weekStart }.count
        return (list, texts, ["today": todays.count, "words": words, "week": week])
    }

    // MARK: the picture without the screen (debug door, --panel-shot)

    private static var shotWin: NSWindow?
    private static var shotWeb: WKWebView?
    private static var shotNav: ShotNav?

    final class ShotNav: NSObject, WKNavigationDelegate {
        let done: (WKWebView) -> Void
        init(_ done: @escaping (WKWebView) -> Void) { self.done = done }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done(w) }
    }

    /// draws the page with `state` in a window far off every screen and writes a PNG (2x); calls back with the size or an error
    static func shot(to url: URL, state: [String: Any], done: @escaping (String?, CGSize) -> Void) {
        let w = shotWeb ?? WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 1200))
        shotWeb = w
        if shotWin == nil {
            let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: 1200), styleMask: [.borderless], backing: .buffered, defer: false)
            win.contentView = w; win.isReleasedWhenClosed = false
            win.orderFrontRegardless()                   // ordered in so WebKit paints, but 20000 points away from every screen
            shotWin = win
        }
        var finished = false
        let timeout = DispatchWorkItem { if !finished { finished = true; done("the page did not load in 10 s", .zero) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        shotNav = ShotNav { web in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                web.evaluateJavaScript("document.body.scrollHeight") { h, _ in
                    let height = CGFloat((h as? NSNumber)?.doubleValue ?? 900)
                    shotWin?.setContentSize(NSSize(width: width, height: height))
                    web.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        let c = WKSnapshotConfiguration(); c.rect = NSRect(x: 0, y: 0, width: width, height: height); c.snapshotWidth = NSNumber(value: Double(width * 2))
                        web.takeSnapshot(with: c) { img, err in
                            guard !finished else { return }
                            finished = true; timeout.cancel()
                            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                                  let png = rep.representation(using: .png, properties: [:]) else { done("no picture: \(err?.localizedDescription ?? "nil")", .zero); return }
                            do { try png.write(to: url); done(nil, CGSize(width: width, height: height)) } catch { done("cannot write \(url.path): \(error.localizedDescription)", .zero) }
                        }
                    }
                }
            }
        }
        w.navigationDelegate = shotNav
        w.setValue(false, forKey: "drawsBackground")
        w.loadHTMLString(pageHTML(state: state), baseURL: nil)
    }

    /// an example state for `--panel-shot` (no running app needed); every value is an example
    static func exampleState(_ which: String) -> [String: Any] {
        let rec = which == "recording"
        return ["version": appVersion, "state": rec ? "recording" : "idle", "elapsed": rec ? 47 : 0, "lang": "en",
                "engine": ["id": "groq_v3", "name": "Groq large-v3"], "route": "route: direct", "hotkeys": "F1 English · F2 Croatian",
                "grammar": true, "style": false, "unlanded": false, "suggestions": false, "limit": Correct.limit,
                "fix": ["working": false, "undo": false, "line": "", "app": "TextEdit"] as [String: Any],
                "history": [["id": "1", "time": "09:46", "words": "example dictation number one…", "tag": "typed"],
                            ["id": "2", "time": "09:44", "words": "example dictation number two…", "tag": "pasted"]],
                "engines": [["id": "groq_v3", "label": "Groq large-v3 (example)", "on": true, "ok": true] as [String: Any]],
                "mic": ["name": "example microphone", "list": [String]()] as [String: Any],
                "stats": ["today": 0, "words": 0, "week": 0, "lines": ["example"]] as [String: Any]]
    }
}

// MARK: the debugging layer's door (on the local API, 127.0.0.1:8865; modules/debug-layer.md)

enum DebugDoor {
    /// runs `f` on the main thread and waits; nil when the main thread did not answer in time (it is busy)
    static func onMain<T>(_ secs: Double, _ f: @escaping () -> T) -> T? {
        if Thread.isMainThread { return f() }
        let box = Box<T>()
        let s = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { box.v = f(); s.signal() }
        return s.wait(timeout: .now() + secs) == .success ? box.v : nil
    }
    final class Box<T> { var v: T? }
    static let busy: [String: Any] = ["error": "main thread busy over 3 s"]
    static let routes = ["GET /debug", "GET /debug/state", "POST /debug/do {\"action\", \"value\"?}", "GET /debug/shot?out=/path.png[&example=idle|recording]", "GET /debug/log?lines=N"]
    static let actions = ["open", "close", "toggle", "record", "grammar", "style", "cut", "cut_seconds <1-5>", "retry_history <id>", "fix_grammar", "fix_style", "fix_undo", "type_history <id>",
                          "take_again <id> <engine> <en|hr|auto>", "take_grammar <id> <version>", "take_style <id> <version>", "take_keep <id> <version>",
                          "take_copy <id> <version>", "take_type <id> <version>", "take_undo <id>", "take_test </path/recording.wav>",
                          "lang <en|hr|auto>", "engine <id>", "mic <uid>", "suggestions", "copy_unlanded", "dictionary", "history", "settings", "pause", "update", "quit", "use_other <wispr|speechify>"]

    static func route(_ method: String, _ path: String, _ body: Data, query: String) -> (Int, [String: Any]) {
        let q = Dictionary(query.split(separator: "&").map { kv -> (String, String) in
            let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
            return (p[0], p.count > 1 ? (p[1].removingPercentEncoding ?? p[1]) : "")
        }, uniquingKeysWith: { a, _ in a })
        switch (method, path) {
        case ("GET", "/debug"), ("GET", "/debug/"):
            return (200, ["routes": routes, "actions": actions, "version": appVersion])
        case ("GET", "/debug/state"):
            guard let s = onMain(3, { QuickPanel.state() }) else { return (503, busy) }
            return (200, s)
        case ("POST", "/debug/do"):
            let b = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:]
            guard let a = b["action"] as? String else { return (400, ["error": "send {\"action\": ..., \"value\"?: ...}", "actions": actions]) }
            let v = (b["value"] as? String) ?? (b["value"].map { "\($0)" } ?? "")
            guard let r = onMain(3, { () -> [String: Any] in
                let err = QuickPanel.perform(a, v)
                var o: [String: Any] = ["ok": err == nil, "action": a, "state": QuickPanel.state()]
                if let err { o["error"] = err }
                return o
            }) else { return (503, busy) }
            return (200, r)
        case ("GET", "/debug/shot"):
            let out = URL(fileURLWithPath: ((q["out"] ?? "").isEmpty ? NSTemporaryDirectory() + "vox-panel.png" : (q["out"]! as NSString).expandingTildeInPath))
            let s = DispatchSemaphore(value: 0)
            var res: (String?, CGSize) = ("no answer", .zero)
            DispatchQueue.main.async {
                let st = q["example"].map { QuickPanel.exampleState($0) } ?? QuickPanel.state()
                QuickPanel.shot(to: out, state: st) { e, size in res = (e, size); s.signal() }
            }
            guard s.wait(timeout: .now() + 15) == .success else { return (503, ["error": "no picture in 15 s"]) }
            if let e = res.0 { return (500, ["error": e]) }
            return (200, ["path": out.path, "width": Int(res.1.width), "height": Int(res.1.height), "scale": 2])
        case ("GET", "/debug/log"):
            let n = Int(q["lines"] ?? "") ?? 60
            let lines = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").components(separatedBy: "\n")
            return (200, ["lines": Array(lines.suffix(max(1, min(n, 2000))))])
        default:
            return (404, ["error": "no such debug route", "routes": routes])
        }
    }
}
