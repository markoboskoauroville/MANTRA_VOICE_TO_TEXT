import AppKit
import AVFoundation
import Accelerate

// v62, Marko, 21.11.2026: "adding a simple ... small ellipse indicator while I'm recording to come at the bottom of the
// screen. That's all bottom of the screen, and it needs to have a spectral analyzer while I'm talking."
//
// A small dark ellipse at the bottom centre of the screen (above the Dock), with 20 spectrum bars from 80 Hz to 8 kHz that move
// with his voice. It shows while a take is recording (not paused), and goes when the take stops. The samples are the ones the
// take's own audio data output already delivers (MicBands.captureOutput calls RecordingIndicator.feed): no second input.
// VG1b (Marko, 23.12.2026: "I need to see the overlay showing which language I am dictating in"): left of the bars stands EN or HR,
// the language the take has at this moment (read on every tick, never kept from its start).
// v112 (Marko, 23.12.2026: "THE STATUS I CAN SEE ON MENU BAR SHOULD BE ALSO UNDER BLOB"): while a take waits for its text, the menu bar's
// own line (StatusLine, its words and colour) stands under the ellipse, read on every tick; the ellipse is raised by that band only then.
// Test hook `.indicator` (userInfo seconds): shows it for N seconds fed by a temporary microphone session, no take.
final class RecordingIndicator {
    static let shared = RecordingIndicator()
    static let bars = 20, N = 2048, LOG2N = vDSP_Length(11)
    static let W: CGFloat = 186, H: CGFloat = 40      // VG1b: 36 wider, the room of the word; the bars keep their size
    static let TILT = 4.5, TOP = -18.0, RANGE = 50.0

    private weak var stripe: Stripe?
    private var panel: NSPanel?
    private var view: BarsView?
    private var note: NoteView?             // v112: the menu bar's line under the ellipse
    private var noteLogged = ""
    private var timer: Timer?
    private var shown = false
    private var testUntil: Date?
    private var testState = "recording"      // v64 hook: recording | paused | transcribing
    private var shownOn: NSRect?            // v65: the frame of the screen the ellipse is on
    private var checkedAt = Date.distantPast
    private var testScreen: Int?             // v64 hook: index in NSScreen.screens; nil = the screen with the mouse
    private var testSession: AVCaptureSession?
    private var testBands: MicBands?

    // the analysis (any thread)
    private static let setup = vDSP_create_fftsetup(LOG2N, FFTRadix(kFFTRadix2))!
    private static let window: [Float] = { var w = [Float](repeating: 0, count: N); vDSP_hann_window(&w, vDSP_Length(N), Int32(vDSP_HANN_DENORM)); return w }()
    private static let lock = NSLock()
    private static var latest = [Double](repeating: -140, count: bars)
    private static var live = false          // only analyse while the indicator is up

