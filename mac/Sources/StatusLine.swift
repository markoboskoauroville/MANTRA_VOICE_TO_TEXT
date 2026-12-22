// THE STATUS LINE in the menu-bar item (MenuDisplay.swift): what the app is doing, in small letters on a dark band, with the
// hairline level meter on its bottom edge. The item's button takes every click. No tooltip: nothing shows on hover (v100).
// Until v99 it was BandField in Pill.swift, the floating bar (Marko, 22.12.2026: "Just remove this code and this thing").
import AppKit

final class StatusLine: NSTextField {
    static func make() -> StatusLine {
        let l = StatusLine(labelWithString: "")
        l.alignment = .center
        l.font = .monospacedSystemFont(ofSize: 9.5, weight: .semibold)
        l.textColor = NSColor(white: 1, alpha: 0.75)
        l.lineBreakMode = .byTruncatingTail
        let sh = NSShadow(); sh.shadowColor = .black; sh.shadowBlurRadius = 3; l.shadow = sh
        return l
    }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { "Vox to Txt display" }
    // v28 (Marko, 15.11.2026: "This small display which I can detach ... needs to have hairline Vometer at the bottom"):
    // TTT's hairline meter (MaRecordMeter.kt): a rounded track at 18 %, green, orange above -12 dB, red above -3 dB, floor
    // -54 dB, a peak hold that falls back slowly. One bar (the microphone is mono: MANTRA_MANIFEST vu-meter-mono-stereo.md).
    // nil = no take recording: the track alone.
    // v31 (Marko, 15.11.2026: "the VU meter on a small blob should be down not up"): an NSTextField is flipped (origin top left), so y: 1 drew at the TOP; the track now follows isFlipped and sits on the bottom edge.
    static let meterFloor: Float = -54
    var meterDB: Float? {
        didSet {
            if let db = meterDB { meterPeak = max(db, meterPeak - 0.35) } else { meterPeak = StatusLine.meterFloor }
            needsDisplay = true
        }
    }
    private var meterPeak: Float = StatusLine.meterFloor
    private func meterX(_ db: Float, _ track: NSRect) -> CGFloat {
        let f = CGFloat(max(0, min(1, (db - StatusLine.meterFloor) / -StatusLine.meterFloor)))
        return track.minX + f * track.width
    }
    private func drawMeter(in band: NSRect) {
        let track = NSRect(x: band.minX + 7, y: isFlipped ? band.maxY - 3 : band.minY + 1, width: max(0, band.width - 14), height: 2)
        guard track.width > 4 else { return }
        NSColor(white: 1, alpha: 0.18).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1).fill()
        guard let db = meterDB, db > StatusLine.meterFloor else { return }
        let end = meterX(db, track), x12 = meterX(-12, track), x3 = meterX(-3, track)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: end - track.minX, height: track.height), xRadius: 1, yRadius: 1).addClip()
        Ink.green.setFill(); NSRect(x: track.minX, y: track.minY, width: min(end, x12) - track.minX, height: track.height).fill()
        if end > x12 { NSColor.orange.setFill(); NSRect(x: x12, y: track.minY, width: min(end, x3) - x12, height: track.height).fill() }
        if end > x3 { Ink.red.setFill(); NSRect(x: x3, y: track.minY, width: end - x3, height: track.height).fill() }
        NSGraphicsContext.restoreGraphicsState()
        let px = meterX(meterPeak, track)
        (meterPeak > -3 ? Ink.red : meterPeak > -12 ? NSColor.orange : Ink.green).setFill()
        NSRect(x: min(px, track.maxX - 2), y: track.minY, width: 2, height: track.height).fill()
    }
    override func draw(_ r: NSRect) {
        if !stringValue.isEmpty {
            let w = min(bounds.width, ceil(attributedStringValue.size().width) + 16)
            NSColor(white: 0, alpha: 0.55).setFill()
            let rect = NSRect(x: (bounds.width - w) / 2, y: 0, width: w, height: bounds.height)
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            drawMeter(in: rect)
        }
        super.draw(r)
    }
}
