// The hands of Marko Transcribe: the microphone, the hotkey, and the typing into the app he is in.
import AppKit
import AVFoundation
import Carbon

// MARK: the microphone: 16 kHz mono, what Whisper wants, into a temporary file

// The recording device (request 9: "recording device menu"): the system's default input unless another one is chosen
// in ⚙, remembered by its unique ID. AVAudioRecorder cannot choose a device, so the take goes through a capture session.
enum InputDevice {
    static var chosenID: String? {
        get { UserDefaults.standard.string(forKey: "inputDevice") }
        set { UserDefaults.standard.set(newValue, forKey: "inputDevice") }
    }
    static func all() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }
    /// v72 (Marko, 24.11.2026: "choose input and output, basically affecting the whole system"): Vox records from the Mac's
    /// default input, set by the MICROPHONE line (kit system-audio) for every app. When the default is a loop (BlackHole, NDI...)
    /// a take would be silence, so then the last real microphone is used (SystemAudio.realInputFallback), and the line says why.
    static func current() -> AVCaptureDevice? {
        if let id = chosenID, let d = all().first(where: { $0.uniqueID == id }) { return d }
        if let real = SystemAudio.realInputFallback(), let d = AVCaptureDevice(uniqueID: real.uid) { return d }
        return AVCaptureDevice.default(for: .audio)
    }
}

// v26 (Marko, 31.10.2026: "if I am doing transcription at the moment, you need to wait with your talking. You cannot talk
// while I am talking"; "Only when it's actually recording, you cannot talk. When it's idle, you can talk"): while a take
// is recording (not paused, not idle) this file exists with the app's pid; the voice engine
// (MANTRA_VOICE voiced.py) holds every reading while it is there. Voice activation's own listening never makes it.
enum TakeMark {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Voice to Text (Mantra)/take-open")
    // v3: MANTRA_VOICE voiced.py (until it is restarted with the new path) looks in the old app's folder: both are written
    static let legacy = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Marko Transcribe/take-open")
    static func set(_ on: Bool) {
        var places = [url]
        if FileManager.default.fileExists(atPath: legacy.deletingLastPathComponent().path) { places.append(legacy) }
        for u in places {
            if on {
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? "\(ProcessInfo.processInfo.processIdentifier)".write(to: u, atomically: true, encoding: .utf8)
            } else { try? FileManager.default.removeItem(at: u) }
        }
    }
}

