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
// own line (StatusLine, its words and colour) stands at the ellipse, read on every tick. v113 (Marko, 23.12.2026: "copy the status from the
// menu bar to this wave, at the top, and the model at the bottom"): the status above the wave, the model below; only then is it raised.
// Test hook `.indicator` (userInfo seconds): shows it for N seconds fed by a temporary microphone session, no take.
final class RecordingIndicator {
    static let shared = RecordingIndicator()
    static let bars = 20, N = 2048, LOG2N = vDSP_Length(11)
    static let W: CGFloat = 186, H: CGFloat = 40      // VG1b: 36 wider, the room of the word; the bars keep their size
    static let TILT = 4.5, TOP = -18.0, RANGE = 50.0

    private weak var stripe: Stripe?
    private var panel: NSPanel?
    private var view: BarsView?
    private var note: NoteView?             // v112: the menu bar's line, above the wave
    private var modelNote: NoteView?        // v113: the take's model, below it
    private var closer: NSPanel?            // v120: the X at the upper right, a window of its own: the block itself lets clicks through
    private var noteLogged = ""
    private var timer: Timer?
    private var shown = false
    private var testUntil: Date?
    private var testState = "recording"      // v64 hook: recording | paused | transcribing
    private var shownOn: NSRect?            // v65: the frame of the screen the ellipse is on
    private var checkedAt = Date.distantPast
    private var bottom: CGFloat?            // v117: how high it stands, decided once per take (BlobPlace)
    private var hiddenAt = Date.distantPast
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
        // v119: the microphone did not start: the ellipse says so for a few seconds, its bars still
        let notice = stripe.map { !$0.recorder.recording && !$0.busy && ($0.noticeUntil.map { Date() < $0 } ?? false) } ?? false
        let paused = paused0 || notice || (testing && testState == "paused")
        let working = working0 || (testing && testState == "transcribing")
        mirror(working || notice ? stripe?.statusLine : nil, model: notice ? "" : stripe?.takeModel ?? "")          // v112: before show, so it comes up at its right size
        if taking {
            if !shown { show(taking0 ? "take" : "hook") }
            RecordingIndicator.lock.lock(); let db = RecordingIndicator.latest; RecordingIndicator.lock.unlock()
            view?.mode = 0; RecordingIndicator.live = true
            view?.take(db)
        } else if paused || working {
            if !shown {
                show(paused ? "paused" : "transcribing")
                if paused && !paused0 && !notice { view?.demoShape() }      // hook only: a take that was talking before the pause
            }
            view?.mode = paused ? 1 : 2          // 1: bars frozen and dimmed; 2: a quiet wave runs through the bars
            RecordingIndicator.live = false
            view?.take([])
        } else if shown { hide() }
        // paused is still the same take; while it is written down there is no word
        let word = taking || (paused && !notice) ? RecordingIndicator.word(HearEngine.current.lang) : ""
        if let v = view, v.word != word {
            v.word = word
            if !word.isEmpty { appendLog("indicator: language \(word)") }
        }
        follow()
    }

    private func show(_ why: String) {
        let (sc, idx, rule) = pickScreen()
        // v117: writing the take down is still the same take: the place stays
        if why != "transcribing" || shownOn != sc.frame || Date().timeIntervalSince(hiddenAt) > 2 { decide(sc) }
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
            let both = NSView(frame: r), above = NoteView(frame: .zero), below = NoteView(frame: .zero)
            both.addSubview(v); both.addSubview(above); both.addSubview(below)
            p.contentView = both
            panel = p; view = v; note = above; modelNote = below
            mirror(stripe.flatMap { !$0.recorder.recording && $0.busy ? $0.statusLine : nil }, model: stripe?.takeModel ?? "")
        }
        if closer == nil {
            let c = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CloseView.S, height: CloseView.S), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            c.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
            c.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            c.backgroundColor = .clear; c.isOpaque = false; c.hasShadow = false
            c.ignoresMouseEvents = false; c.hidesOnDeactivate = false
            c.contentView = CloseView { [weak self] in
                self?.stripe?.stopAll("X of the block")
                self?.endTest()
            }
            closer = c
        }
        let r = place(sc)
        view?.reset()
        RecordingIndicator.live = true
        panel?.alphaValue = 1
        panel?.orderFrontRegardless()
        closer?.orderFrontRegardless()
        shown = true
        appendLog("indicator: shown (\(why)) on screen \(idx) by rule \(rule), frame \(NSStringFromRect(r))")
    }

    /// v112: the text is the menu bar's line itself; nil = no text (recording, paused). v113: it stands above the wave, the model below.
    private func mirror(_ line: StatusLine?, model: String) {
        guard let n = note, let m = modelNote else { return }
        let a = n.show(line?.stringValue ?? "", line?.textColor), b = m.show(line == nil ? "" : model, .white)
        guard a || b, shown else { return }
        if let f = shownOn, let sc = NSScreen.screens.first(where: { $0.frame == f }), let p = panel,
           p.frame.size != RecordingIndicator.size(n, m, within: sc.visibleFrame.width) { _ = place(sc) }
        let words = n.text.drop { $0 == " " || Stripe.braille.contains(String($0)) }
        if !words.isEmpty, words != noteLogged { noteLogged = String(words); appendLog("indicator: above the wave: \(words), below: \(m.text)") }
    }

    /// the panel: the ellipse alone, or with the band of the status above it and the band of the model below it
    static func size(_ status: NoteView?, _ model: NoteView?, within: CGFloat) -> NSSize {
        let s = status?.textWidth ?? 0, m = model?.textWidth ?? 0, band = NoteView.H + 4
        return NSSize(width: min(within - 40, max(W, s > 0 ? s + 24 : 0, m > 0 ? m + 24 : 0)), height: H + (s > 0 ? band : 0) + (m > 0 ? band : 0))
    }
    private static func arrange(_ size: NSSize, _ bars: NSView?, _ status: NoteView?, _ model: NoteView?) {
        let low: CGFloat = (model?.textWidth ?? 0) > 0 ? NoteView.H + 4 : 0
        bars?.frame = NSRect(x: ((size.width - W) / 2).rounded(), y: low, width: W, height: H)
        status?.frame = NSRect(x: 0, y: low + H + 4, width: size.width, height: NoteView.H)
        model?.frame = NSRect(x: 0, y: 0, width: size.width, height: NoteView.H)
    }
    /// v117: above the field he types in, never on it
    private func decide(_ sc: NSScreen) {
        let vf = sc.visibleFrame, f = FocusScreen.field(), y = BlobPlace.bottom(field: f, visible: vf, low: vf.minY + 14).rounded(.up)
        bottom = y
        appendLog("indicator: place \(Int(y - vf.minY)) above the bottom, field \(f.map { NSStringFromRect($0) } ?? "not known")")
    }
    private func place(_ sc: NSScreen) -> NSRect {
        let vf = sc.visibleFrame, s = RecordingIndicator.size(note, modelNote, within: vf.width)
        let r = NSRect(x: (vf.midX - s.width / 2).rounded(), y: bottom ?? vf.minY + BlobPlace.raised, width: s.width, height: s.height)
        panel?.setFrame(r, display: false)
        closer?.setFrame(CloseView.frame(block: r, visible: vf), display: false)
        RecordingIndicator.arrange(s, view, note, modelNote)
        return r
    }

    /// --blob-shot: the waiting look, drawn off screen
    static func shot(to url: URL, text: String, model: String) -> Bool {
        let n = NoteView(frame: .zero), m = NoteView(frame: .zero), b = BarsView(frame: .zero)
        _ = n.show(Stripe.barLine(text, spin: 3), Ink.amber); _ = m.show(model, .white)
        let s = size(n, m, within: 1512), all = NSView(frame: NSRect(origin: .zero, size: s))
        arrange(s, b, n, m)
        for v in [b, n, m] as [NSView] { all.addSubview(v) }
        b.mode = 2; b.take([])
        guard let rep = all.bitmapImageRepForCachingDisplay(in: all.bounds) else { return false }
        all.cacheDisplay(in: all.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else { return false }
        print("wave with its texts: \(Int(s.width))x\(Int(s.height)) pt, above: \(n.text), below: \(m.text)")
        return true
    }

    // MARK: --selftest
    static func selfTests() -> [(String, Bool)] {
        let bar = StatusLine.make(), n = NoteView(frame: .zero), m = NoteView(frame: .zero)
        let waits = ["writing it down…", "Chirp 3: no connection, trying again in 3 s (1 of 10)", "auto correct (Claude Opus)…"]
        let same = waits.enumerated().allSatisfy { i, w in
            bar.stringValue = Stripe.barLine(w, spin: i)
            _ = n.show(bar.stringValue, Ink.amber); _ = m.show("Chirp 3 EN", .white)
            let s = size(n, m, within: 1512)
            return n.text == bar.stringValue && n.text.hasSuffix(w) && m.text == "Chirp 3 EN" && s.width >= n.textWidth + 24 && s.height == H + 2 * (NoteView.H + 4)
        }
        _ = n.show("", nil); _ = m.show("", nil)
        // v120: the X
        var pressed = 0
        let x = CloseView { pressed += 1 }, block = NSRect(x: 100, y: 100, width: W, height: H), at = CloseView.frame(block: block, visible: NSRect(x: 0, y: 0, width: 1500, height: 900))
        if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { x.mouseDown(with: e) }
        return [("the X: upper right corner of the block, the first click stops", pressed == 1 && x.acceptsFirstMouse(for: nil) && at.midX > block.maxX - 12 && at.midY > block.midY && at.intersects(block)),
                ("the X stays on the screen", CloseView.frame(block: NSRect(x: 0, y: 870, width: 1500, height: H), visible: NSRect(x: 0, y: 0, width: 1500, height: 900)).maxX <= 1500),
                ("around the wave: the menu bar's text above and the model below, in each waiting state", same),
                ("around the wave: nothing while he dictates, the size as before", n.text.isEmpty && m.text.isEmpty && size(n, m, within: 1512) == NSSize(width: W, height: H))]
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
        decide(sc)
        let r = place(sc)
        appendLog("indicator: moved to screen \(idx) by rule \(rule), frame \(NSStringFromRect(r))")
    }

    private func hide() {
        shown = false; hiddenAt = Date()
        RecordingIndicator.live = false
        panel?.orderOut(nil); closer?.orderOut(nil)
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
        testQueue.async { s.startRunning() }
        testSession = s; testBands = mb
        testUntil = Date().addingTimeInterval(seconds)
        appendLog("indicator test: recording \(seconds) s screen \(screen.map(String.init) ?? "mouse")")
    }

    private let testQueue = DispatchQueue(label: "vox.indicator.test")
    private func endTest() {
        if let s = testSession { testQueue.async { s.stopRunning() } }
        testSession = nil; testBands = nil; testUntil = nil; testScreen = nil; testState = "recording"
    }
}

