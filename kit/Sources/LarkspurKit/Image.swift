import CGraphics
import Foundation

/// A picture, such as an icon or a photo. Smaller versions are kept with it, so
/// it stays clear when it is drawn at a smaller size.
public final class Image: @unchecked Sendable { // It never changes.
    let handle: OpaquePointer
    /// In pixels.
    public let width, height: Int

    private init?(_ handle: OpaquePointer?) {
        guard let handle else { return nil }
        self.handle = handle
        var w: Int32 = 0, h: Int32 = 0
        mg_image_get_size(handle, &w, &h)
        (width, height) = (Int(w), Int(h))
    }
    deinit { mg_image_destroy(handle) }

    /// Reads a PNG, JPEG, WebP or SVG file, made to fit into a size in pixels.
    /// Works on any thread.
    public convenience init?(path: String, fitting width: Int, _ height: Int) {
        self.init(mg_image_load(path, Int32(width), Int32(height)))
    }

    /// Writes a PNG file that keeps some texts with it.
    @_spi(Shell) public func save(to path: String, texts: [(String, String)] = []) -> Bool {
        let words: [String] = texts.flatMap { [$0.0, $0.1] }, copies: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }
        defer { for p in copies { free(p) } }
        var all: [UnsafePointer<CChar>?] = copies.map { UnsafePointer($0) }
        return mg_image_save(handle, path, &all, Int32(texts.count))
    }

    /// Copies premultiplied BGRA pixels, without space between the rows.
    public convenience init?(pixels: UnsafeRawBufferPointer, width: Int, height: Int) {
        guard pixels.count >= width * height * 4 else { return nil }
        self.init(mg_image_create(pixels.baseAddress, Int32(width), Int32(height), width * 4))
    }

    public enum Format: Sendable { case png, jpeg, webp }
    /// Writes premultiplied BGRA pixels into a file. `quality` goes up to 100,
    /// which for WebP means without any loss.
    public static func write(_ pixels: UnsafeRawPointer, width: Int, height: Int, to path: String, as format: Format, quality: Double = 90) -> Bool {
        mg_pixels_write(pixels, Int32(width), Int32(height), width * 4, path, format == .png ? MG_PNG : format == .jpeg ? MG_JPEG : MG_WEBP, Float(quality))
    }

    /// Draws a new one. `scale` is how many pixels make one unit of the canvas.
    public convenience init?(width: Int, height: Int, scale: Double = 1, _ draw: (Canvas) -> Void) {
        guard let pixels = Self.render(width: width, height: height, scale: scale, draw) else { return nil }
        self.init(mg_image_create(pixels, Int32(width), Int32(height), width * 4))
    }

    /// The pixels of a drawing, as premultiplied BGRA.
    @_spi(Shell) public static func render(width: Int, height: Int, scale: Double = 1, _ draw: (Canvas) -> Void) -> [UInt32]? {
        var pixels = [UInt32](repeating: 0, count: width * height)
        let done = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let canvas = mg_canvas_create_raster(bytes.baseAddress, Int32(width), Int32(height), width * 4) else { return false }
            mg_canvas_scale(canvas, Float(scale), Float(scale))
            draw(Canvas(canvas))
            mg_canvas_destroy(canvas)
            return true
        }
        return done ? pixels : nil
    }
}

