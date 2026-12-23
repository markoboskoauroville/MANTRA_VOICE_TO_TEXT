// Exclusive.swift (v16, 14.11.2026). Marko: "The idea is that one replaces the other. If I open my own engine, voice to
// text, then it closes Speechify automatically. If I open Speechify manually, my own engine disappears. So they are
// mutually exclusive." F1 belongs to whichever of the two is running.
//
// No loop: this app only ever quits Speechify at its own start (pids already running then are remembered and ignored by
// the launch watcher), and quits ITSELF when a Speechify launches later. Speechify is never started from here.
import AppKit

enum Exclusive {
    static let prefix = "com.cliffweitzman.speechify"      // Speechify Voice AI: com.cliffweitzman.speechifymacagent
    static var ignored = Set<pid_t>()                       // the ones this app is closing at its own start
    static var quitting = false

    static func speechifyApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { ($0.bundleIdentifier ?? "").hasPrefix(prefix) }
    }

    /// v102 (Marko, 23.12.2026: "add link to other voice to text provider so they can replace vox"): found by bundle id
    static let others: [(id: String, name: String, bundle: String)] = [
        ("wispr", "Wispr Flow", "com.electron.wispr-flow"),
        ("speechify", "Speechify", "com.cliffweitzman.speechifymacagent")]

    static func otherURL(_ bundle: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) }

    static func othersState() -> [[String: Any]] { others.map { ["id": $0.id, "name": $0.name, "installed": otherURL($0.bundle) != nil] } }

    /// only one of the three at a time (Marko, 23.12.2026): the program not chosen is closed as well; then Vox goes
    private static func closeRest(but id: String, then: @escaping () -> Void) {
        let rest = NSWorkspace.shared.runningApplications.filter { a in
            others.contains { $0.id != id && (a.bundleIdentifier ?? "") == $0.bundle }
        }
        for a in rest { appendLog("exclusive: closing \(a.bundleIdentifier ?? "?") too: one of the three at a time"); a.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (rest.isEmpty ? 0 : 3)) {
            for a in rest where !a.isTerminated { a.forceTerminate() }
            then()
        }
    }

    /// the other program is started first; Vox quits only when it did start, so he is never left without dictation
    static func use(_ id: String) -> String? {
        guard let o = others.first(where: { $0.id == id }) else { return "no such program" }
        guard let url = otherURL(o.bundle) else { return "\(o.name) is not installed" }
        appendLog("exclusive: starting \(o.name) in Vox's place")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            DispatchQueue.main.async {
                if let error { appendLog("exclusive: \(o.name) did not start: \(error.localizedDescription)"); Toast.show("\(o.name) did not start", good: false); return }
                closeRest(but: o.id) { menuBar.quit() }
            }
        }
        return nil
    }

    /// At launch: Speechify running means it is asked to quit; still alive after 4 s means force.
    static func start() {
        let running = speechifyApps()
        for a in running {
            ignored.insert(a.processIdentifier)
            appendLog("exclusive: Speechify (\(a.bundleIdentifier ?? "?"), pid \(a.processIdentifier)) is running: asking it to quit")
            a.terminate()
        }
        if !running.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                for a in running where !a.isTerminated {
                    appendLog("exclusive: Speechify pid \(a.processIdentifier) still alive after 4 s: force quit")
                    a.forceTerminate()
                }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  (a.bundleIdentifier ?? "").hasPrefix(prefix), !ignored.contains(a.processIdentifier) else { return }
            appendLog("exclusive: Speechify launched (pid \(a.processIdentifier)): F1 released, quitting")
            quitForSpeechify()
        }
    }

    /// F1 released first, then a clean quit, no dialog, no confirmation.
    static func quitForSpeechify() {
        if quitting { return }
        quitting = true
        stripe.releaseKeys()
        NSApp.terminate(nil)
    }
}
