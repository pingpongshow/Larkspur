import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The sidebar as a rounded panel of its own, a little in from the window's
/// edges, as in today's Finder. It is solid, like the window.
final class InsetSidebar: View {
    private let inside: View
    static let margin = 8.0
    init(_ inside: View) { self.inside = inside; super.init(); addSubview(inside) }
    private var panel: Rect { Rect(Self.margin, Self.margin, max(0, bounds.width - Self.margin * 1.5), max(0, bounds.height - 2 * Self.margin)) }
    override func layout() {
        // The window's buttons lie on the panel; the places begin below them.
        let top = window?.isFullHeight == true && convertToWindow(Point(0, 0)).y == 0 ? window!.titleBarHeight : Self.margin
        inside.frame = Rect(panel.x, top, panel.width, max(0, panel.y + panel.height - 6 - top))
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        let radius = 12.0
        canvas.shadow(panel.offsetBy(0, 0.5), radius: radius, blur: 4, Color(0, 0, 0, Theme.appearance == .dark ? 0.35 : 0.08))
        canvas.fill(panel, radius: radius, theme.sidebar)
        canvas.stroke(panel.insetBy(0.25), radius: radius, width: 0.5, Theme.appearance == .dark ? Color(1, 1, 1, 0.08) : Color(0, 0, 0, 0.07))
    }
}
