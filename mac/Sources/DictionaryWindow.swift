// The Dictionary window (v83, 19.12.2026): ONE window, three tabs Words | Emails | Names, full editing from the first version.
//
// Marko, 19.12.2026: "It needs to have in menu one item called dictionary ... Words and emails ... And the third tab is names."
// Rules of the house (modules/full-editing-first-version.md): add, edit every field in place, delete, search, a switch per entry
// (on is green, off is white), import / export; a "Try it" field at the bottom shows the corrected text with every change marked.
// The lists live in PersonalDictionary (Dictionary.swift); every change here is saved at once and is the stored one the next
// take uses (PersonalDictionary.save keeps the cache).
import AppKit
import UniformTypeIdentifiers

// v84 (Marko, 19.12.2026, after testing v83): the Dictionary window in HONEYCOMB / COPPER (page #171411, ink #f3ecdf, quiet #a5998a,
// copper #e9853b, the faint honeycomb), the tabs as text links, Add / Delete on their own row BELOW the table (v83 had them over the
// header and the table collapsed), and a Try-it block that says where to dictate: hold F1 and speak while this window is in front, the
// words land in HEARD and the dictionary's result in WRITTEN with the rule that fired named under it.
enum Cu {
    static let page = NSColor(srgbRed: 0x17 / 255, green: 0x14 / 255, blue: 0x11 / 255, alpha: 1)
    static let panel = NSColor(srgbRed: 0x20 / 255, green: 0x1B / 255, blue: 0x17 / 255, alpha: 1)
    static let ink = NSColor(srgbRed: 0xF3 / 255, green: 0xEC / 255, blue: 0xDF / 255, alpha: 1)
    static let quiet = NSColor(srgbRed: 0xA5 / 255, green: 0x99 / 255, blue: 0x8A / 255, alpha: 1)
    static let sand = NSColor(srgbRed: 0xF2 / 255, green: 0xDD / 255, blue: 0xB4 / 255, alpha: 1)
    static let copper = NSColor(srgbRed: 0xE9 / 255, green: 0x85 / 255, blue: 0x3B / 255, alpha: 1)
    static func mono(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .medium) }
    /// a wide, mono, upper-case label
    static func label(_ s: String, _ color: NSColor = quiet, size: CGFloat = 10) -> NSAttributedString {
        NSAttributedString(string: s.uppercased(), attributes: [.font: mono(size), .kern: 1.6, .foregroundColor: color])
    }
}

/// the page with the faint honeycomb
final class HoneycombView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        Cu.page.setFill(); r.fill()
        let s: CGFloat = 34, h = s * 0.8660254
        let p = NSBezierPath(); p.lineWidth = 0.8
        var row = 0; var y: CGFloat = 0
        while y < bounds.height + s {
            var x: CGFloat = row % 2 == 0 ? 0 : s * 1.5
            while x < bounds.width + s * 3 {
                for i in 0..<6 {
                    let a = CGFloat(i) * CGFloat.pi / 3
                    let pt = NSPoint(x: x + s * cos(a), y: y + s * sin(a))
                    if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
                }
                p.close()
                x += s * 3
            }
            y += h; row += 1
        }
        Cu.copper.withAlphaComponent(0.05).setStroke(); p.stroke()
    }
}

/// a round, calm button: quiet outline, or copper for the one main action
final class Pill: NSButton {
    init(_ title: String, copper: Bool = false, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        self.target = target
        self.action = action
        layer?.cornerRadius = 13
        layer?.borderWidth = 1
        layer?.borderColor = (copper ? Cu.copper : Cu.quiet.withAlphaComponent(0.45)).cgColor
        attributedTitle = Cu.label(title, copper ? Cu.copper : Cu.quiet)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: attributedTitle.size().width + 30, height: 26) }
}

final class DictionaryWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSTextViewDelegate, NSSearchFieldDelegate {
    static let shared = DictionaryWindow()

