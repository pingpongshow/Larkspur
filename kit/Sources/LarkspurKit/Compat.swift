import CGraphics

/// For drawing in the way of Core Graphics, where a state is saved and restored
/// in separate calls rather than around a closure. Used by compat/AppKit.
@_spi(Compat) extension Canvas {
    public func save() { mg_canvas_save(handle) }
    public func restore() { mg_canvas_restore(handle) }
    /// Clips until the matching `restore`.
    public func clip(_ rect: Rect, radius: Double = 0) { mg_canvas_clip(handle, rect.c, Float(radius)) }
    /// What is drawn until the matching `restore` fades as one picture.
    public func saveGroup(opacity: Double) { mg_canvas_save_group(handle, Float(opacity)) }
    /// What is drawn until the matching `restore` casts a shadow.
    public func saveShadow(y: Double, blur: Double, _ color: Color) { mg_canvas_save_shadow(handle, Float(y), Float(blur), color.c) }
}
