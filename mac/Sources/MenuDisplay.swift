// v33 THE DISPLAY IN THE MENU BAR, v37 ALWAYS THERE (Marko, 16.11.2026: "I want that this menu bar item is always there. I cannot
// detach it ... application can be quick menu bar item. So we are discarding small display at the top of the blob. Blob can be
// closed and application stay open. To close application one needs to click on this status line in the menu bar").
// The display is ONE view (BandField, the status line): it lives only in this status item's button. Same text, same states,
// same hairline meter. The item is as long as the words (variable length), so nothing is cut; if the menu bar is crowded
// macOS may hide it. A click opens the menu: Show / Hide the blob, Settings, History, Quit (Quit only from here).
// Place: the autosaveName and a preferred position near 0 ask for the slot nearest the system icons and the clock.
import AppKit

final class MenuDisplay: NSObject {
    static let shared = MenuDisplay()
    static let name = "VoiceToTextBar"
    private var item: NSStatusItem?
    private var visObs: NSKeyValueObservation?
    private var timer: Timer?
    private var shownWidth: CGFloat = 0
    private var copyMode = false
    private weak var stripe: Stripe?

    func setup(_ s: Stripe) {
        stripe = s
        DispatchQueue.main.async { self.enable() }       // the globals (menuBar) exist once main.swift has run
    }