/// v120: the X of the block. It takes the first click and never the keyboard.
final class CloseView: NSView {
    static let S: CGFloat = 22
    private let press: () -> Void
    init(_ press: @escaping () -> Void) {
        self.press = press
        super.init(frame: NSRect(x: 0, y: 0, width: CloseView.S, height: CloseView.S))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("Stop")
    }
    required init?(coder: NSCoder) { nil }
    static func frame(block r: NSRect, visible v: NSRect) -> NSRect {
        NSRect(x: min(r.maxX - 10, v.maxX - S), y: min(r.maxY - 12, v.maxY - S), width: S, height: S)
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { press() }
    override func accessibilityPerformPress() -> Bool { press(); return true }
    override func draw(_ d: NSRect) {
        let c = bounds.insetBy(dx: 1, dy: 1), a = bounds.insetBy(dx: 7.5, dy: 7.5), x = NSBezierPath()
        NSColor(calibratedWhite: 0.2, alpha: 1).setFill(); NSBezierPath(ovalIn: c).fill()
        NSColor(white: 1, alpha: 0.35).setStroke(); NSBezierPath(ovalIn: c).stroke()
        x.move(to: NSPoint(x: a.minX, y: a.minY)); x.line(to: NSPoint(x: a.maxX, y: a.maxY))
        x.move(to: NSPoint(x: a.minX, y: a.maxY)); x.line(to: NSPoint(x: a.maxX, y: a.minY))
        x.lineWidth = 2; x.lineCapStyle = .round
        NSColor.white.setStroke(); x.stroke()
    }
}

/// v112: a band of text at the ellipse, as wide as its words
final class NoteView: NSView {
    static let H: CGFloat = 20
    private var words = NSAttributedString()
    var text: String { words.string }
    var textWidth: CGFloat { words.length == 0 ? 0 : ceil(words.size().width) }
    /// true when the text changed
    func show(_ t: String, _ color: NSColor?) -> Bool {
        guard t != text else { return false }
        let cut = NSMutableParagraphStyle(); cut.lineBreakMode = .byTruncatingTail; cut.alignment = .center
        words = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                                                           .foregroundColor: color ?? .white, .paragraphStyle: cut])
        needsDisplay = true
        return true
    }
    override func draw(_ r: NSRect) {
        guard words.length > 0 else { return }
        NSColor(calibratedWhite: 0.08, alpha: 0.88).setFill()
        let w = min(bounds.width, textWidth + 24), band = NSRect(x: (bounds.width - w) / 2, y: 0, width: w, height: bounds.height)
        NSBezierPath(roundedRect: band, xRadius: band.height / 2, yRadius: band.height / 2).fill()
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