final class Recorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    private var session: AVCaptureSession?
    private var output: AVCaptureAudioFileOutput?
    private var finished: ((URL?) -> Void)?
    // Request 12 ("recorded to best quality aiff or flac and then using ffmpeg re-encoded to whisper format"): lossless
    // AIFF at the device's own rate, mono, 24-bit; Audio (below) makes the small 16 kHz FLAC that is sent.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-to-text-mantra-take.aiff")
    var started: Date?                     // when the running stretch began (nil while paused)
    var accumulated: TimeInterval = 0      // the stretches before a pause (TTT Mini: the clock stops while paused)
    var paused = false
    var deviceName = ""
    let bands = MicBands()                 // v12: the same microphone in eleven bands, for the ellipse and the cut at pauses (MicBands.swift)

    /// v119: the microphone is opened beside the main thread (CaptureStart.swift); `answer` comes on the main thread, at the
    /// latest after `startLimit`. false: it did not start, the speakers are back at their level.
    func start(_ answer: @escaping (Bool) -> Void) {
        bands.reset(); tries = 1
        open { [self] ok in
            guard ok else { Duck.up(force: true); answer(false); return }
            started = Date(); accumulated = 0; paused = false
            if testRun == nil {
                TakeMark.set(true)
                Chunker.shared.begin(HearEngine.current)            // v86: cut at pauses
            }
            answer(true)
        }
    }
    var startLimit = CaptureStart.limit
    /// --selftest: stands in place of the microphone's start
    var testRun: (() -> Bool)?

    // v116 (VT1): A TAKE THAT DIES AT ITS START IS STARTED AGAIN. macOS sometimes ends the file output within 0.1 s of its start
    // with -11805 "Cannot Record" (24.12.2026: 1 of 22 starts of v115; 13 to 24 in 100 in a bare copy of this recorder), and the
    // error was ignored: the take was gone without a word. The same session never records after that, a new one does; its sound
    // output (MicBands, the pieces) goes on all the while, so the dead session is kept feeding until the new one runs.
    private var tries = 0
    private var device: AVCaptureDevice?       // v118: a restart keeps the take's microphone (looked up again it was another one, 24.12.2026)
    static let mostTries = 4, startSeconds = 2.0
    /// the take is over and nobody asked for it (main thread): why, its seconds, the recording so far
    var lost: ((String, TimeInterval, URL?) -> Void)?
    /// a test: the first n recordings of a take are not made, the same error comes 0.06 s later: defaults write com.mantra.voicetotext testTakeDies n
    static var testDeaths: Int { UserDefaults.standard.integer(forKey: "testTakeDies") }
    static func again(afterSeconds s: Double, tries: Int) -> Bool { s < startSeconds && tries < mostTries }

    private func died(_ error: Error?) {
        let e = error as NSError?, why = e.map { "\($0.code) \($0.localizedDescription)" } ?? "no error given", secs = elapsed
        guard Recorder.again(afterSeconds: secs, tries: tries) else { gone(why, secs); return }
        tries += 1
        restarting = true
        let old = session
        open(replacing: old) { [self] ok in
            restarting = false
            guard ok else { gone(why, secs); return }
            if let old { replaced.append(old) }
            CaptureStart.stop(old)
            Chunker.shared.fileIsShort()
            if paused { output?.pauseRecording() }
            appendLog(String(format: "microphone: the recording died %.2f s after its start (%@): started again, try %d, on %@", secs, why, tries, deviceName))
            // he ended the take while the microphone was started again: the new recording ends once it has begun
            if finished != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.output?.stopRecording() } }
        }
    }
    /// v127 (VM2): a replaced session is stopped, but KEPT until the take is over. Freed inside the take it turns the new recording into
    /// digital zero from that moment on (measured: freed 3.0 s after the restart in v125, silent from 3.0 s; at once in v126, from 0 s).
    private var replaced: [AVCaptureSession] = []
    private var restarting = false             // v119: the new session is on its way, the old one gives the sound

    private func gone(_ why: String, _ secs: TimeInterval) {
        appendLog(String(format: "microphone: the recording ended by itself after %.1f s (%@), try %d", secs, why, tries))
        CaptureStart.stop(session)
        session = nil; output = nil; started = nil; paused = false
        replaced = []
        TakeMark.set(false)
        Duck.up()
        if let done = finished { finished = nil; done(nil); return }        // he had ended the take himself
        lost?(why, secs, FileManager.default.fileExists(atPath: file.path) ? file : nil)
    }

    /// a session of its own on the microphone, recording into `file`; `old` gives the sound until the new one runs
    private func open(replacing old: AVCaptureSession? = nil, _ answer: @escaping (Bool) -> Void) {
        let s = AVCaptureSession(), out = AVCaptureAudioFileOutput(), data = AVCaptureAudioDataOutput()
        if let testRun {
            CaptureStart.run("a test", limit: startLimit, work: testRun, late: {}) { [self] ok in
                if ok { session = s; output = out }
                answer(ok)
            }
            return
        }
        try? FileManager.default.removeItem(at: file)
        guard let dev = old == nil ? InputDevice.current() : device else { answer(false); return }
        let bands = self.bands
        CaptureStart.run("\(dev.localizedName), try \(tries)", limit: startLimit, work: {
            Recorder.build(s, dev, out, data, old == nil ? bands : nil)
        }, late: {
            data.setSampleBufferDelegate(nil, queue: nil)
            s.stopRunning()
        }) { [self] ok in
            if ok { adopt(s, out, data, dev, replacing: old) }
            answer(ok)
        }
    }

    /// not on the main thread: the session put together and started
    private static func build(_ s: AVCaptureSession, _ dev: AVCaptureDevice, _ out: AVCaptureAudioFileOutput, _ data: AVCaptureAudioDataOutput, _ bands: MicBands?) -> Bool {
        guard let input = try? AVCaptureDeviceInput(device: dev), s.canAddInput(input), s.canAddOutput(out) else { return false }
        s.addInput(input); s.addOutput(out)
        data.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                              AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: true]
        if let bands { data.setSampleBufferDelegate(bands, queue: bands.queue) }
        if s.canAddOutput(data) { s.addOutput(data) }
        // the device's own rate (no rate given), mono, 24-bit, lossless
        out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24,
                             AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true, AVLinearPCMIsNonInterleaved: false]
        s.startRunning()
        return true
    }

    /// on the main thread: the running session becomes the take's, its recording starts
    private func adopt(_ s: AVCaptureSession, _ out: AVCaptureAudioFileOutput, _ data: AVCaptureAudioDataOutput, _ dev: AVCaptureDevice, replacing old: AVCaptureSession?) {
        if let old {
            old.outputs.compactMap { $0 as? AVCaptureAudioDataOutput }.forEach { $0.setSampleBufferDelegate(nil, queue: nil) }
            data.setSampleBufferDelegate(bands, queue: bands.queue)
        }
        session = s; output = out; device = dev; deviceName = dev.localizedName
        if tries <= Recorder.testDeaths {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.06) { [self] in
                fileOutput(out, didFinishRecordingTo: file, from: [], error: NSError(domain: AVFoundationErrorDomain, code: -11805, userInfo: [NSLocalizedDescriptionKey: "test"]))
            }
            return
        }
        out.startRecording(to: file, outputFileType: .aiff, recordingDelegate: self)
        let ends = UserDefaults.standard.double(forKey: "testTakeEnds")       // a test: the recording ends by itself after so many seconds
        if ends > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + ends) { [weak self] in if self?.output === out { out.stopRecording() } } }
    }

    func pause() {
        guard let o = output, !paused else { return }
        if !restarting { o.pauseRecording() }
        accumulated += Date().timeIntervalSince(started ?? Date())
        started = nil; paused = true
        Chunker.shared.setPaused(true)
        TakeMark.set(false)          // paused is not talking: the voice may speak (Marko, 31.10.2026)
        Duck.up()                    // paused is not listening: the speakers back
    }

    func resume() {
        guard let o = output, paused else { return }
        if !restarting { o.resumeRecording() }
        started = Date(); paused = false
        Chunker.shared.setPaused(false)
        TakeMark.set(true)
        Duck.down()
    }

    // The file is complete only when the output says so: `done` gets it then (on the main thread).
    func stop(_ done: @escaping (URL?) -> Void) {
        guard let o = output else { done(nil); return }
        finished = done
        Duck.up()
        if !restarting { o.stopRecording() }          // v119: else the new recording ends as soon as it runs
        started = nil; paused = false
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        if finished == nil {                      // nobody asked for the end (a stop asked meanwhile is answered below)
            DispatchQueue.main.async { [self] in
                guard output === self.output, !restarting else { return }
                if finished == nil { died(error) } else { ended(url) }
            }
            return
        }
        ended(url)
    }

    private func ended(_ url: URL) {
        session?.stopRunning()
        session = nil; self.output = nil
        replaced = []
        TakeMark.set(false)
        Duck.up()
        let done = finished
        finished = nil
        DispatchQueue.main.async { done?(FileManager.default.fileExists(atPath: url.path) ? url : nil) }
    }

    var recording: Bool { output != nil }
    var elapsed: TimeInterval { accumulated + (started.map { Date().timeIntervalSince($0) } ?? 0) }
    var megabytes: Double {
        Double((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0) / 1_000_000
    }
    // The loudest moment of the last instant, in dB (0 is the top); nil while paused.
    var peakDB: Float? {
        guard let o = output, !paused, let ch = o.connections.first?.audioChannels.first else { return nil }
        return ch.peakHoldLevel
    }
    /// v28: the level of the last instant (average power, dB) for the display's hairline meter; nil while paused
    var levelDB: Float? {
        guard let o = output, !paused, let ch = o.connections.first?.audioChannels.first else { return nil }
        return ch.averagePowerLevel
    }
}

