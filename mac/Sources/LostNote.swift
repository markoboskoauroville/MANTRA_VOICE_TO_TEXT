// LostNote.swift (v107, 23.12.2026). Marko: "When text does not land anywhere ... They open one, like a post-it, on the screen when all
// the text is written, and then down there, I can copy, and then I can paste. It comes to my nose if it's not written anywhere."
// One small note near the middle of the screen he works on: the whole text, Copy, a close X. It never becomes the key window and
// never brings this app forward, so the app he is in keeps his keyboard. It stays until he copies or closes it; the next text that
// lands nowhere replaces the words, and a note he has dragged stays where he put it.
// ONE MODULE, needs nothing but AppKit: LostNote.shared.show(text, in: visibleFrame) { what to do after Copy }.
import AppKit

final class LostNote: NSObject {
    static let shared = LostNote()

    // MARK: what it holds (pure: tested by --selftest)
    struct Model: Equatable {
        private(set) var text: String?
        /// a text was written somewhere (the note is left as it is) or nowhere (the note holds it)
        mutating func took(_ words: String, landed: Bool) {
            if !landed, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = words }
        }
        /// Copy and X both end the note; Copy gets the words
        mutating func end() -> String? { defer { text = nil }; return text }
    }
    static let width: CGFloat = 440, margin: CGFloat = 16, row: CGFloat = 28, button: CGFloat = 40
    static let textMin: CGFloat = 44, textMax: CGFloat = 300
    static func height(text h: CGFloat) -> CGFloat { margin + row + 8 + min(max(h, textMin), textMax) + margin + button + margin }
    static func place(_ size: NSSize, in visible: NSRect) -> NSRect {
        NSRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }
    /// new words in an open note: the top left corner stays; lifted only when Copy would fall below the screen
    static func regrow(_ old: NSRect, to size: NSSize, in screen: NSRect?) -> NSRect {
        var r = NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height)
        if let s = screen, r.minY < s.minY { r.origin.y = s.minY }
        return r
    }

    // MARK: the window
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class Button: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }      // one click is enough, the note is never key
        override var mouseDownCanMoveWindow: Bool { false }
    }
    private static func rgb(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    // the COPPER tokens (MANTRA_PRODUCTION_DESIGN_GUIDE kit/mantra.css)
    private static let surface = rgb(0x1e1a16), line = rgb(0x3b3229), ink = rgb(0xf3ecdf), muted = rgb(0xa5998a), copper = rgb(0xe9853b), onCopper = rgb(0x1b140d)

    private(set) var model = Model()
    private var panel: Panel?
    private let title = NSTextField(labelWithString: "")
    private let closeButton = Button(), copyButton = Button(), scroll = NSScrollView(), words = NSTextView()
    private var copied: (() -> Void)?
    var isOpen: Bool { panel?.isVisible ?? false }
    var frame: NSRect { panel?.frame ?? .zero }

    /// on the main thread; `visible` = the visible frame of the screen he works on
    func show(_ text: String, in visible: NSRect, copied: @escaping () -> Void) {
        model.took(text, landed: false)
        guard let t = model.text else { return }
        self.copied = copied
        let p = panel ?? build()
        panel = p
        let inner = LostNote.width - 2 * LostNote.margin
        words.textStorage?.setAttributedString(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: LostNote.ink, .paragraphStyle: LostNote.leading]))
        words.setFrameSize(NSSize(width: inner, height: 10))
        words.layoutManager?.ensureLayout(for: words.textContainer!)
        let textH = ceil(words.layoutManager?.usedRect(for: words.textContainer!).height ?? LostNote.textMin)
        let size = NSSize(width: LostNote.width, height: LostNote.height(text: textH))
        p.setFrame(p.isVisible ? LostNote.regrow(p.frame, to: size, in: p.screen?.visibleFrame) : LostNote.place(size, in: visible), display: false)
        layout(size, textH)
        words.scroll(.zero)
        p.orderFrontRegardless()
        p.invalidateShadow()
    }
    /// closed from outside (the same words were copied elsewhere)
    func dismiss() { _ = model.end(); panel?.orderOut(nil) }

    @objc private func pressCopy() {
        guard let t = model.end() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
        panel?.orderOut(nil)
        copied?()
    }
    @objc private func pressClose() { dismiss() }

    private static let leading: NSParagraphStyle = { let s = NSMutableParagraphStyle(); s.lineSpacing = 4; return s }()

    private func build() -> Panel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: LostNote.width, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "Not written anywhere"
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .statusBar; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = true
        p.appearance = NSAppearance(named: .darkAqua)
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = LostNote.surface.cgColor; v.layer?.cornerRadius = 18
        v.layer?.borderWidth = 1; v.layer?.borderColor = LostNote.line.cgColor
        title.attributedStringValue = NSAttributedString(string: "NOT WRITTEN ANYWHERE", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: LostNote.copper, .kern: 2.2])
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "close")?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        closeButton.imagePosition = .imageOnly; closeButton.isBordered = false; closeButton.contentTintColor = LostNote.muted
        closeButton.target = self; closeButton.action = #selector(pressClose)
        closeButton.setAccessibilityIdentifier("lostNoteClose"); closeButton.setAccessibilityLabel("Close")
        copyButton.isBordered = false; copyButton.wantsLayer = true
        copyButton.layer?.backgroundColor = LostNote.copper.cgColor; copyButton.layer?.cornerRadius = LostNote.button / 2
        copyButton.attributedTitle = NSAttributedString(string: "Copy", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: LostNote.onCopper])
        copyButton.target = self; copyButton.action = #selector(pressCopy)
        copyButton.setAccessibilityIdentifier("lostNoteCopy"); copyButton.setAccessibilityLabel("Copy")
        words.isEditable = false; words.isSelectable = false; words.drawsBackground = false
        words.textContainerInset = .zero; words.textContainer?.lineFragmentPadding = 0
        words.isVerticallyResizable = true; words.isHorizontallyResizable = false
        words.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        words.textContainer?.widthTracksTextView = true
        words.setAccessibilityIdentifier("lostNoteText")
        scroll.documentView = words; scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        for s in [title, closeButton, scroll, copyButton] { v.addSubview(s) }
        p.contentView = v
        return p
    }

    /// one left edge and one right edge (margin) for the title, the words and Copy; the X is centred on the title's line
    private func layout(_ size: NSSize, _ textH: CGFloat) {
        let m = LostNote.margin, inner = size.width - 2 * m, top = size.height - m - LostNote.row
        let th = title.fittingSize.height
        title.frame = NSRect(x: m - 2, y: (top + (LostNote.row - th) / 2).rounded(), width: inner - LostNote.row, height: th)     // a label draws 2 pt inside its frame
        closeButton.frame = NSRect(x: size.width - m - LostNote.row + 8, y: top, width: LostNote.row, height: LostNote.row)
        copyButton.frame = NSRect(x: m, y: m, width: inner, height: LostNote.button)
        let y = m + LostNote.button + m
        scroll.frame = NSRect(x: m, y: y, width: inner, height: top - 8 - y)
        words.setFrameSize(NSSize(width: inner, height: max(textH, scroll.frame.height)))
    }

    static func selfTests() -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        var a = Model(); a.took("the whole sentence", landed: false)
        out.append(("nowhere: the note holds the text", a.text == "the whole sentence"))
        a.took("a second one", landed: false)
        out.append(("nowhere again: its text is replaced", a.text == "a second one"))
        a.took("this one landed", landed: true)
        out.append(("landed: an open note stays as it is", a.text == "a second one"))
        out.append(("Copy gets the words and ends the note", a.end() == "a second one" && a.text == nil))
        var b = Model(); b.took("landed", landed: true)
        out.append(("landed: no note", b.text == nil))
        b.took("  \n", landed: false)
        out.append(("nothing said: no note", b.text == nil))
        let s = NSRect(x: 1440, y: 351, width: 1512, height: 944), size = NSSize(width: 440, height: height(text: 80))
        let r = place(size, in: s)
        out.append(("in the middle of his screen", abs(r.midX - s.midX) <= 1 && abs(r.midY - s.midY) <= 1 && s.contains(r)))
        out.append(("a very long text stays inside a small screen", height(text: 5000) < 500))
        let moved = NSRect(x: 1500, y: 800, width: 440, height: 200), g = regrow(moved, to: NSSize(width: 440, height: 300), in: s)
        out.append(("a dragged note keeps its corner", g.minX == 1500 && g.maxY == 1000))
        let low = regrow(NSRect(x: 1500, y: 360, width: 440, height: 200), to: NSSize(width: 440, height: 400), in: s)
        out.append(("Copy never falls below the screen", low.minY == s.minY))
        return out
    }
}
