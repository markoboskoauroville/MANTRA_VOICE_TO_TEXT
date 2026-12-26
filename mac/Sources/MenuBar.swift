// v100: what is left of VT in the menu bar (v5): the item with its menu is gone (v37 hid it, v88 took the menu away). The menu-bar
// item is MenuDisplay. Here: the relay's regular look, two test hooks, and the windows the page's buttons open.
import AppKit

final class MenuBar: NSObject {
    private var checkTimer: Timer?

    override init() {
        super.init()
        // v22: the relay is looked at every 20 s while up, with a growing pause while down (RelayWatch), off the main thread
        let c = Timer(timeInterval: 20, repeats: true) { _ in DispatchQueue.global().async { Frankfurt.backgroundCheck() } }
        RunLoop.main.add(c, forMode: .common); checkTimer = c
        DispatchQueue.global().async { _ = Frankfurt.reachable(force: true) }
        Frankfurt.watchNetwork()                         // v69: a network change is looked at at once
        // test hook (v70): the corrections without a mouse: object = grammar | style | undo
        DistributedNotificationCenter.default().addObserver(forName: .init("com.mantra.voicetotext.correct"), object: nil, queue: .main) { n in
            switch n.object as? String { case "grammar": stripe.runCorrection(.grammar); case "style": stripe.runCorrection(.style); case "undo": stripe.undoCorrection(); default: break }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.mantra.voicetotext.toast"), object: nil, queue: .main) { n in
            if let t = n.object as? String { Toast.show(t, good: !t.hasPrefix("Direct")) }      // test hook: --hear ... --toast
        }
    }

    func settings() { SettingsWeb.shared.show(tab: "settings") }
    func dictionary() { DictionaryWindow.shared.show() }          // v83: Words | Emails | Names
    func history() { stripe.openHistory() }
    func quit() {
        if stripe.recorder.recording || stripe.busy { return }       // never while a take is open (as OFF)
        // v130 (Marko 26.12.2026: "when app is closed, also its web UI setting is closed together with it"): an open page
        // is told first (it asks every 2 s and closes itself), then the app goes
        SettingsPage.closing = true
        let open = Date().timeIntervalSince(SettingsPage.lastAsk) < 5
        DispatchQueue.main.asyncAfter(deadline: .now() + (open ? 2.4 : 0)) { NSApp.terminate(nil) }
    }
}