// MARK: the hotkey (a Carbon hot key: it works without Accessibility and the key does not reach the front app)

final class HotKey {
    static var handlers: [UInt32: () -> Void] = [:]
    private var ref: EventHotKeyRef?
    private static var installed = false
    let id: UInt32

    // The function keys by name, for Settings. F1 by default (Marko, 18.10.2026: "f1 is default key for transcribing").
    static let keys: [(String, UInt32)] = [("F1", UInt32(kVK_F1)), ("F2", UInt32(kVK_F2)), ("F3", UInt32(kVK_F3)), ("F4", UInt32(kVK_F4)),
                                           ("F5", UInt32(kVK_F5)), ("F6", UInt32(kVK_F6)), ("F7", UInt32(kVK_F7)),
                                           ("F8", UInt32(kVK_F8)), ("F9", UInt32(kVK_F9)), ("F10", UInt32(kVK_F10)),
                                           ("F11", UInt32(kVK_F11)), ("F12", UInt32(kVK_F12)), ("F13", UInt32(kVK_F13)),
                                           ("F14", UInt32(kVK_F14)), ("F15", UInt32(kVK_F15))]

    static var chosen: String {
        get { UserDefaults.standard.string(forKey: "hotkey") ?? "F1" }
        set { UserDefaults.standard.set(newValue, forKey: "hotkey") }
    }
    // v47 (Marko, 17.11.2026: "F1 is English, F2 is Croatian by default."): the second key, a Croatian take
    static var chosenHR: String {
        get { UserDefaults.standard.string(forKey: "hotkeyHR") ?? "F2" }
        set { UserDefaults.standard.set(newValue, forKey: "hotkeyHR") }
    }
    // v93 (Marko, 22.12.2026: "F2 is also keyboard shortcut. You forget to tell about F2, which is my mother tongue."): one place
    // says both keys, each with its language and the engine set for it: the statistics
    static func lines(en: String = chosen, hr: String = chosenHR) -> [String] {
        func engine(_ l: String) -> String { Catalog.byId(Slot.engine(l)).map { Stats.name($0, l) } ?? Slot.engine(l) }
        return ["\(en) English: " + engine("en"), "\(hr) Croatian (hrvatski): " + engine("hr")]
    }