    enum Kind: Int, CaseIterable {
        case words, emails, names
        var title: String { ["Words", "Emails", "Names"][rawValue] }
        /// (column id, header, width); the first column is always the on / off switch
        var columns: [(String, String, CGFloat)] {
            switch self {
            case .words: return [("on", "On", 40), ("heard", "Heard (several, separated by commas)", 300), ("written", "Written as", 260)]
            case .emails: return [("on", "On", 40), ("address", "Address, exactly as it is written", 480)]
            case .names: return [("on", "On", 40), ("first", "First name", 220), ("last", "Last name", 260)]
            }
        }
        var hint: String {
            switch self {
            case .words: return "What the engine hears, and how you want it written. Whole words and phrases; the longest phrase wins."
            case .emails: return "Your correct addresses. A dictated address (\"jana dot novak at example dot com\", or with the at sign heard as a dot) that is close to one of these is written exactly as listed."
            case .names: return "First name and last name as you spell them. A heard pair that sounds like one of these is written with this spelling."
            }
        }
    }

    let window: NSWindow
    var data: DictionaryData
    var current: Kind = .words
    var tables: [Kind: NSTableView] = [:]
    var scrolls: [Kind: NSScrollView] = [:]
    var tabLinks: [Kind: NSButton] = [:]
    var counts: [Kind: NSTextField] = [:]
    var visible: [Kind: [Int]] = [:]          // the rows the search lets through: indexes into the data
    let search = NSSearchField()
    let status = NSTextField(labelWithString: "")
    let hint = NSTextField(wrappingLabelWithString: "")
    let tryIn = NSTextView(), tryOut = NSTextView(), tryChanges = NSTextField(wrappingLabelWithString: "")
    var kind: Kind { current }
    var query: String { search.stringValue.trimmingCharacters(in: .whitespaces).lowercased() }

