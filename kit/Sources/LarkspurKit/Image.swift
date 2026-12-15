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

    /// The same for a file that is in memory.
    public convenience init?(data: Data, fitting width: Int, _ height: Int) {
        let handle = data.withUnsafeBytes { mg_image_read($0.baseAddress, $0.count, Int32(width), Int32(height)) }
        self.init(handle)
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
    private final class Owner {
        let release: () -> Void, load: (() -> Planes?)?
        init(_ release: @escaping () -> Void, _ load: (() -> Planes?)?) { (self.release, self.load) = (release, load) }
    }
    /// A plane that lies on the graphics chip already, as the kernel hands it around.
    public struct Shared {
        public var file: Int32, format: UInt32, offset: UInt32, pitch: UInt32, modifier: UInt64
        public init(file: Int32, format: UInt32, offset: UInt32, pitch: UInt32, modifier: UInt64) { (self.file, self.format, self.offset, self.pitch, self.modifier) = (file, format, offset, pitch, modifier) }
    }
    /// Whether those can be drawn from there. Not any more once it did not work.
    public static var canBeShared: Bool { mg_frames_can_be_shared() }

    public struct Planes {
        public var planes: [(UnsafePointer<UInt8>, stride: Int)]
        public var width, height, downX, downY, matrix: Int
        public var isFullRange: Bool
        public var turns: Int
        /// Of films in HDR: how light is written, and the brightest in nits (0: not known).
        public var light = Light.standard
        public var peak: Float = 0
        /// The planes hold 16 bits a sample instead of 8.
        public var isDeep = false
        public enum Light: Int32, Sendable { case standard = 0, pq = 1, hlg = 2 }
        public init(_ planes: [(UnsafePointer<UInt8>, stride: Int)], width: Int, height: Int, downX: Int, downY: Int, matrix: Int, isFullRange: Bool, turns: Int) {
            (self.planes, self.width, self.height, self.downX, self.downY, self.matrix, self.isFullRange, self.turns) = (planes, width, height, downX, downY, matrix, isFullRange, turns)
        }
    }
    private static func fill(_ c: inout mg_frame_planes, _ p: Planes) {
        (c.planes.0, c.planes.1, c.planes.2) = (p.planes[0].0, p.planes[1].0, p.planes.count > 2 ? p.planes[2].0 : nil)
        (c.strides.0, c.strides.1, c.strides.2) = (p.planes[0].stride, p.planes[1].stride, p.planes.count > 2 ? p.planes[2].stride : 0)
        (c.width, c.height, c.down_x, c.down_y) = (Int32(p.width), Int32(p.height), Int32(p.downX), Int32(p.downY))
        (c.matrix, c.is_full_range, c.turns) = (Int32(p.matrix), p.isFullRange, Int32(p.turns))
        (c.transfer, c.peak, c.is_deep) = (p.light.rawValue, p.peak, p.isDeep)
    }
    /// The planes have to stay until `release` is called. Use it, and let go of
    /// it, only on the main thread. Those that are `shared`, light and colour, are drawn
    /// from where they are; `load` fetches them into memory where that cannot be.
    public init?(_ p: Planes, shared: [Shared] = [], load: (() -> Planes?)? = nil, release: @escaping () -> Void) {
        var c = mg_frame_planes()
        if shared.count == 2, load != nil {
            (c.width, c.height, c.down_x, c.down_y) = (Int32(p.width), Int32(p.height), Int32(p.downX), Int32(p.downY))
            (c.matrix, c.is_full_range, c.turns) = (Int32(p.matrix), p.isFullRange, Int32(p.turns))
            (c.transfer, c.peak) = (p.light.rawValue, p.peak)
            let all = shared.map { mg_shared_plane(fd: $0.file, format: $0.format, offset: $0.offset, pitch: $0.pitch, modifier: $0.modifier) }
            (c.is_shared, c.shared) = (true, (all[0], all[1]))
            c.load = { owner, out in
                guard let planes = Unmanaged<Owner>.fromOpaque(owner!).takeUnretainedValue().load?(), (2...3).contains(planes.planes.count) else { return false }
                FilmPicture.fill(&out!.pointee, planes)
                return true
            }
        } else {
            guard (2...3).contains(p.planes.count) else { release(); return nil }
            Self.fill(&c, p)
        }
        let owner = Unmanaged.passRetained(Owner(release, load)).toOpaque()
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

/// A picture that another program draws on the graphics chip, again and again, such as a web
/// page. It changes there without telling. Only for the main thread.
@_spi(Shell) public final class Sheet {
    fileprivate let handle: OpaquePointer
    public let width, height: Int

    /// `format` as the kernel calls it. The files have to stay open as long as this exists.
    public init?(width: Int, height: Int, format: UInt32, planes: [FilmPicture.Shared]) {
        let all = planes.map { mg_shared_plane(fd: $0.file, format: $0.format, offset: $0.offset, pitch: $0.pitch, modifier: $0.modifier) }
        guard !all.isEmpty, let handle = mg_sheet_create(Int32(width), Int32(height), format, all, Int32(all.count)) else { return nil }
        (self.handle, self.width, self.height) = (handle, width, height)
    }
    /// One that gets its pixels from `set`.
    public init?(width: Int, height: Int) {
        guard let handle = mg_sheet_create(Int32(width), Int32(height), 0, nil, 0) else { return nil }
        (self.handle, self.width, self.height) = (handle, width, height)
    }
    deinit { mg_sheet_destroy(handle) }
    /// Copies premultiplied BGRA pixels.
    public func set(_ pixels: UnsafeRawPointer, stride: Int) { mg_sheet_set_pixels(handle, pixels, stride) }

    /// What can be drawn here: the kernel's names for how pixels look and are arranged.
    /// Empty without a graphics chip.
    public static var formats: [(format: UInt32, modifier: UInt64)] {
        guard Application.shared.gpu != nil else { return [] }
        var formats = [UInt32](repeating: 0, count: 256), modifiers = [UInt64](repeating: 0, count: 256)
        let count = Int(mg_sheet_formats(&formats, &modifiers, 256))
        return (0..<count).map { (formats[$0], modifiers[$0]) }
    }
    /// The file of the graphics chip that draws the windows of this app.
    public static var device: String? { Application.shared.gpu == nil ? nil : mg_sheet_device().map { String(cString: $0) } }
}

extension Canvas {
    /// Draws a part of it, given in its pixels. False if that is not possible on this canvas.
    @_spi(Shell) @discardableResult
    public func draw(_ sheet: Sheet, part: Rect? = nil, in rect: Rect, opacity: Double = 1) -> Bool {
        let part = part ?? Rect(0, 0, Double(sheet.width), Double(sheet.height))
        return mg_canvas_draw_sheet(handle, sheet.handle, part.c, rect.c, Float(opacity))
    }
}