    init?(code: UInt32, id: UInt32, _ handler: @escaping () -> Void) {
        self.id = id
        if !HotKey.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                DispatchQueue.main.async { HotKey.handlers[hk.id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            HotKey.installed = true
        }
        HotKey.handlers[id] = handler
        let hkID = EventHotKeyID(signature: OSType(0x4D54_5243), id: id)       // 'MTRC'
        guard RegisterEventHotKey(code, 0, hkID, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        HotKey.handlers[id] = nil
    }
}

// MARK: a key pressed for another app (⌘V when a field takes no typing)

func pressKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
}

// MARK: typing into the app he is in. Through the accessibility API first (MANTRA_MANIFEST modules/
// mac-through-accessibility.md: "Anything we do in Mac, we do through the accessibility feature"): the text replaces the
// selection of the focused field. Fields that do not take it (some web pages, Electron apps) get it pasted, and the
// clipboard is put back as it was.

// DID IT LAND (request 11, "detect same as Speechify if transcription didn't land and offer copy transcription to
// clipboard as quick fix"): typed (accessibility, read back), pasted (⌘V, read back where the field can be read), or
// nowhere (no text field had the focus, or the field did not change): then the stripe offers Copy.
enum Landing { case typed, pasted, nowhere }

enum Typer {
    /// v19: the field the last take landed in, so STYLE can find "the words typed last" there
    static var lastField: AXUIElement?
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    static func value(_ el: AXUIElement) -> String? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success ? v as? String : nil
    }