    func start(_ s: Stripe) {
        stripe = s
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// called from MicBands for each audio buffer: the last 2048 samples
    static func feed(_ ring: [Float], rate: Double) {
        guard live, ring.count >= N else { return }
        var x = [Float](repeating: 0, count: N)
        vDSP_vmul(ring, 1, window, 1, &x, 1, vDSP_Length(N))
        var re = [Float](repeating: 0, count: N / 2), im = [Float](repeating: 0, count: N / 2)
        var power = [Float](repeating: 0, count: N / 2)
        re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            x.withUnsafeBufferPointer { xp in
                xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: N / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(N / 2)) }
            }
            vDSP_fft_zrip(setup, &split, 1, LOG2N, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(N / 2))
        } }
        let full = Double(N / 2) * Double(N / 2) * 1.5, hz = rate / Double(N)
        var out = [Double](repeating: -140, count: bars)
        for b in 0..<bars {
            let e0 = 80 * pow(100.0, Double(b) / Double(bars)), e1 = 80 * pow(100.0, Double(b + 1) / Double(bars))   // 80 Hz ... 8 kHz
            let lo = max(1, Int(ceil(e0 / hz))), hi = min(N / 2 - 1, max(lo, Int(floor(e1 / hz))))
            var sum = 0.0
            for k in lo...hi { sum += Double(power[k]) }
            var db = sum > 0 ? 10 * log10(sum / full) : -140
            if db > -140 { db += TILT * log2(sqrt(e0 * e1) / 1000) }
            out[b] = db
        }
        lock.lock(); latest = out; lock.unlock()
    }

    /// VG1b: the word in the ellipse (pure: tested by --selftest)
    static func word(_ lang: String) -> String { lang.uppercased() }

    private func tick() {
        let taking0 = stripe.map { $0.recorder.recording && !$0.recorder.paused } ?? false
        // v63: the centre oval is gone; its Paused and Transcribing states live here, in the same ellipse
        let paused0 = stripe.map { $0.recorder.recording && $0.recorder.paused } ?? false
        let working0 = stripe.map { !$0.recorder.recording && $0.busy } ?? false
        let testing = testUntil.map { Date() < $0 } ?? false
        if testUntil != nil && !testing { endTest() }
        let taking = taking0 || (testing && testState == "recording")
        let paused = paused0 || (testing && testState == "paused")
        let working = working0 || (testing && testState == "transcribing")
        mirror(working ? stripe?.statusLine : nil)          // v112: before show, so it comes up at its right size
        if taking {
            if !shown { show(taking0 ? "take" : "hook") }
            RecordingIndicator.lock.lock(); let db = RecordingIndicator.latest; RecordingIndicator.lock.unlock()
            view?.mode = 0; RecordingIndicator.live = true
            view?.take(db)
        } else if paused || working {
            if !shown {
                show(paused ? "paused" : "transcribing")
                if paused && !paused0 { view?.demoShape() }      // hook only: a take that was talking before the pause
            }
            view?.mode = paused ? 1 : 2          // 1: bars frozen and dimmed; 2: a quiet wave runs through the bars
            RecordingIndicator.live = false
            view?.take([])
        } else if shown { hide() }
        // paused is still the same take; while it is written down there is no word
        let word = taking || paused ? RecordingIndicator.word(HearEngine.current.lang) : ""
        if let v = view, v.word != word {
            v.word = word
            if !word.isEmpty { appendLog("indicator: language \(word)") }
        }
        follow()
    }

    private func show(_ why: String) {
        let (sc, idx, rule) = pickScreen()
        shownOn = sc.frame; checkedAt = Date()
        let w = RecordingIndicator.W, h = RecordingIndicator.H
        if panel == nil {
            let r = NSRect(x: 0, y: 0, width: w, height: h)
            let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false
            p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
            let v = BarsView(frame: NSRect(x: 0, y: 0, width: w, height: h))
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.88).cgColor
            v.layer?.cornerRadius = h / 2
            v.layer?.masksToBounds = true
            v.layer?.borderWidth = 0.5
            v.layer?.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
            let both = NSView(frame: r), under = NoteView(frame: .zero)
            both.addSubview(v); both.addSubview(under)
            p.contentView = both
            panel = p; view = v; note = under
            mirror(stripe.flatMap { !$0.recorder.recording && $0.busy ? $0.statusLine : nil })
        }
        let r = place(sc)
        view?.reset()
        RecordingIndicator.live = true
        panel?.alphaValue = 1
        panel?.orderFrontRegardless()
        shown = true
        appendLog("indicator: shown (\(why)) on screen \(idx) by rule \(rule), frame \(NSStringFromRect(r))")
    }

    /// v112: the text under the ellipse is the menu bar's line itself; nil = no text (recording, paused)
    private func mirror(_ line: StatusLine?) {
        guard let n = note, n.show(line), shown else { return }
        if let f = shownOn, let sc = NSScreen.screens.first(where: { $0.frame == f }), let p = panel,
           p.frame.size != RecordingIndicator.size(n.textWidth, within: sc.visibleFrame.width) { _ = place(sc) }
        let words = n.text.drop { $0 == " " || Stripe.braille.contains(String($0)) }
        if !words.isEmpty, words != noteLogged { noteLogged = String(words); appendLog("indicator: under the ellipse: \(words)") }
    }

    /// the panel: the ellipse alone, or raised by the band of the text under it
    static func size(_ textWidth: CGFloat, within: CGFloat) -> NSSize {
        textWidth == 0 ? NSSize(width: W, height: H) : NSSize(width: min(within - 40, max(W, textWidth + 24)), height: H + 4 + NoteView.H)
    }
    private static func arrange(_ size: NSSize, _ bars: NSView?, _ note: NSView?) {
        bars?.frame = NSRect(x: ((size.width - W) / 2).rounded(), y: size.height - H, width: W, height: H)
        note?.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height > H ? NoteView.H : 0)
    }
    private func place(_ sc: NSScreen) -> NSRect {
        let vf = sc.visibleFrame, s = RecordingIndicator.size(note?.textWidth ?? 0, within: vf.width)
        let r = NSRect(x: (vf.midX - s.width / 2).rounded(), y: vf.minY + 14, width: s.width, height: s.height)
        panel?.setFrame(r, display: false)
        RecordingIndicator.arrange(s, view, note)
        return r
    }

    /// --blob-shot: the waiting look, drawn off screen
    static func shot(to url: URL, text: String) -> Bool {
        let line = StatusLine.make(), n = NoteView(frame: .zero), b = BarsView(frame: .zero)
        line.stringValue = Stripe.barLine(text, spin: 3); line.textColor = Ink.amber
        _ = n.show(line)
        let s = size(n.textWidth, within: 1512), both = NSView(frame: NSRect(origin: .zero, size: s))
        arrange(s, b, n); both.addSubview(b); both.addSubview(n)
        b.mode = 2; b.take([])
        guard let rep = both.bitmapImageRepForCachingDisplay(in: both.bounds) else { return false }
        both.cacheDisplay(in: both.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else { return false }
        print("ellipse with its text: \(Int(s.width))x\(Int(s.height)) pt, \(n.text)")
        return true
    }

    // MARK: --selftest
    static func selfTests() -> [(String, Bool)] {
        let bar = StatusLine.make(), n = NoteView(frame: .zero)
        let waits = ["writing it down…", "Chirp 3: no connection, trying again in 3 s (1 of 10)", "auto correct (Claude Opus)…"]
        let same = waits.enumerated().allSatisfy { i, w in
            bar.stringValue = Stripe.barLine(w, spin: i); bar.textColor = Ink.amber
            _ = n.show(bar)
            return n.text == bar.stringValue && n.text.hasSuffix(w) && size(n.textWidth, within: 1512).width >= n.textWidth + 24
        }
        _ = n.show(nil)
        return [("under the ellipse: the menu bar's text in each waiting state", same),
                ("under the ellipse: nothing while he dictates, the size as before", n.text.isEmpty && size(n.textWidth, within: 1512) == NSSize(width: W, height: H))]
    }

    /// v65: the screen of the text cursor (FocusScreen: insertion point, focused element, focused window, the mouse last);
    /// the hook's `screen` stays an override
    private func pickScreen() -> (NSScreen, Int, String) {
        if let i = testScreen, testUntil != nil, NSScreen.screens.indices.contains(i) { return (NSScreen.screens[i], i, "hook override") }
        let r = FocusScreen.resolve()
        return (r.screen, r.index, r.rule)
    }

    /// re-checked while it is up: if the text cursor went to the other screen, the ellipse is there at once (no animation)
    private func follow() {
        guard shown, Date().timeIntervalSince(checkedAt) > 0.3 else { return }
        checkedAt = Date()
        let (sc, idx, rule) = pickScreen()
        guard sc.frame != shownOn else { return }
        shownOn = sc.frame
        let r = place(sc)
        appendLog("indicator: moved to screen \(idx) by rule \(rule), frame \(NSStringFromRect(r))")
    }

    private func hide() {
        shown = false
        RecordingIndicator.live = false
        panel?.orderOut(nil)
        appendLog("indicator: hidden")
    }

    // MARK: test hook (no take): a temporary microphone session feeds the bars
    func test(seconds: Double, state: String = "recording", screen: Int? = nil) {
        if stripe?.recorder.recording == true { appendLog("indicator test: a take is recording, the indicator is already up"); return }
        endTest()
        if shown { hide() }
        testState = state; testScreen = screen
        if state != "recording" {          // paused / transcribing: no microphone needed
            testUntil = Date().addingTimeInterval(seconds)
            appendLog("indicator test: \(state) \(seconds) s screen \(screen.map(String.init) ?? "mouse")")
            return
        }
        guard let dev = InputDevice.current(), let input = try? AVCaptureDeviceInput(device: dev) else { appendLog("indicator test: no microphone"); return }
        let s = AVCaptureSession(), data = AVCaptureAudioDataOutput(), mb = MicBands()
        data.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                              AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: true]
        data.setSampleBufferDelegate(mb, queue: mb.queue)
        guard s.canAddInput(input), s.canAddOutput(data) else { return }
        s.addInput(input); s.addOutput(data)
        RecordingIndicator.live = true
        s.startRunning()
        testSession = s; testBands = mb
        testUntil = Date().addingTimeInterval(seconds)
        appendLog("indicator test: recording \(seconds) s screen \(screen.map(String.init) ?? "mouse")")
    }

    private func endTest() {
        testSession?.stopRunning(); testSession = nil; testBands = nil; testUntil = nil; testScreen = nil; testState = "recording"
    }
}

