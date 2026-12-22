// v91, FIND A SETTING in the old window (Marko, 22.12.2026: "have a search field for settings so I can find quickly the settings").
// The list of the settings and the filter are the dashboard's own file, Resources/settings/search.js, run here in JavaScriptCore:
// one list, one filter, two windows. While something is typed the results stand where the tabs were; a click goes to the control
// itself (its tab, scrolled to, framed for a moment); a setting only the dashboard has opens the dashboard on its tab.
import AppKit
import JavaScriptCore

enum SettingsFind {
    struct Hit {
        let id: String, label: String, help: String, section: String
        let tab: String                       // the dashboard's tab, "" = not there
        let place: (tab: String, id: String)?   // the window's tab ("" = above the tabs) and the control's accessibility id
    }

    private static let js: JSValue? = {
        guard let u = Bundle.main.resourceURL?.appendingPathComponent("settings/search.js"),
              let code = try? String(contentsOf: u, encoding: .utf8), let c = JSContext() else { return nil }
        c.exceptionHandler = { _, e in appendLog("settings search: \(e?.toString() ?? "error")") }
        c.evaluateScript(code)
        return c.objectForKeyedSubscript("SettingsSearch")
    }()

    static func find(_ q: String) -> [Hit] {
        hits(js?.invokeMethod("find", withArguments: [q]))
    }
    private static func hits(_ v: JSValue?) -> [Hit] {
        let found = v?.toArray() as? [[String: Any]] ?? []
        return found.map { e in
            func s(_ k: String) -> String { e[k] as? String ?? "" }
            let w = e["win"] as? [String] ?? []
            return Hit(id: s("id"), label: s("label"), help: s("help"), section: s("section"), tab: s("tab"), place: w.count == 2 ? (w[0], w[1]) : nil)
        }
    }
    /// v92: the settings whose control is not in the window (a control no longer laid out is a result that leads nowhere)
    static func missing(in w: SettingsWindow) -> [String] {
        let all = hits(js?.objectForKeyedSubscript("list"))
        if all.isEmpty { return ["the list"] }
        return all.filter { h in
            guard let p = h.place else { return false }
            let page = p.tab.isEmpty ? w.window.contentView : w.tabs.tabViewItems.first { $0.label == p.tab }?.view
            return page.flatMap { SettingsWindow.named(p.id, in: $0) } == nil
        }.map(\.id)
    }
    static func marks(_ text: String, _ q: String) -> [NSRange] {
        let m = js?.invokeMethod("marks", withArguments: [text, q])?.toArray() as? [[NSNumber]] ?? []
        return m.filter { $0.count == 2 }.map { NSRange(location: $0[0].intValue, length: $0[1].intValue - $0[0].intValue) }
    }

    static func selfTests() -> [(String, Bool)] {
        func ids(_ q: String) -> [String] { find(q).map(\.id) }
        return [("assembly finds the key import", ids("assembly").contains("keys")),
                ("Croatian letters or not", ids("klju\u{10D}").contains("keys") && ids("kljuc") == ids("KLJU\u{10C}")),
                ("a control in the window is named", find("english key").first?.place?.id == "hotkeyEN"),
                ("a setting of the dashboard only", find("cut at pauses").first.map { $0.place == nil && $0.tab == "dictate" } ?? false),
                ("nonsense and nothing find none", ids("qqzzx").isEmpty && ids(" ").isEmpty),
                ("the match is marked", marks("Engine keys", "KEY") == [NSRange(location: 7, length: 3)])]
    }
}

/// the field and its results; the window puts both in place
final class FindPane: NSObject, NSSearchFieldDelegate {
    let field = NSSearchField()
    let results = NSScrollView()
    private let col = NSStackView()
    private var hits: [SettingsFind.Hit] = []
    /// something is typed (the results are shown) or not (the tabs are)
    var onSearch: ((Bool) -> Void)?
    var onGo: ((SettingsFind.Hit) -> Void)?