    /// v28: the box of TextTarget (the focused one, else the last one he clicked or focused, never Vox), off the main thread:
    /// Accessibility, else pasted into it brought to the front, else nowhere (COPY). `done` on the main thread.
    /// v47: takes being typed right now (a build's quit waits for them: on 17.11.2026 a quit between the words and the typing lost a take)
    static var inserting = 0
    /// v123: one take after the other, so two that waited for the same lock go in in their order
    static let queue = DispatchQueue(label: "typer", qos: .userInitiated)
    static var held = false                      // the last take waited for a lock: its time is not a typing time
    static var onHold: (() -> Void)?
    static func insert(_ text: String, _ whenDone: @escaping (Landing) -> Void) {
        inserting += 1
        let done: (Landing) -> Void = { l in inserting -= 1; whenDone(l) }
        queue.async {
            GuardHold.glance()
            var target: TextTarget.Box?
            let wait = GuardHold.recent && (GuardHold.standing || !GuardHold.marked)
            if wait {
                target = GuardHold.box
                appendLog("hold: the Macro Recorder has the screen, the text waits for \(target.map { "\($0.app) \($0.role)" } ?? "no box")")
                DispatchQueue.main.async { onHold?() }
                let t = Date(), free = GuardHold.waitUntilFree()
                appendLog(String(format: "hold: %@ after %.1f s", free ? "the Mac is his again" : "given up", Date().timeIntervalSince(t)))
                if !free || target.map({ TextTarget.role($0.element) == "?" }) == true { target = nil }
            } else { target = TextTarget.shared.resolveForTyping() }
            DispatchQueue.main.async { held = wait }
            guard let b = target else {
                appendLog("typing: nowhere: the note")
                DispatchQueue.main.async { done(.nowhere) }
                return
            }
            let l = Writer.insert(text, into: b, afterLock: wait)
            DispatchQueue.main.async {
                if l != .nowhere { lastField = b.element }
                done(l)
            }
        }
    }

    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item -> [NSPasteboard.PasteboardType: Data] in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        } ?? []
        pb.clearContents()
        pb.setString(text, forType: .string)
        pressKey(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {          // after the paste, his clipboard as it was
            pb.clearContents()
            let items = saved.map { d -> NSPasteboardItem in
                let i = NSPasteboardItem()
                for (t, v) in d { i.setData(v, forType: t) }
                return i
            }
            if !items.isEmpty { pb.writeObjects(items) }
        }
    }
}

// MARK: v19, STYLE IN ANY TEXT BOX (Marko, 31.10.2026: "this styling works always. I can click anywhere where there is a
// text box in the screen and it will correct styling"). Everything by Accessibility, no keystrokes (MANTRA_MANIFEST
// mac-through-accessibility.md; System Events keystrokes land in iTerm2):
//   1. the focused element of the whole Mac (the blob is a non-activating panel, so a click on it leaves that focus alone)
//   2. what to restyle: the selection if there is one; else the words this app typed last, when they are in this field;
//      else the whole text of the field
//   3. written back: that range selected and AXSelectedText set, read back; else AXValue with the range replaced, read
//      back; else nothing is written and the caller puts the styled text on the clipboard (⌘V by hand)
enum Restyle {
    struct Target {
        let field: AXUIElement
        let range: CFRange?          // nil: the selection as it stands (its range could not be read)
        let text: String
        let what: String             // "the selection", "the words typed last", "the whole box"
        var viaKeys = false          // v28: read with ⌘A ⌘C (a web box that does not let its text be read)
    }

