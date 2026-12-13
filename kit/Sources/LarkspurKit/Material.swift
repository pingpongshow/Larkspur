import CWayland

/// What a translucent area is for. The window server chooses the look.
public enum Material: UInt32, Sendable {
    case window, sidebar, titleBar, menu, panel, menuBar
    /// Clear, with a bright rim that the window server draws.
    case glass
    /// The same for text.
    case tile
    /// Only blurs, and fades out at its border. For what lies behind tiles.
    case veil

    /// The window server draws its edge.
    var isGlass: Bool { [.menu, .glass, .tile, .veil].contains(self) }
}

/// Shows a blurred picture of what is behind the window, instead of the
/// window's own background. Its subviews draw on top.
open class MaterialView: View {
    public let material: Material
    /// Corners that coincide with the window's own follow those instead, unless
    /// there is no window around it.
    public var cornerRadius = 0.0 { didSet { if cornerRadius != oldValue { setNeedsDisplay() } } }

    /// The line along its border; nil for the usual one.
    public var edge: Color? { didSet { setNeedsDisplay() } }

    public init(_ material: Material) {
        self.material = material
        super.init()
    }

    open override func draw(_ canvas: Canvas) {
        if Application.shared.materialManager != nil {
            canvas.erase(bounds, radius: cornerRadius)
        } else {
            if material == .veil { return }
            canvas.fill(bounds, radius: cornerRadius, material == .titleBar ? theme.titleBar : theme.sidebar)
        }
        if cornerRadius > 0, !material.isGlass || Application.shared.materialManager == nil { canvas.stroke(bounds, radius: cornerRadius, width: 1 / (host?.pixelScale ?? 1), edge ?? theme.separator) }
    }
}

/// Keeps the window server informed about a window's materials, and about the
/// parts that are solid, behind which it need not draw anything.
final class MaterialLayer {
    private struct Shape: Equatable {
        var area = Rect(0, 0, 0, 0)
        var corners: [Double] = [] // Top left, top right, bottom right, bottom left.
        var appearance: Appearance?
    }
    private final class Entry {
        let object: OpaquePointer
        var shape = Shape()
        init(_ object: OpaquePointer) { self.object = object }
    }
    private struct Outline: Equatable {
        var size: Size
        var radius: Double
        var holes: [Rect]
    }

    private let surface: OpaquePointer
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var outline: Outline?

    init(surface: OpaquePointer) { self.surface = surface }

    /// Takes effect with the next commit, together with the pixels.
    func update(_ root: View, size: Size, scale: Double, radius: Double, isTransparent: Bool) {
        guard let manager = Application.shared.materialManager else {
            return updateSolidArea(Outline(size: size, radius: radius, holes: isTransparent ? [Rect(size: size)] : []))
        }
        var seen: Set<ObjectIdentifier> = []
        var holes: [Rect] = []
        root.forEachView { view in
            guard let view = view as? MaterialView, view.bounds.width > 0, view.bounds.height > 0 else { return }
            let id = ObjectIdentifier(view)
            seen.insert(id)
            let entry = entries[id] ?? {
                let object = larkspur_material_manager_v1_create_material(manager, surface)!
                larkspur_material_v1_set_kind(object, view.material.rawValue)
                let new = Entry(object)
                entries[id] = new
                return new
            }()
            let origin = view.convertToWindow(Point(0, 0))
            var shape = Self.shape(
                view.bounds.offsetBy(origin.x, origin.y), size: size, scale: scale, windowRadius: radius)
            if isTransparent { shape.corners = Array(repeating: view.cornerRadius, count: 4) }
            holes.append(shape.area)
            guard shape != entry.shape else { return }
            entry.shape = shape
            let fixed = { (v: Double) in wl_fixed_from_double(v) }
            let (a, c) = (shape.area, shape.corners)
            larkspur_material_v1_set_area(entry.object, fixed(a.x), fixed(a.y), fixed(a.width), fixed(a.height))
            larkspur_material_v1_set_corners(entry.object, fixed(c[0]), fixed(c[1]), fixed(c[2]), fixed(c[3]))
            larkspur_material_v1_set_appearance(
                entry.object, shape.appearance == .dark
                    ? LARKSPUR_MATERIAL_V1_APPEARANCE_DARK.rawValue : LARKSPUR_MATERIAL_V1_APPEARANCE_LIGHT.rawValue)
        }
        for (id, entry) in entries where !seen.contains(id) {
            larkspur_material_v1_destroy(entry.object)
            entries[id] = nil
        }
        updateSolidArea(Outline(size: size, radius: radius, holes: isTransparent ? [Rect(size: size)] : holes))
    }

    func removeAll() {
        entries.values.forEach { larkspur_material_v1_destroy($0.object) }
        entries.removeAll()
    }

    private static func shape(
        _ r: Rect, size: Size, scale: Double, windowRadius: Double
    ) -> Shape {
        // Reach under the content next to it up to whole pixels, so that no
        // line of the background shines through between the two.
        let down = { (v: Double) in (v * scale + 0.001).rounded(.down) / scale }
        let up = { (v: Double) in (v * scale - 0.001).rounded(.up) / scale }
        let (left, top) = (down(r.x), down(r.y))
        let (right, bottom) = (up(r.x + r.width), up(r.y + r.height))
        let (atLeft, atTop) = (left <= 0, top <= 0)
        let (atRight, atBottom) = (right >= size.width, bottom >= size.height)
        // The hole that the view leaves in the window gives it its other corners.
        let corner = { (inWindowCorner: Bool) in inWindowCorner ? windowRadius : 0 }
        return Shape(
            area: Rect(left, top, right - left, bottom - top),
            corners: [corner(atLeft && atTop), corner(atRight && atTop), corner(atRight && atBottom), corner(atLeft && atBottom)],
            appearance: Theme.appearance)
    }

    private func updateSolidArea(_ new: Outline) {
        guard new != outline, let region = wl_compositor_create_region(Application.shared.compositor) else { return }
        outline = new
        let (w, h) = (Int32(new.size.width), Int32(new.size.height))
        let r = Int32(new.radius.rounded(.up))
        wl_region_add(region, 0, r, w, h - 2 * r)
        if r > 0 {
            wl_region_add(region, r, 0, w - 2 * r, r)
            wl_region_add(region, r, h - r, w - 2 * r, r)
        }
        for hole in new.holes {
            let x = Int32(hole.x.rounded(.down)), y = Int32(hole.y.rounded(.down))
            let right = Int32((hole.x + hole.width).rounded(.up)), bottom = Int32((hole.y + hole.height).rounded(.up))
            wl_region_subtract(region, x, y, right - x, bottom - y)
        }
        wl_surface_set_opaque_region(surface, region)
        wl_region_destroy(region)
    }
}
