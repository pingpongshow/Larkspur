import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Buttons that belong together, on one rounded plate in the toolbar.
final class ToolbarCapsule: View, ToolbarGroup {
    let buttons: [ToolbarButton]
    private static let inset = 2.0
    init(_ buttons: [ToolbarButton]) {
        self.buttons = buttons
        super.init()
        for button in buttons { addSubview(button) }
    }
    private var shown: [ToolbarButton] { buttons.filter { !$0.isHidden } }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(shown.reduce(2 * Self.inset) { $0 + $1.naturalSize().width }, 32)
    }
    override func layout() {
        var x = Self.inset
        for button in shown {
            let size = button.naturalSize()
            button.frame = Rect(x, (bounds.height - size.height) / 2, size.width, size.height)
            x += size.width
        }
    }
    override func draw(_ canvas: Canvas) {
        guard !shown.isEmpty else { return }
        let plate = bounds, isDark = Theme.appearance == .dark
        canvas.shadow(plate.offsetBy(0, 0.5), radius: plate.height / 2, blur: 3, Color(0, 0, 0, isDark ? 0.4 : 0.10))
        canvas.fill(plate, radius: plate.height / 2, isDark ? Color(1, 1, 1, 0.09) : Color(1, 1, 1, 0.92))
        canvas.stroke(plate.insetBy(0.25), radius: plate.height / 2, width: 0.5, isDark ? Color(1, 1, 1, 0.10) : Color(0, 0, 0, 0.08))
    }
}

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
