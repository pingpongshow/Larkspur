import CGraphics

/// Drawing commands for one frame. Only valid during `View.draw`.
public final class Canvas {
    let handle: OpaquePointer
    /// It draws a printed page or a PDF document, not the screen.
    public let isPaper: Bool

    init(_ handle: OpaquePointer, isPaper: Bool = false) { (self.handle, self.isPaper) = (handle, isPaper) }

    public func translated(_ x: Double, _ y: Double, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(x), Float(y))
        body()
        mg_canvas_restore(handle)
    }

    /// Scales around a point.
    public func scaled(_ factor: Double, around p: Point, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(p.x), Float(p.y))
        mg_canvas_scale(handle, Float(factor), Float(factor))
        mg_canvas_translate(handle, Float(-p.x), Float(-p.y))
        body()
        mg_canvas_restore(handle)
    }

    /// Turns clockwise around a point, in degrees.
    public func rotated(_ degrees: Double, around p: Point, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(p.x), Float(p.y))
        mg_canvas_rotate(handle, Float(degrees))
        mg_canvas_translate(handle, Float(-p.x), Float(-p.y))
        body()
        mg_canvas_restore(handle)
    }

    /// Mirrors around a point: left and right, or up and down.
    public func mirrored(across: Bool, down: Bool, around p: Point, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(p.x), Float(p.y))
        mg_canvas_scale(handle, across ? -1 : 1, down ? -1 : 1)
        mg_canvas_translate(handle, Float(-p.x), Float(-p.y))
        body()
        mg_canvas_restore(handle)
    }

    public func clipped(to rect: Rect, radius: Double = 0, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_clip(handle, rect.c, Float(radius))
        body()
        mg_canvas_restore(handle)
    }

    public func fill(_ rect: Rect, radius: Double = 0, _ color: Color) {
        mg_canvas_fill(handle, rect.c, Float(radius), color.c)
    }

    /// Makes an area transparent again.
    func erase(_ rect: Rect, radius: Double = 0) {
        clipped(to: rect, radius: radius) { mg_canvas_clear(handle, mg_color()) }
    }

    /// An outline that stays inside `rect`.
    public func stroke(_ rect: Rect, radius: Double = 0, width: Double = 1, _ color: Color) {
        mg_canvas_stroke(handle, rect.c, Float(radius), Float(width), color.c)
    }

    public func line(from a: Point, to b: Point, width: Double, _ color: Color) {
        mg_canvas_line(handle, Float(a.x), Float(a.y), Float(b.x), Float(b.y), Float(width), color.c)
    }

    public func draw(_ text: TextLayout, at p: Point) {
        mg_text_draw(text.handle, handle, Float(p.x), Float(p.y))
    }
}

extension Rect {
    var c: mg_rect { mg_rect(x: Float(x), y: Float(y), width: Float(width), height: Float(height)) }
    init(_ r: mg_rect) { self.init(Double(r.x), Double(r.y), Double(r.width), Double(r.height)) }
}

extension Color {
    var c: mg_color { mg_color(r: Float(r), g: Float(g), b: Float(b), a: Float(a)) }
}
