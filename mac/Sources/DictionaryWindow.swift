// The Dictionary window (v83, 19.12.2026): ONE window, three tabs Words | Emails | Names, full editing from the first version.
//
// Marko, 19.12.2026: "It needs to have in menu one item called dictionary ... Words and emails ... And the third tab is names."
// Rules of the house (modules/full-editing-first-version.md): add, edit every field in place, delete, search, a switch per entry
// (on is green, off is white), import / export; a "Try it" field at the bottom shows the corrected text with every change marked.
// The lists live in PersonalDictionary (Dictionary.swift); every change here is saved at once and is the stored one the next
// take uses (PersonalDictionary.save keeps the cache).
import AppKit
import UniformTypeIdentifiers

final class DictionaryWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSTextViewDelegate, NSSearchFieldDelegate {
    static let shared = DictionaryWindow()

    enum Kind: Int, CaseIterable {
        case words, emails, names
        var title: String { ["Words", "Emails", "Names"][rawValue] }
        /// (column id, header, width, editable); the first column is always the on / off switch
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
            case .emails: return "Your correct addresses. A dictated address (\"jana dot novak at example dot com\") that is close to one of these is written exactly as listed."
            case .names: return "First name and last name as you spell them. A heard pair that sounds like one of these is written with this spelling."
            }
        }
    }

    let window: NSWindow
    var data: DictionaryData
    let tabs = NSTabView()
    var tables: [Kind: NSTableView] = [:]
    var counts: [Kind: NSTextField] = [:]
    var visible: [Kind: [Int]] = [:]          // the rows the search lets through: indexes into the data
    let search = NSSearchField()
    let status = NSTextField(labelWithString: "")
    let tryIn = NSTextView(), tryOut = NSTextView(), tryChanges = NSTextField(labelWithString: "")
    var kind: Kind { Kind(rawValue: tabs.indexOfTabViewItem(tabs.selectedTabViewItem ?? tabs.tabViewItem(at: 0))) ?? .words }
    var query: String { search.stringValue.trimmingCharacters(in: .whitespaces).lowercased() }

    override init() {
        data = PersonalDictionary.load()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Dictionary · Vox to Txt (Mantra)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 520)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Host.bg
        window.setFrameAutosaveName("DictionaryWindow")
        build()
    }

    // MARK: building the window
    func build() {
        search.placeholderString = "Search this list"
        search.delegate = self
        search.setAccessibilityIdentifier("dictionary-search")
        search.sendsSearchStringImmediately = true

        for k in Kind.allCases {
            let t = NSTableView()
            t.tag = k.rawValue
            t.headerView = NSTableHeaderView()
            t.rowHeight = 26
            t.usesAlternatingRowBackgroundColors = true
            t.allowsMultipleSelection = true
            t.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            t.dataSource = self
            t.delegate = self
            t.setAccessibilityIdentifier("dictionary-table-\(k.title.lowercased())")
            for (id, head, w) in k.columns {
                let c = NSTableColumn(identifier: .init(id))
                c.title = head
                c.width = w
                c.minWidth = id == "on" ? 40 : 90
                if id == "on" { c.maxWidth = 40 }
                t.addTableColumn(c)
            }
            tables[k] = t
            let scroll = NSScrollView()
            scroll.documentView = t
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder

            let hint = NSTextField(wrappingLabelWithString: k.hint)
            hint.textColor = Host.muted
            hint.font = .systemFont(ofSize: 11)
            let count = NSTextField(labelWithString: "")
            count.textColor = Host.muted
            count.font = .systemFont(ofSize: 11)
            counts[k] = count

            let add = NSButton(title: "Add", target: self, action: #selector(addEntry))
            add.setAccessibilityIdentifier("dictionary-add-\(k.title.lowercased())")
            let del = NSButton(title: "Delete", target: self, action: #selector(deleteEntries))
            del.setAccessibilityIdentifier("dictionary-delete-\(k.title.lowercased())")
            let bar = NSStackView(views: [add, del, count]); bar.orientation = .horizontal; bar.spacing = 8

            let page = NSStackView(views: [hint, scroll, bar]); page.orientation = .vertical; page.alignment = .leading; page.spacing = 6
            page.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            scroll.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -16).isActive = true
            hint.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -16).isActive = true
            let item = NSTabViewItem(identifier: k.title)
            item.label = k.title
            item.view = page
            tabs.addTabViewItem(item)
        }
        tabs.setAccessibilityIdentifier("dictionary-tabs")
        tabs.delegate = self

        let imp = NSButton(title: "Import…", target: self, action: #selector(importList))
        imp.setAccessibilityIdentifier("dictionary-import")
        let exp = NSButton(title: "Export…", target: self, action: #selector(exportList))
        exp.setAccessibilityIdentifier("dictionary-export")
        status.textColor = Host.muted
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        let top = NSStackView(views: [search, imp, exp]); top.orientation = .horizontal; top.spacing = 8

        // Try it: type or dictate a sentence, see the corrected result with each change marked
        let tryTitle = NSTextField(labelWithString: "Try it: type or dictate a sentence here")
        tryTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        for tv in [tryIn, tryOut] {
            tv.font = .systemFont(ofSize: 13)
            tv.textContainerInset = NSSize(width: 6, height: 6)
            tv.textColor = Host.ink
            tv.backgroundColor = Host.key
            tv.isVerticallyResizable = true
            tv.autoresizingMask = [.width]
            tv.isRichText = tv === tryOut
        }
        tryIn.isEditable = true
        tryIn.insertionPointColor = Host.ink
        tryIn.delegate = self
        tryIn.setAccessibilityIdentifier("dictionary-try-input")
        tryOut.isEditable = false
        tryOut.isSelectable = true
        tryOut.setAccessibilityIdentifier("dictionary-try-output")
        func boxed(_ tv: NSTextView) -> NSScrollView {
            let s = NSScrollView(); s.documentView = tv; s.hasVerticalScroller = true; s.borderType = .bezelBorder
            s.heightAnchor.constraint(equalToConstant: 58).isActive = true
            return s
        }
        tryChanges.textColor = Host.gold
        tryChanges.font = .systemFont(ofSize: 11)
        tryChanges.lineBreakMode = .byWordWrapping
        tryChanges.maximumNumberOfLines = 3
        tryChanges.setAccessibilityIdentifier("dictionary-try-changes")
        let inScroll = boxed(tryIn), outScroll = boxed(tryOut)

        let root = NSStackView(views: [top, tabs, tryTitle, inScroll, outScroll, tryChanges, status])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        for v in [top, tabs, inScroll, outScroll, tryChanges, status] { v.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -24).isActive = true }
        tabs.setContentHuggingPriority(.defaultLow, for: .vertical)
        tabs.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        window.contentView = root
        reloadAll()
    }

    func show() {
        data = PersonalDictionary.load()       // the file may have been changed outside (an import by hand, the private seed)
        reloadAll()
        runTry()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
        counts[k]?.stringValue = (shown == all ? "\(all) entries" : "\(shown) of \(all) entries") + (off > 0 ? ", \(off) off" : "")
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
        f.textColor = isSeed(k, idx) ? Host.sand : Host.ink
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
    @objc func addEntry() {
        let k = kind
        search.stringValue = ""
        switch k {
        case .words: data.words.append(DictWord(heard: ["heard as"], written: "written as"))
        case .emails: data.emails.append(DictEmail(address: "name@example.com"))
        case .names: data.names.append(DictName(first: "First", last: "Last"))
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
        status.stringValue = "New entry added: type over it."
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
        let shown = NSMutableAttributedString(string: out, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Host.ink])
        let ns = out as NSString
        var searchFrom = 0
        for c in changes where !c.to.isEmpty {
            let r = ns.range(of: c.to, options: [], range: NSRange(location: searchFrom, length: ns.length - searchFrom))
            if r.location != NSNotFound {
                shown.addAttributes([.backgroundColor: Host.gold.withAlphaComponent(0.35), .foregroundColor: Host.sand,
                                     .underlineStyle: NSUnderlineStyle.single.rawValue], range: r)
                searchFrom = r.location + r.length
            }
        }
        tryOut.textStorage?.setAttributedString(shown)
        tryChanges.stringValue = changes.isEmpty ? "No change: nothing in the lists matches this text."
            : changes.map { "\($0.kind.rawValue): \($0.from) → \($0.to)" }.joined(separator: "   ·   ")
    }
}

extension DictionaryWindow: NSTabViewDelegate {
    func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) { reloadAll(); status.stringValue = "" }
}

extension Array {
    /// nil instead of a crash when the row is gone (a table asks for a row the list no longer has)
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