extension Canvas {
    /// Stretches a picture over a rectangle. `shade` darkens it.
    public func draw(_ image: Image, in rect: Rect, radius: Double = 0, opacity: Double = 1, shade: Double = 0) {
        mg_canvas_draw_image(handle, image.handle, rect.c, Float(radius), Float(opacity), Float(shade))
    }
    /// Colours that change evenly from the top to the bottom.
    public func fill(_ rect: Rect, radius: Double = 0, from top: Color, to bottom: Color) {
        mg_canvas_fill_gradient(handle, rect.c, Float(radius), top.c, bottom.c)
    }
    public func fill(_ shape: Shape, _ color: Color) { mg_canvas_fill_path(handle, shape.handle, color.c) }
    public func fill(_ shape: Shape, from top: Color, to bottom: Color) {
        mg_canvas_fill_path_gradient(handle, shape.handle, top.c, bottom.c)
    }
    public func stroke(_ shape: Shape, width: Double, _ color: Color) { mg_canvas_stroke_path(handle, shape.handle, Float(width), color.c) }
    /// Everything drawn in `body` fades as one picture.
    public func faded(_ opacity: Double, _ body: () -> Void) {
        guard opacity < 0.999 else { return body() }
        mg_canvas_save_group(handle, Float(opacity))
        body()
        mg_canvas_restore(handle)
    }
    /// Everything drawn in `body` casts one shadow, such as letters on a picture.
    public func shadowed(y: Double = 0, blur: Double, _ color: Color, _ body: () -> Void) {
        mg_canvas_save_shadow(handle, Float(y), Float(blur), color.c)
        body()
        mg_canvas_restore(handle)
    }
    /// Maps units of 1 by 1 to a rectangle, for shapes drawn at any size.
    public func mapped(to rect: Rect, units: Double = 1, _ body: () -> Void) {
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(rect.x), Float(rect.y))
        mg_canvas_scale(handle, Float(rect.width / units), Float(rect.height / units))
        body()
        mg_canvas_restore(handle)
    }
}

/// One picture of a film, as decoders give it: light in the first plane, colour
/// in the others. The graphics chip turns it into colours while it is drawn.
public final class FilmPicture {
    let handle: OpaquePointer
    private final class Owner { let release: () -> Void; init(_ release: @escaping () -> Void) { self.release = release } }

    public struct Planes {
        public var planes: [(UnsafePointer<UInt8>, stride: Int)]
        public var width, height, downX, downY, matrix: Int
        public var isFullRange: Bool
        public var turns: Int
        public init(_ planes: [(UnsafePointer<UInt8>, stride: Int)], width: Int, height: Int, downX: Int, downY: Int, matrix: Int, isFullRange: Bool, turns: Int) {
            (self.planes, self.width, self.height, self.downX, self.downY, self.matrix, self.isFullRange, self.turns) = (planes, width, height, downX, downY, matrix, isFullRange, turns)
        }
    }
    /// The planes have to stay until `release` is called. Use it, and let go of
    /// it, only on the main thread.
    public init?(_ p: Planes, release: @escaping () -> Void) {
        var c = mg_frame_planes()
        guard (2...3).contains(p.planes.count) else { release(); return nil }
        (c.planes.0, c.planes.1, c.planes.2) = (p.planes[0].0, p.planes[1].0, p.planes.count > 2 ? p.planes[2].0 : nil)
        (c.strides.0, c.strides.1, c.strides.2) = (p.planes[0].stride, p.planes[1].stride, p.planes.count > 2 ? p.planes[2].stride : 0)
        (c.width, c.height, c.down_x, c.down_y) = (Int32(p.width), Int32(p.height), Int32(p.downX), Int32(p.downY))
        (c.matrix, c.is_full_range, c.turns) = (Int32(p.matrix), p.isFullRange, Int32(p.turns))
        let owner = Unmanaged.passRetained(Owner(release)).toOpaque()
        guard let handle = mg_frame_create(&c, { let o = Unmanaged<Owner>.fromOpaque($0!).takeRetainedValue(); o.release() }, owner) else {
            Unmanaged<Owner>.fromOpaque(owner).release(); release(); return nil
        }
        self.handle = handle
    }
    /// Its colours as BGRA, not turned.
    public func read(into pixels: UnsafeMutablePointer<UInt32>) { mg_frame_read(handle, pixels) }
    deinit { mg_frame_destroy(handle) }
}

extension Canvas {
    public func draw(_ picture: FilmPicture, in rect: Rect, radius: Double = 0) { mg_canvas_draw_frame(handle, picture.handle, rect.c, Float(radius)) }
    /// Glass over what was drawn here so far.
    public func blur(_ rect: Rect, radius: Double = 0, by amount: Double) { mg_canvas_blur(handle, rect.c, Float(radius), Float(amount)) }
}

/// An outline given as SVG path data.
public final class Shape {
    let handle: OpaquePointer
    public init(_ path: String) {
        guard let handle = path.withCString({ mg_path_create($0) }) else { preconditionFailure("not a path: \(path)") }
        self.handle = handle
    }
    deinit { mg_path_destroy(handle) }
}