    override init() {
        super.init()
        field.placeholderString = "Find a setting"
        field.toolTip = "Command F"
        field.sendsSearchStringImmediately = true
        field.target = self; field.action = #selector(typed)
        field.delegate = self
        field.setAccessibilityIdentifier("findSetting"); field.setAccessibilityLabel("Find a setting")
        col.orientation = .vertical; col.alignment = .leading; col.spacing = 4
        col.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        let holder = FlippedView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        col.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(col)
        results.documentView = holder
        results.hasVerticalScroller = true; results.autohidesScrollers = true; results.drawsBackground = false
        results.isHidden = true
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: holder.leadingAnchor), col.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            col.topAnchor.constraint(equalTo: holder.topAnchor), col.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            holder.widthAnchor.constraint(equalTo: results.contentView.widthAnchor)])
    }

    func show(_ q: String) { field.stringValue = q; typed() }
    func clear() { show("") }
    func focus() { field.window?.makeFirstResponder(field); field.currentEditor()?.selectAll(nil) }

    func controlTextDidChange(_ n: Notification) { typed() }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { clear(); return true }
        if sel == #selector(NSResponder.insertNewline(_:)), let h = hits.first { onGo?(h); return true }
        return false
    }

    @objc private func typed() {
        let q = field.stringValue
        let on = !q.trimmingCharacters(in: .whitespaces).isEmpty
        hits = on ? SettingsFind.find(q) : []
        for v in col.arrangedSubviews { v.removeFromSuperview() }
        if on && hits.isEmpty {
            let none = NSTextField(labelWithString: "No setting found")
            none.font = .systemFont(ofSize: 13); none.textColor = Host.muted
            none.setAccessibilityIdentifier("findNone")
            col.addArrangedSubview(none)
        }
        // the sections in the order of their best hit; one without a hit is not there
        var sections: [String] = []
        for h in hits where !sections.contains(h.section) { sections.append(h.section) }
        for s in sections {
            let head = NSTextField(labelWithAttributedString: marked(s.uppercased(), q, .systemFont(ofSize: 10.5, weight: .bold), Host.gold))
            if let last = col.arrangedSubviews.last { col.setCustomSpacing(14, after: last) }
            col.addArrangedSubview(head)
            for (i, h) in hits.enumerated() where h.section == s { col.addArrangedSubview(row(h, i, q)) }
        }
        results.isHidden = !on
        onSearch?(on)
    }

    private func marked(_ t: String, _ q: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        let a = NSMutableAttributedString(string: t, attributes: [.font: font, .foregroundColor: color])
        for r in SettingsFind.marks(t, q) { a.addAttributes([.backgroundColor: Ink.amber, .foregroundColor: NSColor.black], range: r) }
        return a
    }
    private func row(_ h: SettingsFind.Hit, _ i: Int, _ q: String) -> NSButton {
        let b = NSButton(title: h.label, target: self, action: #selector(pressed(_:)))
        let t = NSMutableAttributedString(attributedString: marked(h.label, q, .systemFont(ofSize: 13, weight: .medium), Host.ink))
        t.append(marked("   " + h.help, q, .systemFont(ofSize: 12), Host.muted))
        if h.place == nil { t.append(NSAttributedString(string: "   in the dashboard", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Host.gold])) }
        b.attributedTitle = t
        b.isBordered = false; b.alignment = .left; b.tag = i
        b.setAccessibilityLabel(h.label); b.setAccessibilityIdentifier("found-" + h.id)
        b.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return b
    }
    @objc private func pressed(_ b: NSButton) { if hits.indices.contains(b.tag) { onGo?(hits[b.tag]) } }
}

extension SettingsWindow {
    /// the control itself: its tab, scrolled to, framed for a moment
    func goTo(_ h: SettingsFind.Hit) {
        finder.clear()
        guard let place = h.place else { SettingsWeb.shared.show(tab: h.tab); return }
        if !place.tab.isEmpty, let i = tabs.tabViewItems.firstIndex(where: { $0.label == place.tab }) { tabs.selectTabViewItem(at: i) }
        DispatchQueue.main.async { [weak self] in
            guard let box = self?.window.contentView else { return }
            box.layoutSubtreeIfNeeded()
            guard let v = SettingsWindow.named(place.id, in: box) else { appendLog("settings search: no control \(place.id)"); return }
            v.scrollToVisible(v.bounds.insetBy(dx: 0, dy: -24))
            let frame = NSView(frame: box.convert(v.bounds, from: v).insetBy(dx: -5, dy: -4))
            frame.wantsLayer = true
            frame.layer?.borderColor = Ink.amber.cgColor; frame.layer?.borderWidth = 2; frame.layer?.cornerRadius = 6
            box.addSubview(frame)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { frame.removeFromSuperview() }
        }
    }
    static func named(_ id: String, in v: NSView) -> NSView? {
        if v.accessibilityIdentifier() == id { return v }
        for s in v.subviews { if let f = named(id, in: s) { return f } }
        return nil
    }
}