    private func enable() {
        guard let s = stripe else { return }
        let d = UserDefaults.standard
        d.set(true, forKey: "NSStatusItem Visible " + MenuDisplay.name)       // a Cmd-drag out of the bar is undone at the next start
        let key = "NSStatusItem Preferred Position " + MenuDisplay.name
        // v75 (Marko, 5.12.2026: "automatically position my Vox icon to be last in the menu bar, so it is never under the camera
        // notch"): at every start the place is reset to the far right (next to Control Centre and the clock), even after a Cmd-drag
        d.set(0, forKey: key)
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        it.autosaveName = MenuDisplay.name
        it.isVisible = true
        it.button?.setAccessibilityLabel("Vox to Txt (Mantra) display")
        // v88 (Marko, 22.12.2026: "when I click on it, I want to have a dashboard"): no menu; a left or right click opens the dashboard
        it.menu = nil
        item = it
        if let b = it.button { b.target = self; b.action = #selector(panelClicked); b.sendAction(on: [.leftMouseUp, .rightMouseUp]) }
        // always there: if it is taken out of the bar, it comes back
        visObs = it.observe(\.isVisible, options: [.new]) { i, _ in
            if !i.isVisible { DispatchQueue.main.async { i.isVisible = true } }
        }
        guard let button = it.button else { return }
        let line = s.face.line
        line.removeFromSuperview()
        line.passThrough = true; line.restrictHit = false
        button.addSubview(line)
        vox.isHidden = true
        button.addSubview(vox)
        HoverCard.suppressed = { QuickPanel.shared.isOpen }
        HoverCard.attach(to: it) { [weak self] in self?.hoverContent() ?? HoverCard.Content(name: "Vox to Txt (Mantra)", what: "", state: "") }
        menuBar.item.isVisible = false              // its menu is on the display now
        layout()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.layout() }
        RunLoop.main.add(t, forMode: .common); timer = t
        QuickPanel.watchFront()
        appendLog("menu bar: the display is the menu-bar item (always there)")
        // test hook: open the quick panel for a few seconds (v85: the panel took the menu's place), then close it again
        DistributedNotificationCenter.default().addObserver(forName: .init("com.mantra.voicetotext.openmenu"), object: nil, queue: .main) { [weak self] n in
            let secs = (n.object as? String).flatMap(Double.init) ?? 6
            QuickPanel.shared.open(from: self?.item?.button)
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) { QuickPanel.shared.close() }
        }
    }

    // v74 (Marko, 5.12.2026: "when it's not active, it just say VOX. When you start to transcribe, then this ... menu bar is
    // normal full size"): idle = the short word VOX only; recording, paused, writing, a take that did not land, or suggestions
    // showing = the full status line as before.
    private let vox: NSTextField = {
        let t = NSTextField(labelWithString: "VOX")
        t.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)   // v77: 10.5 pt gives 8 cap rows, even, so 24 pt bar centres to the pixel (v76 had 7.3 rows, 0.4 px high)
        t.textColor = NSColor(srgbRed: 0.910, green: 0.627, blue: 0.478, alpha: 1)   // v76: COPPER #e8a07a like the other Mantra apps (Marko 15.12.2026)
        t.alignment = .center
        return t
    }()
    private var active: Bool {
        guard let s = stripe else { return false }
        return s.recorder.recording || s.busy || (s.unlanded && !s.lastText.isEmpty) || s.suggesting
    }
    var button: NSStatusBarButton? { item?.button }
    @objc func panelClicked() { appendLog("menu bar: click, the dashboard"); SettingsWeb.shared.show() }
    /// where the item is on the screen (v52: a click on it while suggestions show must not count as a click elsewhere)
    var itemFrame: NSRect? { item?.button?.window?.frame }

    /// the hover card (kit menubar-hover)
    func hoverContent() -> HoverCard.Content {
        let r = stripe?.recorder
        let secs = Int(r?.elapsed ?? 0)
        let (st, col): (String, NSColor) = (r?.recording ?? false) ? ((r?.paused ?? false) ? ("PAUSED", .systemOrange) : ("RECORDING", .systemRed))
            : (stripe?.busy ?? false) ? ("WRITING", .systemYellow) : ("READY", .systemGreen)
        let d = UserDefaults.standard
        func eng(_ l: String) -> String { let id = d.string(forKey: "engine_" + l) ?? "assemblyai"; return Catalog.byId(id).map { Stats.name($0, l) } ?? id }
        var lines = ["English: " + eng("en"), "Croatian: " + eng("hr"), "Route: " + (Frankfurt.badge == "FRA" ? "Frankfurt relay" : "direct")]
        if r?.recording ?? false { lines.insert(String(format: "Take: %d:%02d", secs / 60, secs % 60), at: 0) }
        return HoverCard.Content(name: "Vox to Txt (Mantra)", what: "Press F1, talk, the text is typed at the cursor", state: st, stateColor: col, lines: lines)
    }

    // v45 (Marko, 17.11.2026: "if the text do not land ... I want to then click on menu bar item, and then it copies the text, and
    // second click lands as normal click"): while the take did not land the item has no menu and its click copies that take's
    // text; once copied (or a new take lands) the menu is back and the next click opens it
    // v51: while typing suggestions are showing, a click on the item puts the first one in (the menu is back when they are gone)
    private var suggestMode = false
    private func syncCopyMode() {
        guard let s = stripe, let it = item, let b = it.button else { return }
        let want = s.unlanded && !s.lastText.isEmpty
        let wantSuggest = !want && s.suggesting
        guard want != copyMode || wantSuggest != suggestMode else { return }
        if want != copyMode, want { appendLog("menu bar: the take did not land: the first click copies it") }
        copyMode = want; suggestMode = wantSuggest
        if want || wantSuggest {
            it.menu = nil
            b.target = self; b.action = want ? #selector(copyClicked) : #selector(suggestionClicked)
            b.sendAction(on: .leftMouseDown)
        } else {
            it.menu = nil                                  // v88: the dashboard, not the menu
            b.target = self; b.action = #selector(panelClicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }
    @objc func copyClicked() { stripe?.copyLast() }
    @objc func suggestionClicked() { TypingSuggest.shared.take(0) }

    /// the item is as wide as the words (the band is the words plus 16 pt), the band 18 pt high in the 22 pt bar
    private func layout() {
        syncCopyMode()
        guard let s = stripe, let it = item, let button = it.button else { return }
        let line = s.face.line
        let h = max(18, button.bounds.height - 4)
        if !active {
            line.isHidden = true; vox.isHidden = false
            let vw = ceil(vox.attributedStringValue.size().width) + 10
            if vw != shownWidth { shownWidth = vw; it.length = vw + 6 + 8 }
            let vh = ceil(vox.attributedStringValue.size().height)
            vox.frame = NSRect(x: 7, y: (button.bounds.height - vh) / 2 + 0.35, width: vw, height: vh)   // v79: v77 ink was 0.35 px high at 1x; v78 with minus moved it UP, so plus
            return
        }
        line.isHidden = false; vox.isHidden = true
        let words = line.stringValue.isEmpty ? 0 : ceil(line.attributedStringValue.size().width) + 16
        let w = max(words, 8)
        if w != shownWidth { shownWidth = w; it.length = w + 6 + 8 }
        line.frame = NSRect(x: 7, y: (button.bounds.height - h) / 2, width: w, height: h)
    }
}