    enum Found { case target(Target), noFocus, ownWindow, empty(String), unreadable(String) }

    static func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    static func role(_ el: AXUIElement) -> String { attr(el, kAXRoleAttribute) as? String ?? "?" }

    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.6)
        guard let el = attr(system, kAXFocusedUIElementAttribute) else { return nil }
        return (el as! AXUIElement)
    }

    static func selectedRange(_ el: AXUIElement) -> CFRange? {
        guard let v = attr(el, kAXSelectedTextRangeAttribute) else { return nil }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }

    /// the focused field of the whole Mac and what in it is to be restyled
    /// v28: the box of TextTarget (focused now, else the last one clicked or focused; never Vox's own windows). A box whose
    /// text cannot be read by Accessibility is read with ⌘A ⌘C in it (his clipboard put back).
    static func find(lastTyped: String) -> Found {
        guard let b = TextTarget.shared.resolve() else { return .noFocus }
        let f = find(in: b.element, lastTyped: lastTyped)
        if case .unreadable = f, let text = Writer.copyOut(b.element) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty(b.role) }
            return .target(Target(field: b.element, range: nil, text: text, what: "the whole box", viaKeys: true))
        }
        return f
    }

    /// v66: what STYLE reads, as a pure decision (tested by --selftest): the selection if there is one, else the words typed last
    /// when they are in this box, else its whole value; blank = empty; no value at all = unreadable (then ⌘A ⌘C is the last way)
    enum ReadPlan: Equatable {
        case selection(String), typedLast(String, NSRange), whole(String), empty, unreadable
        static func decide(selected: String?, value: String?, lastTyped: String, lastIsThisBox: Bool) -> ReadPlan {
            let blank = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if let sel = selected, !blank(sel) { return .selection(sel) }
            guard let v = value else { return .unreadable }
            if blank(v) { return .empty }
            if !blank(lastTyped), lastIsThisBox {
                let n = (v as NSString).range(of: lastTyped, options: .backwards)
                if n.location != NSNotFound { return .typedLast(lastTyped, n) }
            }
            return .whole(v)
        }
    }

    static func find(in field: AXUIElement, lastTyped: String) -> Found {
        AXUIElementSetMessagingTimeout(field, 0.6)
        let value = Typer.value(field)
        let selected = attr(field, kAXSelectedTextAttribute) as? String
        let isLast = Typer.lastField.map { CFEqual($0, field) } ?? false
        switch ReadPlan.decide(selected: selected, value: value, lastTyped: lastTyped, lastIsThisBox: isLast) {
        case .selection(let sel):
            var r = selectedRange(field)
            if r == nil || r!.length == 0, let v = value {     // a field that names the text but not its range
                let n = (v as NSString).range(of: sel, options: .backwards)
                r = n.location == NSNotFound ? nil : CFRange(location: n.location, length: n.length)
            }
            return .target(Target(field: field, range: r, text: sel, what: "the selection"))
        case .unreadable: return .unreadable(role(field))
        case .empty: return .empty(role(field))
        case .typedLast(let t, let n):
            return .target(Target(field: field, range: CFRange(location: n.location, length: n.length), text: t, what: "the words typed last"))
        case .whole(let v):
            return .target(Target(field: field, range: CFRange(location: 0, length: (v as NSString).length), text: v, what: "the whole box"))
        }
    }

    /// replaced: read back in the field; believed: the field took it but cannot be read back; failed: nothing written
    enum Written { case replaced, believed, failed }

    /// the styled text put in place of the target. v11: the OLD text goes out and the NEW text comes in, once. Some boxes
    /// (browsers, Electron) take AXSelectedText but ignore the selected range and insert at the caret, which left the old
    /// text AND the new one (Marko, 8.11.2026: "it echoes the text two times"). So the result is compared with exactly
    /// what the box should now hold; if it differs, the whole box is set to that, or all of it is selected and typed over.
    static func write(_ new: String, to t: Target) -> Written {
        if t.viaKeys {               // read by keys: written by keys (the whole box is still selected)
            guard Writer.paste(new, into: t.field, selectAll: true) else { return .failed }
            appendLog("STYLE write: pasted over the whole box (\(role(t.field)))")
            return .believed
        }
        let r = writeAX(new, to: t)
        if r != .failed || Writer.isTerminal(t.field) { return r }
        // v28: the box ignores Accessibility writing (Chrome, Electron): its app in front, the text pasted
        let before = Typer.value(t.field)
        var expected: String? = nil
        if let b = before, let rg = t.range, rg.location >= 0, rg.location + rg.length <= (b as NSString).length {
            expected = (b as NSString).replacingCharacters(in: NSRange(location: rg.location, length: rg.length), with: new)
        }
        let ok: Bool
        if t.what == "the selection" { ok = Writer.paste(new, into: t.field, selectAll: false) }      // his selection is still there
        else if let exp = expected { ok = Writer.paste(exp, into: t.field, selectAll: true) }         // the whole box, the range replaced
        else { ok = Writer.paste(new, into: t.field, selectAll: true) }
        guard ok else { return .failed }
        let after = Typer.value(t.field)
        appendLog("STYLE write: pasted (\(role(t.field)))")
        if after == nil { return .believed }
        if after == before { return .failed }
        return .replaced
    }

    static func writeAX(_ new: String, to t: Target) -> Written {
        let field = t.field
        let before = Typer.value(field)
        let probe = String(new.prefix(24))
        var expected: String? = nil
        if let b = before, let r = t.range, r.location >= 0, r.location + r.length <= (b as NSString).length {
            expected = (b as NSString).replacingCharacters(in: NSRange(location: r.location, length: r.length), with: new)
        }
        /// the box's value after a short wait (some boxes update a moment later)
        func settled(_ want: String?) -> String? {
            var v = Typer.value(field)
            for _ in 0..<5 where v == before || (want != nil && v != want) { usleep(80_000); v = Typer.value(field) }
            return v
        }
        // 1. the range selected, the selection replaced (what a person typing over a selection does)
        var selected = t.range == nil
        if var cf = t.range, let rv = AXValueCreate(.cfRange, &cf) {
            selected = AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, rv) == .success
        }
        if selected, AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, new as CFTypeRef) == .success {
            let after = settled(expected)
            if let exp = expected {
                if after == exp { return .replaced }
                // the box took the text but not the range (an echo, or a part left behind): put it right
                if let a = after, a != before { appendLog("STYLE write: box held \(a.count) characters, wanted \(exp.count): setting the whole value") }
            } else if let after, after != before, after.contains(probe) { return .replaced }
            else if before == nil && after == nil { return .believed }
        }
        // 2. the whole value with the range replaced (fields that take no AXSelectedText, or ignored the range)
        if let exp = expected {
            if AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, exp as CFTypeRef) == .success {
                if settled(exp) == exp { return .replaced }
            }
            // 3. everything selected and typed over, then checked again
            var all = CFRange(location: 0, length: ((Typer.value(field) ?? exp) as NSString).length)
            if let rv = AXValueCreate(.cfRange, &all),
               AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, rv) == .success,
               AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, exp as CFTypeRef) == .success {
                if settled(exp) == exp { return .replaced }
            }
        }
        return .failed
    }
}

