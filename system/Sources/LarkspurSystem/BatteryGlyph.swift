import Foundation
@_spi(Shell) import LarkspurKit

/// A battery as full as the real one. Its tip points to where the language ends.
public enum BatteryGlyph {
    public static let size = Size(23, 11), tip = 3.0
    /// `p` is where the body starts, without the tip.
    public static func draw(_ canvas: Canvas, at p: Point, _ color: Color) {
        let battery = Battery.shared, rtl = Theme.isRightToLeft, body = Rect(p.x, p.y, size.width, size.height)
        canvas.stroke(body, radius: 3.2, width: 1, color.opacity(0.5))
        canvas.fill(Rect(rtl ? body.x - tip : body.x + body.width + 1.2, body.y + 3.5, 1.8, 4), radius: 0.9, color.opacity(0.5))
        let fill = battery.isPluggedIn ? Color(hex: 0x2FA84F) : battery.level <= 0.2 ? Theme.current.destructive : color, w = max(2, 19 * battery.level)
        canvas.fill(Rect(rtl ? body.x + body.width - 2 - w : body.x + 2, body.y + 2, w, 7), radius: 1.6, fill)
        if battery.isPluggedIn { canvas.draw(.bolt, in: body, size: 13, weight: 1.8, Theme.current.text) }
    }
}
