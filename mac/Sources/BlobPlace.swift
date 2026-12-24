import CoreGraphics

// v117 (VB1), Marko, 24.12.2026: "you can see how it covers actual prompt. So position should be a bit up above the prompt."
//
// How high the blob stands (AppKit points, y up). Pure: the numbers come in, the panel's bottom edge goes out.
//   the field is known and reaches the blob's place at the bottom centre: just above the field's top edge
//   the field is known and elsewhere on the screen: at the bottom, as before (never into the middle of the screen, v63)
//   the field is not known, or fills the screen: at the bottom, higher by the Claude app's input box and its status row
enum BlobPlace {
    static let gap: CGFloat = 8
    /// measured 24.12.2026, Claude app in full screen: the top edge of the input box stands 84 pt above the bottom of the screen
    static let raised: CGFloat = 84 + gap
    /// the status row under the input box belongs to the field: 40 pt, and the gap
    static let row: CGFloat = 40 + gap
    /// the room the blob may need during one take: the wave with the status above it and the model below it
    static let room = CGSize(width: 480, height: 88)

    /// field: the box he types in (nil = not known); visible: the screen without menu bar and Dock; low: the place at the bottom
    static func bottom(field: CGRect?, visible v: CGRect, low: CGFloat) -> CGFloat {
        let up = v.minY + raised
        guard let f = field?.intersection(v), !f.isNull, f.width > 0, f.height > 0 else { return up }
        let spot = CGRect(x: v.midX - room.width / 2, y: low, width: room.width, height: room.height)
        let keepOut = CGRect(x: f.minX, y: f.minY - row, width: f.width, height: f.height + row + gap)
        guard keepOut.intersects(spot) else { return low }
        let y = f.maxY + gap
        return y + room.height <= v.minY + v.height * 0.6 ? y : up
    }

    static func selfTests() -> [(String, Bool)] {
        let benq = CGRect(x: 0, y: 0, width: 2560, height: 1415), book = CGRect(x: 2560, y: 0, width: 1512, height: 950)
        let dock = CGRect(x: 0, y: 70, width: 2560, height: 1345)
        func at(_ f: CGRect?, _ v: CGRect) -> CGFloat { bottom(field: f, visible: v, low: v.minY + 14) }
        /// the whole room of the blob at that height, on the screen and off the field
        func clear(_ f: CGRect, _ v: CGRect) -> Bool {
            let r = CGRect(x: v.midX - room.width / 2, y: at(f, v), width: room.width, height: room.height)
            return !r.intersects(f) && v.contains(r)
        }
        let claude = CGRect(x: 896, y: 40, width: 768, height: 44)       // his picture, as Accessibility gave it (y turned)
        let tall = CGRect(x: 896, y: 40, width: 768, height: 300)
        let second = CGRect(x: 2900, y: 40, width: 768, height: 44)
        let atEdge = CGRect(x: 896, y: 0, width: 768, height: 30)
        let search = CGRect(x: 900, y: 1300, width: 700, height: 40), side = CGRect(x: 20, y: 40, width: 500, height: 44)
        let rowOnly = CGRect(x: 896, y: 105, width: 768, height: 44)     // the blob's old place is under this field, on its status row
        return [("blob place: Claude in full screen, just above the prompt", at(claude, benq) == 92 && clear(claude, benq)),
                ("blob place: a prompt of many lines", at(tall, benq) == 348 && clear(tall, benq)),
                ("blob place: the field is not known, raised", at(nil, benq) == 92 && at(nil, dock) == 162),
                ("blob place: a field at the very bottom of the screen", at(atEdge, benq) == 38 && clear(atEdge, benq)),
                ("blob place: the second screen", at(second, book) == 92 && clear(second, book) && at(nil, book) == 92),
                ("blob place: the status row under the field stays free", at(rowOnly, benq) == 157 && clear(rowOnly, benq)),
                ("blob place: a field elsewhere leaves it at the bottom", at(search, benq) == 14 && at(side, benq) == 14),
                ("blob place: a field that fills the screen, or lies on another one, counts as not known", at(benq, benq) == 92 && at(second, benq) == 92)]
    }
}