// MARK: the start and stop sounds (Marko, 18.10.2026: a sound when it starts and when it stops). macOS's own Tink and
// Pop; nothing is taken from Speechify any more (30.10.2026: "No Speechify at all").
enum Chime {
    private static var playing: NSSound?               // held, or it stops when it is released

    /// v25 (Marko, 31.10.2026: "compare your sound levels with the sound levels from Speechify blob. Everything must match
    /// ... Even the sound must match"): Speechify's own start_dictation.wav / end_dictation.wav, read from the installed
    /// Speechify app (never copied into this repository); Tink and Pop only when Speechify is not installed. At 100 % the
    /// sound and its level are Speechify's own (both files peak at -21 dBFS, played at volume 1).
    // v3: Transcribe RT's way again, for everybody: Speechify's sounds when Speechify is installed, Tink and Pop otherwise
    static let speechify = "/Applications/Speechify Voice AI.app/Contents/Resources"
    static func sound(start: Bool) -> NSSound? {
        let name = start ? "start_dictation.wav" : "end_dictation.wav"
        if let e = FileManager.default.enumerator(atPath: speechify) {
            for case let f as String in e where f.hasSuffix("/" + name) || f == name {
                if let s = NSSound(contentsOfFile: speechify + "/" + f, byReference: true) { return s }
            }
        }
        return NSSound(named: start ? "Tink" : "Pop")
    }

