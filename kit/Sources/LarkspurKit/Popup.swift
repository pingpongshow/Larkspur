import CWayland
import Foundation

/// A surface that opens from a window or another pop-up, such as a menu. The
/// window server keeps it on the screen.
class Popup: SurfaceHost {
    enum Place {
        /// With its corner at a point.
        case at(Point)
        /// Below something, or above it if there is no room.
        case below(Rect)
        /// Next to something, as a submenu.
        case beside(Rect)
        /// Right below something, as from the menu bar.
        case hanging(Rect)
        /// On top of something, moved by an offset.
        case over(Rect, Point)
    }

    let parent: SurfaceHost
    /// Relative to the parent.
    private(set) var position = Point(0, 0)
    private var popup: OpaquePointer!

    override var window: Window? { parent.window }
    override var base: BaseHost? { parent.base }
    override func contentChanged() { base?.accessibilityNeedsUpdate() }

    /// Takes the mouse and keyboard until it closes.
    init(parent: SurfaceHost, size: Size, place: Place) {
        self.parent = parent
        super.init(size: Size(size.width.rounded(.up), size.height.rounded(.up)))
        let positioner = xdg_wm_base_create_positioner(Application.shared.wmBase)
        xdg_positioner_set_size(positioner, Int32(self.size.width), Int32(self.size.height))
        let rtl = Theme.isRightToLeft
        let start = rtl ? XDG_POSITIONER_ANCHOR_TOP_RIGHT : XDG_POSITIONER_ANCHOR_TOP_LEFT
        let grow = rtl ? XDG_POSITIONER_GRAVITY_BOTTOM_LEFT : XDG_POSITIONER_GRAVITY_BOTTOM_RIGHT
        var (anchor, rect, offset) = (start, Rect(0, 0, 1, 1), Point(0, 0))
        var adjust = XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_RESIZE_Y.rawValue
        switch place {
        case .at(let p):
            rect = Rect(p.x, p.y, 1, 1)
            adjust |= XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X.rawValue | XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_Y.rawValue
        case .below(let r):
            rect = r
            anchor = rtl ? XDG_POSITIONER_ANCHOR_BOTTOM_RIGHT : XDG_POSITIONER_ANCHOR_BOTTOM_LEFT
            offset.y = 4
            adjust |= XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X.rawValue | XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_Y.rawValue
        case .hanging(let r):
            rect = r
            anchor = rtl ? XDG_POSITIONER_ANCHOR_BOTTOM_RIGHT : XDG_POSITIONER_ANCHOR_BOTTOM_LEFT
            adjust |= XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X.rawValue
        case .beside(let r):
            rect = r
            anchor = rtl ? XDG_POSITIONER_ANCHOR_TOP_LEFT : XDG_POSITIONER_ANCHOR_TOP_RIGHT
            offset.y = -MenuPopup.padding
            adjust |= XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_X.rawValue | XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_Y.rawValue
        case .over(let r, let by):
            (rect, offset) = (r, by)
            adjust |= XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X.rawValue | XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_Y.rawValue
        }
        // It may be scrolled out of sight in part, but must lie in the parent.
        rect = rect.intersection(Rect(size: parent.size))
        xdg_positioner_set_anchor_rect(positioner, Int32(rect.x), Int32(rect.y), Int32(max(1, rect.width)), Int32(max(1, rect.height)))
        xdg_positioner_set_anchor(positioner, anchor.rawValue)
        xdg_positioner_set_gravity(positioner, grow.rawValue)
        xdg_positioner_set_constraint_adjustment(positioner, adjust)
        xdg_positioner_set_offset(positioner, Int32(offset.x.rounded()), Int32(offset.y.rounded()))
        popup = xdg_surface_get_popup(xdgSurface, parent.xdgSurface, positioner)
        xdg_positioner_destroy(positioner)
        if let bar = parent as? ScreenBar { bar.adopt(popup) }
        xdg_popup_add_listener(popup, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        xdg_popup_grab(popup, Application.shared.seat, Application.shared.lastSerial)
        wl_surface_commit(surface)
        base?.popups.append(self)
    }

    func close() {
        guard !isClosed else { return }
        base?.popups.removeAll { $0 === self }
        destroy { xdg_popup_destroy(popup) }
        base?.accessibilityNeedsUpdate()
    }

    /// The window server closed it, for example after a click elsewhere.
    func dismissed() { close() }

    private static let listener = Listeners.make(xdg_popup_listener(
        configure: { data, _, x, y, width, height in
            let popup = Unmanaged<Popup>.fromOpaque(data!).takeUnretainedValue()
            popup.position = Point(Double(x), Double(y))
            if width > 0, height > 0 { popup.pendingSize = Size(Double(width), Double(height)) }
            popup.contentChanged()
        },
        popup_done: { data, _ in Unmanaged<Popup>.fromOpaque(data!).takeUnretainedValue().dismissed() },
        repositioned: { _, _, _ in }))
}