/// v112: the band under the ellipse
final class NoteView: NSView {
    static let H: CGFloat = 20
    private var words = NSAttributedString()
    var text: String { words.string }
    var textWidth: CGFloat { words.length == 0 ? 0 : ceil(words.size().width) }
    /// true when the text changed
    func show(_ line: StatusLine?) -> Bool {
        let t = line?.stringValue ?? ""
        guard t != text else { return false }
        let cut = NSMutableParagraphStyle(); cut.lineBreakMode = .byTruncatingTail; cut.alignment = .center
        words = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                                                           .foregroundColor: line?.textColor ?? .white, .paragraphStyle: cut])
        needsDisplay = true
        return true
    }
    override func draw(_ r: NSRect) {
        guard words.length > 0 else { return }
        NSColor(calibratedWhite: 0.08, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let h = ceil(words.size().height)
        words.draw(with: NSRect(x: 12, y: (bounds.height - h) / 2, width: bounds.width - 24, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

final class BarsView: NSView {
    private var spec = [Double](repeating: -140, count: RecordingIndicator.bars)
    private var last = CFAbsoluteTimeGetCurrent()
    var mode = 0           // v63: 0 recording, 1 paused (frozen, dim), 2 transcribing (quiet moving wave)
    var word = "" { didSet { if word != oldValue { needsDisplay = true } } }      // VG1b: EN / HR, empty = the bars alone, centred
    func demoShape() { for c in 0..<spec.count { spec[c] = RecordingIndicator.TOP - RecordingIndicator.RANGE * (0.75 - 0.6 * abs(sin(Double(c) * 0.55))) } }
    func reset() { spec = [Double](repeating: -140, count: spec.count); last = CFAbsoluteTimeGetCurrent(); needsDisplay = true }
    func take(_ db: [Double]) {
        if mode == 1 { needsDisplay = true; return }
        if mode == 2 {
            let ph = CFAbsoluteTimeGetCurrent() * 3
            for c in 0..<spec.count { spec[c] = RecordingIndicator.TOP - RecordingIndicator.RANGE * (0.62 - 0.22 * sin(ph - Double(c) * 0.5)) }
            needsDisplay = true; return
        }
        let t = CFAbsoluteTimeGetCurrent(), dt = min(0.2, t - last); last = t
        for c in 0..<spec.count {
            let m = c < db.count ? db[c] : -140
            spec[c] = m > spec[c] ? m : max(m, spec[c] - 90 * dt)         // attack at once, smooth release
        }
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        let n = spec.count, gap: CGFloat = 2.5, w: CGFloat = 3.2
        let barsW = CGFloat(n) * w + CGFloat(n - 1) * gap
        var x0 = (bounds.width - barsW) / 2
        if !word.isEmpty {
            let right: CGFloat = 19
            x0 = bounds.width - right - barsW
            let text = NSAttributedString(string: word, attributes: [
                .font: NSFont.systemFont(ofSize: word.count > 2 ? 10 : 14, weight: .bold),
                .foregroundColor: NSColor(white: 1, alpha: mode == 1 ? 0.6 : 1)])
            let size = text.size(), left: CGFloat = 12
            text.draw(at: NSPoint(x: left + (x0 - left - size.width) / 2, y: (bounds.height - size.height) / 2))
        }
        let maxH = bounds.height - 14
        NSColor(white: 1, alpha: mode == 1 ? 0.4 : (mode == 2 ? 0.6 : 0.92)).setFill()
        for i in 0..<n {
            let f = min(1, max(0, (spec[i] - (RecordingIndicator.TOP - RecordingIndicator.RANGE)) / RecordingIndicator.RANGE))
            let h = max(w, CGFloat(f) * maxH)
            let rect = NSRect(x: x0 + CGFloat(i) * (w + gap), y: (bounds.height - h) / 2, width: w, height: h)
            NSBezierPath(roundedRect: rect, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }
}
