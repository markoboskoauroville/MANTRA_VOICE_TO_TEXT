// v119 (Marko, 24.12.2026: "My voice to text is frozen"): THE MICROPHONE IS STARTED BESIDE THE APP, NEVER IN IT.
// AVCaptureSession.startRunning() once did not come back for ten minutes: CoreAudio waited for its own sound thread
// (HALB_IOThread::_WaitForState), and it was called on the main thread, so the app took no key. 142 other starts of that day
// answered in 0.066 s (median), the slowest in 0.208 s. A start that has not answered after `limit` is given up.
import Foundation
import AVFoundation

enum CaptureStart {
    static let limit = 3.0

    /// who comes first, the answer or the limit: the first one gets `done`, and nothing here holds it after that.
    /// v126 (VM2): the timer of the limit kept `done` for its 3 s, and with it the session a restart had replaced; when that one was
    /// freed, 3.0 s after the restart, the new recording went on as digital zero (8 of 8 restarted takes of v125). A cancelled
    /// DispatchWorkItem would not do: it keeps its closure until its deadline.
    private final class Race {
        private let lock = NSLock()
        private var done: ((Bool) -> Void)?
        init(_ done: @escaping (Bool) -> Void) { self.done = done }
        func first() -> ((Bool) -> Void)? { lock.lock(); defer { done = nil; lock.unlock() }; return done }
    }

    /// `work` opens the microphone (true: it runs); `done` gets the answer on the main thread, false also when it was given up;
    /// `late` runs when a start that was given up answers after all: its microphone has to be closed.
    static func run(_ name: String, limit: Double, work: @escaping () -> Bool, late: @escaping () -> Void, done: @escaping (Bool) -> Void) {
        let race = Race(done), t0 = Date()
        // a queue of its own for every start: one that hangs for ever never stands in the way of the next
        let queue = DispatchQueue(label: "vox.capture.start", qos: .userInteractive)
        appendLog("microphone: startRunning on \(name)")
        let start = {
            let ok = work(), secs = Date().timeIntervalSince(t0)
            if let done = race.first() {
                appendLog(String(format: "microphone: startRunning %@ after %.3f s", ok ? "answered" : "refused", secs))
                DispatchQueue.main.async { done(ok) }
            } else {
                appendLog(String(format: "microphone: startRunning answered after %.1f s, too late: closed", secs))
                late()
            }
        }
        queue.async(execute: start)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
            guard let done = race.first() else { return }
            appendLog(String(format: "microphone: startRunning did not answer in %.1f s on %@: given up", limit, name))
            done(false)
        }
    }

    /// a session is closed beside the app too
    static func stop(_ s: AVCaptureSession?) {
        guard let s else { return }
        DispatchQueue.global().async { s.stopRunning() }
    }

    // MARK: --selftest (no microphone, no speakers, not his settings)
    private final class Count { var n = 0 }

    static func selfTests() -> [(String, Bool)] {
        func wait(_ most: Double, _ until: () -> Bool) {
            let end = Date().addingTimeInterval(most)
            while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        Duck.testVolume = 0.8; Duck.up(force: true); Duck.testVolume = 0.8          // nothing left by a run before
        let r = Recorder(), hang = DispatchSemaphore(value: 0), ticks = Count()
        r.startLimit = 1
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in ticks.n += 1 }
        Duck.down()
        let ducked = Duck.testVolume == Duck.level
        // CoreAudio does not answer (6 s here, ten minutes on 24.12.2026)
        r.testRun = { _ = hang.wait(timeout: .now() + 6); return true }
        var first: Bool?, second: Bool?
        let t0 = Date()
        r.start { first = $0 }
        let returned = Date().timeIntervalSince(t0)
        wait(3) { first != nil }
        let given = Date().timeIntervalSince(t0), during = ticks.n, back = Duck.testVolume, idle = !r.recording
        r.testRun = { true }
        r.start { second = $0 }
        wait(2) { second != nil }
        let next = second == true && r.recording
        hang.signal()                                       // the first one answers after all
        wait(0.5) { false }
        let still = r.recording && first == false
        timer.invalidate()
        // v126: what `done` holds (the replaced session) is free as soon as the start has answered, not at the limit
        var held: Count? = Count(), answered = false
        weak var left = held
        run("a test", limit: 2, work: { true }, late: {}) { [held] _ in _ = held; answered = true }
        held = nil
        let t1 = Date()
        wait(1.5) { answered && left == nil }
        let freed = answered && left == nil, after = Date().timeIntervalSince(t1)
        Duck.testVolume = nil
        return [("a start that hangs leaves the main thread free (back after \(String(format: "%.2f", returned)) s, \(during) ticks in \(String(format: "%.2f", given)) s)",
                 returned < 0.2 && during >= 10),
                ("a start that hangs is given up at its limit", first == false && given < 2 && idle),
                ("a start that hangs: the speakers are back at their value", ducked && back == 0.8),
                ("a start that hangs: the next start works", next),
                ("a start that hangs: its late answer changes nothing", still),
                ("a start that answered holds nothing until its limit (free after \(String(format: "%.2f", after)) s of 2)", freed)]
    }
}