    /// how long the sound of a start or a stop lasts (0 when there is none)
    static func duration(start: Bool) -> TimeInterval { sound(start: start)?.duration ?? 0 }

    static func go(then: @escaping () -> Void) {
        guard Prefs.chimesOn,
              let url = Bundle.main.url(forResource: "go", withExtension: "m4a"),
              let s = NSSound(contentsOf: url, byReference: true) else {
            DispatchQueue.main.async { then() }
            return
        }
        s.volume = gain(Prefs.startVolume)
        OutputDevice.apply(s)
        playing = s
        finished.then = then
        s.delegate = finished
        s.stop()
        appendLog("sound: GO (go.m4a)")
        if !s.play() { DispatchQueue.main.async { finished.fire() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { finished.fire() }
    }

    static func play(start: Bool, position: Float? = nil, force: Bool = false, then: (() -> Void)? = nil) {
        if !force && !Prefs.chimesOn { DispatchQueue.main.async { then?() }; return }       // v33: the speaker in ⚙ is grey
        let s = sound(start: start)
        appendLog("sound: " + (start ? "START" : "END") + " (" + (s?.name ?? "file") + ")")
        s?.volume = gain(position ?? (start ? Prefs.startVolume : Prefs.stopVolume))      // v15: the levels in ⚙
        OutputDevice.apply(s)                                                        // v28: OUTPUT in Settings
        playing = s
        finished.then = then
        s?.delegate = finished
        s?.stop()
        if s?.play() != true { DispatchQueue.main.async { finished.fire() } }   // no sound: right after the take starts
        // a sound that never reports its end (a device that went away) still lets the take go on
        if then != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { finished.fire() } }
    }

    /// Waits for the start sound to be over before the microphone opens.
    final class Finished: NSObject, NSSoundDelegate {
        var then: (() -> Void)?
        func fire() { let t = then; then = nil; t?() }
        func sound(_ sound: NSSound, didFinishPlaying ok: Bool) {
            // the speakers' own delay (USB monitors buffer a little): the sound is out of them a moment later
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.fire() }
        }
    }
    static let finished = Finished()

    /// v24 (Marko, 31.10.2026: "See if volume slider is actually linearly raising or lowering the sound"): the slider is
    /// a position, the sound follows it in decibels. NSSound's volume is amplitude, so the slider used to move only 6 dB
    /// over its whole top half (measured through BlackHole: Tink -33.6 dBFS at 50 %, -27.6 at 100 %) and everything
    /// happened in its bottom fifth. Now 100 % is the sound as it is, every 10 % is 4 dB, 0 % is silent.
    static func gain(_ position: Float) -> Float {
        let p = max(0, min(1, position))
        return p <= 0 ? 0 : powf(10, (p - 1) * 40 / 20)
    }
}

