// v33 THE DISPLAY IN THE MENU BAR, v37 ALWAYS THERE (Marko, 16.11.2026: "I want that this menu bar item is always there. I cannot
// detach it ... application can be quick menu bar item. So we are discarding small display at the top of the blob. Blob can be
// closed and application stay open. To close application one needs to click on this status line in the menu bar").
// The display is ONE view (StatusLine): it lives only in this status item's button. Same text, same states,
// same hairline meter. The item is as long as the words (variable length), so nothing is cut; if the menu bar is crowded
// macOS may hide it. v100 (Marko, 22.12.2026: "When I hover over the menu item of Vox, it gives me some kind of pop-up ... Don't give
// me anything. When I click, I open my web page with settings and that's it"): nothing on hover, no menu; a left click
// opens the settings page in his browser, always (v130: the RIGHT click gives the small menu: Settings, Quit app). Quit and Check for update are on that page (Settings, App).
// Place: the autosaveName and a preferred position near 0 ask for the slot nearest the system icons and the clock.
import AppKit

final class MenuDisplay: NSObject {
    static let shared = MenuDisplay()
    static let name = "VoiceToTextBar"
    private var item: NSStatusItem?
    private var visObs: NSKeyValueObservation?
    private var timer: Timer?
    private var shownWidth: CGFloat = 0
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
        it.menu = nil
        item = it
        if let b = it.button { b.target = self; b.action = #selector(panelClicked); b.sendAction(on: [.leftMouseUp, .rightMouseUp]) }
        // always there: if it is taken out of the bar, it comes back
        visObs = it.observe(\.isVisible, options: [.new]) { i, _ in
            if !i.isVisible { DispatchQueue.main.async { i.isVisible = true } }
        }
        guard let button = it.button else { return }
        let line = s.statusLine
        button.addSubview(line)
        vox.isHidden = true
        button.addSubview(vox)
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
        t.textColor = NSColor(srgbRed: 233.0 / 255, green: 133.0 / 255, blue: 59.0 / 255, alpha: 1)   // v132: the kit orange #e9853b, the default of his menu-bar apps (Marko 26.12.2026)
        t.alignment = .center
        return t
    }()
    private var active: Bool {
        guard let s = stripe else { return false }
        return s.recorder.recording || s.busy || (s.unlanded && !s.lastText.isEmpty) || s.suggesting
    }
    var button: NSStatusBarButton? { item?.button }
    /// the colour the resting view (the word VOX) is drawn in, as #rrggbb (flag --bar-colour, tests/bar_colour_test.py)
    var restColourHex: String {
        guard let c = vox.textColor?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    @objc func panelClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showRightMenu(); return }
        appendLog("menu bar: click, the settings page"); openPage()
    }
    // v130 (Marko, 26.12.2026: "what is missing in Vox is right mouse button on the menu bar ... This is our standard. Right mouse
    // button in the menu bar has some options. Right now I want to have option quit app. Any app which is in menu bar should have
    // this option ... which are skipping this web interface of settings"): the right button gives a small menu, no page needed
    static let rightMenuTitles = ["Settings", "Quit app"]
    func rightMenu() -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        let a = NSMenuItem(title: MenuDisplay.rightMenuTitles[0], action: #selector(menuSettings), keyEquivalent: ""); a.target = self; m.addItem(a)
        m.addItem(.separator())
        let q = NSMenuItem(title: MenuDisplay.rightMenuTitles[1], action: #selector(menuQuit), keyEquivalent: ""); q.target = self
        // never while a take is open (as the page's Close app): shown, greyed
        if let s = stripe, s.recorder.recording || s.busy { q.isEnabled = false }
        m.addItem(q)
        return m
    }
    private func showRightMenu() {
        guard let it = item else { return }
        appendLog("menu bar: right click, the menu (\(MenuDisplay.rightMenuTitles.joined(separator: " | ")))")
        it.menu = rightMenu(); it.button?.performClick(nil); it.menu = nil      // the left click keeps opening the page
    }
    @objc private func menuSettings() { openPage() }
    @objc private func menuQuit() { appendLog("menu bar: Quit app from the right click menu"); menuBar.quit() }
    func openPage() { SettingsWeb.openInBrowser(SettingsPage.settingsURL) }
    /// where the item is on the screen (v52: a click on it while suggestions show must not count as a click elsewhere)
    var itemFrame: NSRect? { item?.button?.window?.frame }

    /// the item is as wide as the words (the band is the words plus 16 pt), the band 18 pt high in the 22 pt bar
    private func layout() {
        guard let s = stripe, let it = item, let button = it.button else { return }
        let line = s.statusLine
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