    override init() {
        data = PersonalDictionary.load()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 780), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Dictionary · Vox to Txt (Mantra)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 720)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Cu.page
        window.setFrameAutosaveName("DictionaryWindow84")
        build()
    }

    // MARK: building the window
    func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Cu.ink) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = color
        t.translatesAutoresizingMaskIntoConstraints = false
        return t
    }
    func wide(_ s: String, _ color: NSColor = Cu.quiet) -> NSTextField {
        let t = NSTextField(labelWithString: "")
        t.attributedStringValue = Cu.label(s, color)
        t.translatesAutoresizingMaskIntoConstraints = false
        return t
    }
    func box(_ tv: NSTextView, height: CGFloat) -> NSScrollView {
        tv.font = .systemFont(ofSize: 14)
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.textColor = Cu.ink
        tv.backgroundColor = Cu.panel
        tv.drawsBackground = true
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.isRichText = tv === tryOut
        let s = NSScrollView()
        s.documentView = tv
        s.hasVerticalScroller = true
        s.drawsBackground = false
        s.borderType = .noBorder
        s.wantsLayer = true
        s.layer?.cornerRadius = 8
        s.layer?.borderWidth = 1
        s.layer?.borderColor = Cu.quiet.withAlphaComponent(0.35).cgColor
        s.layer?.masksToBounds = true
        s.translatesAutoresizingMaskIntoConstraints = false
        s.heightAnchor.constraint(equalToConstant: height).isActive = true
        return s
    }

    func build() {
        let root = HoneycombView()
        window.contentView = root
        let m: CGFloat = 28

        let title = NSTextField(labelWithString: "Dictionary")
        title.font = .systemFont(ofSize: 30, weight: .thin)
        title.textColor = Cu.ink
        title.translatesAutoresizingMaskIntoConstraints = false
        let sub = text("What you say is written your way: words, emails and names.", size: 12, color: Cu.quiet)

        // tabs as text links
        let tabRow = NSStackView(); tabRow.orientation = .horizontal; tabRow.spacing = 24
        tabRow.translatesAutoresizingMaskIntoConstraints = false
        for k in Kind.allCases {
            let b = NSButton(title: "", target: self, action: #selector(tabClicked(_:)))
            b.isBordered = false
            b.tag = k.rawValue
            b.setAccessibilityIdentifier("dictionary-tab-\(k.title.lowercased())")
            tabLinks[k] = b
            tabRow.addArrangedSubview(b)
        }
        let imp = Pill("Import", target: self, action: #selector(importList)); imp.setAccessibilityIdentifier("dictionary-import")
        let exp = Pill("Export", target: self, action: #selector(exportList)); exp.setAccessibilityIdentifier("dictionary-export")
        search.placeholderString = "Search this list"
        search.delegate = self
        search.focusRingType = .none
        search.setAccessibilityIdentifier("dictionary-search")
        search.sendsSearchStringImmediately = true
        search.translatesAutoresizingMaskIntoConstraints = false

        hint.textColor = Cu.quiet
        hint.font = .systemFont(ofSize: 12)
        hint.maximumNumberOfLines = 2
        hint.translatesAutoresizingMaskIntoConstraints = false

        // the three tables, one visible at a time, in one frame
        let pageBox = NSView(); pageBox.translatesAutoresizingMaskIntoConstraints = false
        for k in Kind.allCases {
            let t = NSTableView()
            t.tag = k.rawValue
            t.headerView = NSTableHeaderView()
            t.rowHeight = 28
            t.backgroundColor = .clear
            t.usesAlternatingRowBackgroundColors = false
            t.gridStyleMask = [.solidHorizontalGridLineMask]
            t.gridColor = Cu.quiet.withAlphaComponent(0.14)
            t.allowsMultipleSelection = true
            t.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            t.dataSource = self
            t.delegate = self
            t.setAccessibilityIdentifier("dictionary-table-\(k.title.lowercased())")
            for (id, head, w) in k.columns {
                let c = NSTableColumn(identifier: .init(id))
                c.headerCell.attributedStringValue = Cu.label(head, Cu.quiet, size: 9)
                c.width = w
                c.minWidth = id == "on" ? 40 : 90
                if id == "on" { c.maxWidth = 40 }
                t.addTableColumn(c)
            }
            tables[k] = t
            let sc = NSScrollView()
            sc.documentView = t
            sc.hasVerticalScroller = true
            sc.drawsBackground = false
            sc.borderType = .noBorder
            sc.wantsLayer = true
            sc.layer?.cornerRadius = 10
            sc.layer?.borderWidth = 1
            sc.layer?.borderColor = Cu.quiet.withAlphaComponent(0.35).cgColor
            sc.layer?.masksToBounds = true
            sc.translatesAutoresizingMaskIntoConstraints = false
            pageBox.addSubview(sc)
            NSLayoutConstraint.activate([
                sc.leadingAnchor.constraint(equalTo: pageBox.leadingAnchor), sc.trailingAnchor.constraint(equalTo: pageBox.trailingAnchor),
                sc.topAnchor.constraint(equalTo: pageBox.topAnchor), sc.bottomAnchor.constraint(equalTo: pageBox.bottomAnchor)])
            scrolls[k] = sc
            let cnt = NSTextField(labelWithString: "")
            cnt.textColor = Cu.quiet
            counts[k] = cnt
        }

        // Add / Delete: their own row BELOW the table
        let add = Pill("Add", copper: true, target: self, action: #selector(addEntryClicked)); add.setAccessibilityIdentifier("dictionary-add")
        let del = Pill("Delete", target: self, action: #selector(deleteEntries)); del.setAccessibilityIdentifier("dictionary-delete")
        let count = NSTextField(labelWithString: ""); count.translatesAutoresizingMaskIntoConstraints = false
        count.textColor = Cu.quiet; count.font = Cu.mono(10)
        countLabel = count
        let bar = NSStackView(views: [add, del, count]); bar.orientation = .horizontal; bar.spacing = 10; bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false

        // TRY IT
        let tryTitle = wide("Try it", Cu.copper)
        let tryHelp = NSTextField(wrappingLabelWithString: "Press \(HotKey.chosen) (English) or \(HotKey.chosenHR) (Croatian) and speak while this window is in front, or type here. Below you see what was heard and what the dictionary made of it.")
        tryHelp.textColor = Cu.ink; tryHelp.font = .systemFont(ofSize: 13); tryHelp.maximumNumberOfLines = 2
        tryHelp.translatesAutoresizingMaskIntoConstraints = false
        let heardL = wide("Heard"), writtenL = wide("Written"), ruleL = wide("Rule that fired")
        tryIn.isEditable = true
        tryIn.insertionPointColor = Cu.copper
        tryIn.delegate = self
        tryIn.setAccessibilityIdentifier("dictionary-try-input")
        tryOut.isEditable = false
        tryOut.isSelectable = true
        tryOut.setAccessibilityIdentifier("dictionary-try-output")
        let inScroll = box(tryIn, height: 48), outScroll = box(tryOut, height: 48)
        tryChanges.textColor = Cu.copper
        tryChanges.font = .systemFont(ofSize: 12)
        tryChanges.maximumNumberOfLines = 3
        tryChanges.translatesAutoresizingMaskIntoConstraints = false
        tryChanges.setAccessibilityIdentifier("dictionary-try-changes")
        let from = Pill("Add from this", copper: true, target: self, action: #selector(addFromTry)); from.setAccessibilityIdentifier("dictionary-add-from-try")
        status.textColor = Cu.quiet
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        status.translatesAutoresizingMaskIntoConstraints = false
        let lastRow = NSStackView(views: [from, status]); lastRow.orientation = .horizontal; lastRow.spacing = 12; lastRow.alignment = .centerY
        lastRow.translatesAutoresizingMaskIntoConstraints = false
        let tryStack = NSStackView(views: [tryTitle, tryHelp, heardL, inScroll, writtenL, outScroll, ruleL, tryChanges, lastRow])
        tryStack.orientation = .vertical; tryStack.alignment = .leading; tryStack.spacing = 6
        tryStack.setCustomSpacing(10, after: tryHelp)
        tryStack.translatesAutoresizingMaskIntoConstraints = false

        for v in [title, sub, tabRow, imp, exp, search, hint, pageBox, bar, tryStack] { root.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20), title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: m),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 0), sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            tabRow.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 16), tabRow.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            exp.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -m), exp.centerYAnchor.constraint(equalTo: tabRow.centerYAnchor),
            imp.trailingAnchor.constraint(equalTo: exp.leadingAnchor, constant: -8), imp.centerYAnchor.constraint(equalTo: tabRow.centerYAnchor),
            search.trailingAnchor.constraint(equalTo: imp.leadingAnchor, constant: -14), search.centerYAnchor.constraint(equalTo: tabRow.centerYAnchor),
            search.widthAnchor.constraint(equalToConstant: 190),
            hint.topAnchor.constraint(equalTo: tabRow.bottomAnchor, constant: 12),
            hint.leadingAnchor.constraint(equalTo: title.leadingAnchor), hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -m),
            pageBox.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            pageBox.leadingAnchor.constraint(equalTo: title.leadingAnchor), pageBox.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -m),
            pageBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            bar.topAnchor.constraint(equalTo: pageBox.bottomAnchor, constant: 10), bar.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            tryStack.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 16),
            tryStack.leadingAnchor.constraint(equalTo: title.leadingAnchor), tryStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -m),
            tryStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            inScroll.widthAnchor.constraint(equalTo: tryStack.widthAnchor), outScroll.widthAnchor.constraint(equalTo: tryStack.widthAnchor),
            tryHelp.widthAnchor.constraint(equalTo: tryStack.widthAnchor), tryChanges.widthAnchor.constraint(equalTo: tryStack.widthAnchor),
            lastRow.widthAnchor.constraint(equalTo: tryStack.widthAnchor),
        ])
        pageBox.setContentHuggingPriority(.defaultLow, for: .vertical)
        pageBox.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        tryStack.setContentCompressionResistancePriority(.required, for: .vertical)
        tryStack.setContentHuggingPriority(.required, for: .vertical)
        select(.words)
    }
    var countLabel = NSTextField(labelWithString: "")

    @objc func tabClicked(_ b: NSButton) { select(Kind(rawValue: b.tag) ?? .words) }
    func select(_ k: Kind) {
        current = k
        for x in Kind.allCases {
            scrolls[x]?.isHidden = x != k
            let on = x == k
            var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: on ? .medium : .regular),
                                                         .foregroundColor: on ? Cu.copper : Cu.quiet]
            if on { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue; attrs[.underlineColor] = Cu.copper }
            tabLinks[x]?.attributedTitle = NSAttributedString(string: x.title, attributes: attrs)
        }
        hint.stringValue = k.hint
        status.stringValue = ""
        reloadAll()
    }

    func show() {
        data = PersonalDictionary.load()       // the file may have been changed outside (an import by hand, the private seed)
        reloadAll()
        runTry()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(tryIn)       // the Try-it box is ready: hold F1 and speak
    }

    /// a take finished while this window is in front: the words go into HEARD, not into another app
    var takesDictation: Bool { window.isVisible && window.isKeyWindow }
    func received(heard: String) {
        tryIn.string = heard
        runTry()
        status.stringValue = "Dictated here: it is not typed into another app."
    }

    // MARK: what each list holds
    func total(_ k: Kind) -> Int { [data.words.count, data.emails.count, data.names.count][k.rawValue] }
    func isOn(_ k: Kind, _ i: Int) -> Bool { [data.words[safe: i]?.on, data.emails[safe: i]?.on, data.names[safe: i]?.on][k.rawValue] ?? false }
    func isSeed(_ k: Kind, _ i: Int) -> Bool { [data.words[safe: i]?.seed, data.emails[safe: i]?.seed, data.names[safe: i]?.seed][k.rawValue] ?? false }

    func text(_ k: Kind, _ i: Int, _ col: String) -> String {
        switch k {
        case .words:
            guard let w = data.words[safe: i] else { return "" }
            return col == "heard" ? w.heard.joined(separator: ", ") : w.written
        case .emails:
            return data.emails[safe: i]?.address ?? ""
        case .names:
            guard let n = data.names[safe: i] else { return "" }
            return col == "first" ? n.first : n.last
        }
    }
    func fields(_ k: Kind, _ i: Int) -> String {
        Kind.allCases[k.rawValue].columns.dropFirst().map { text(k, i, $0.0) }.joined(separator: " ").lowercased()
    }
    /// the edit of one field; false when the value is refused (an empty one), and the old text comes back
    func set(_ k: Kind, _ i: Int, _ col: String, _ raw: String) -> Bool {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return false }
        switch k {
        case .words:
            guard data.words.indices.contains(i) else { return false }
            if col == "heard" {
                let list = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !list.isEmpty else { return false }
                data.words[i].heard = list
            } else { data.words[i].written = v }
        case .emails:
            guard data.emails.indices.contains(i) else { return false }
            data.emails[i].address = v
        case .names:
            guard data.names.indices.contains(i) else { return false }
            if col == "first" { data.names[i].first = v } else { data.names[i].last = v }
        }
        return true
    }

    // MARK: saving and painting
    func persist(_ what: String) {
        if PersonalDictionary.save(data) { appendLog("dictionary window: \(what)") } else { status.stringValue = "The dictionary could not be saved." }
        runTry()
    }
    func rebuildVisible(_ k: Kind) {
        let q = query
        visible[k] = (0..<total(k)).filter { q.isEmpty || fields(k, $0).contains(q) }
    }
    func reloadAll() {
        for k in Kind.allCases { reload(k) }
    }
    func reload(_ k: Kind) {
        rebuildVisible(k)
        tables[k]?.reloadData()
        let shown = visible[k]?.count ?? 0, all = total(k), off = (0..<all).filter { !isOn(k, $0) }.count
        let line = (shown == all ? "\(all) entries" : "\(shown) of \(all) entries") + (off > 0 ? ", \(off) off" : "")
        counts[k]?.stringValue = line
        if k == current { countLabel.stringValue = line }
    }

    // MARK: the table
    func numberOfRows(in t: NSTableView) -> Int { visible[Kind(rawValue: t.tag) ?? .words]?.count ?? 0 }

    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard let c, let k = Kind(rawValue: t.tag), let idx = visible[k]?[safe: row] else { return nil }
        if c.identifier.rawValue == "on" {
            let b = NSButton(title: "", target: self, action: #selector(toggle(_:)))
            b.isBordered = false
            b.tag = row
            b.identifier = .init("on")
            paint(b, on: isOn(k, idx))
            b.setAccessibilityIdentifier("dictionary-switch-\(k.title.lowercased())-\(row)")
            return b
        }
        let f = NSTextField()
        f.isEditable = true
        f.isBordered = false
        f.drawsBackground = false
        f.textColor = isSeed(k, idx) ? Cu.sand : Cu.ink
        f.font = .systemFont(ofSize: 13)
        f.lineBreakMode = .byTruncatingTail
        f.stringValue = text(k, idx, c.identifier.rawValue)
        f.identifier = c.identifier
        f.tag = row
        f.delegate = self
        f.toolTip = isSeed(k, idx) ? "A seed entry: it is visible, editable and deletable like any other." : nil
        f.setAccessibilityIdentifier("dictionary-\(k.title.lowercased())-\(c.identifier.rawValue)-\(row)")
        return f
    }

    /// on is green, off is white (the house rule)
    func paint(_ b: NSButton, on: Bool) {
        let green = NSColor(srgbRed: 0x33 / 255, green: 0xD1 / 255, blue: 0x7A / 255, alpha: 1)
        b.attributedTitle = NSAttributedString(string: on ? "●" : "○", attributes: [
            .foregroundColor: on ? green : NSColor.white, .font: NSFont.systemFont(ofSize: 17)])
        b.toolTip = on ? "On: click to turn this entry off" : "Off: click to turn this entry on"
    }

    @objc func toggle(_ b: NSButton) {
        let k = kind
        guard let idx = visible[k]?[safe: b.tag] else { return }
        switch k {
        case .words: data.words[idx].on.toggle()
        case .emails: data.emails[idx].on.toggle()
        case .names: data.names[idx].on.toggle()
        }
        paint(b, on: isOn(k, idx))
        persist("\(k.title.lowercased()) entry \(isOn(k, idx) ? "on" : "off")")
        reload(k)
    }

    // an edit in place ends: the field's own row and column say which entry and field
    func controlTextDidEndEditing(_ n: Notification) {
        guard let f = n.object as? NSTextField, f.identifier?.rawValue != nil, f.identifier?.rawValue != "on" else { return }
        let k = kind
        guard let idx = visible[k]?[safe: f.tag] else { return }
        let col = f.identifier!.rawValue
        let before = text(k, idx, col)
        if set(k, idx, col, f.stringValue) {
            if text(k, idx, col) != before { persist("edited \(k.title.lowercased()) \(col)") }
            f.stringValue = text(k, idx, col)
        } else {
            f.stringValue = before
            status.stringValue = "A field cannot be empty: the old text is back."
        }
        reload(k)
    }

    func controlTextDidChange(_ n: Notification) {
        if (n.object as? NSSearchField) === search { reloadAll() }
    }
    func textDidChange(_ n: Notification) { if (n.object as? NSTextView) === tryIn { runTry() } }

    // MARK: add, delete
    @objc func addEntryClicked() { addEntry() }
    func addEntry(heard: String? = nil, written: String? = nil) {
        let k = kind
        search.stringValue = ""
        switch k {
        case .words: data.words.append(DictWord(heard: [heard ?? "heard as"], written: written ?? "written as"))
        case .emails: data.emails.append(DictEmail(address: written ?? "name@example.com"))
        case .names:
            let p = (written ?? "").split(separator: " ").map(String.init)
            data.names.append(DictName(first: p.first ?? "First", last: p.count > 1 ? p[1...].joined(separator: " ") : "Last"))
        }
        persist("added a \(k.title.lowercased()) entry")
        reloadAll()
        let row = (visible[k]?.count ?? 1) - 1
        if let t = tables[k], row >= 0 {
            t.scrollRowToVisible(row)
            t.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            window.makeFirstResponder(t)
            t.editColumn(1, row: row, with: nil, select: true)
        }
        status.stringValue = "New entry added: check it and type over what is wrong."
    }
    /// a wrong result of Try it becomes an entry in the open tab
    @objc func addFromTry() {
        let h = tryIn.string.trimmingCharacters(in: .whitespacesAndNewlines), w = tryOut.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { status.stringValue = "Dictate or type a sentence first."; return }
        switch kind {
        case .words: addEntry(heard: h, written: w.isEmpty ? h : w)
        case .emails:
            let at = (w + " " + h).split(separator: " ").map(String.init).first { $0.contains("@") }
            addEntry(written: at ?? w)
        case .names: addEntry(written: w.isEmpty ? h : w)
        }
    }

    @objc func deleteEntries() {
        let k = kind
        guard let t = tables[k], !t.selectedRowIndexes.isEmpty else { status.stringValue = "Select one or more rows first."; return }
        let idxs = Set(t.selectedRowIndexes.compactMap { visible[k]?[safe: $0] })
        switch k {
        case .words: data.words = data.words.enumerated().filter { !idxs.contains($0.offset) }.map(\.element)
        case .emails: data.emails = data.emails.enumerated().filter { !idxs.contains($0.offset) }.map(\.element)
        case .names: data.names = data.names.enumerated().filter { !idxs.contains($0.offset) }.map(\.element)
        }
        persist("deleted \(idxs.count) \(k.title.lowercased()) entries")
        reloadAll()
        status.stringValue = "Deleted \(idxs.count). Export first if you want a copy: nothing here has an undo."
    }

    // MARK: import, export (the same JSON file as the store)
    @objc func exportList() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "vox-dictionary.json"
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        status.stringValue = PersonalDictionary.exported(data, to: u) ? "Exported to \(u.lastPathComponent)." : "The export failed."
    }
    @objc func importList() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let u = p.url else { return }
        guard let other = PersonalDictionary.imported(from: u) else { status.stringValue = "That file is not a dictionary."; return }
        let before = total(.words) + total(.emails) + total(.names)
        data = PersonalDictionary.merged(data, with: other)
        let added = total(.words) + total(.emails) + total(.names) - before
        persist("imported \(added) entries from \(u.lastPathComponent)")
        reloadAll()
        status.stringValue = "Imported \(added) new entries (the ones you already have are not doubled)."
    }

    // MARK: Try it
    func runTry() {
        let src = tryIn.string
        guard !src.isEmpty else { tryOut.string = ""; tryChanges.stringValue = "Nothing typed yet."; return }
        let (out, changes) = PersonalDictionary.apply(src, data)
        let shown = NSMutableAttributedString(string: out, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Cu.ink])
        let ns = out as NSString
        var searchFrom = 0
        for c in changes where !c.to.isEmpty {
            let r = ns.range(of: c.to, options: [], range: NSRange(location: searchFrom, length: ns.length - searchFrom))
            if r.location != NSNotFound {
                shown.addAttributes([.backgroundColor: Cu.copper.withAlphaComponent(0.35), .foregroundColor: Cu.sand,
                                     .underlineStyle: NSUnderlineStyle.single.rawValue], range: r)
                searchFrom = r.location + r.length
            }
        }
        tryOut.textStorage?.setAttributedString(shown)
        tryChanges.stringValue = changes.isEmpty ? "No change: nothing in the lists matches this text."
            : changes.map { "\($0.kind.rawValue): \($0.from) → \($0.to)" }.joined(separator: "   ·   ")
    }
}

extension Array {
    /// nil instead of a crash when the row is gone (a table asks for a row the list no longer has)
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
