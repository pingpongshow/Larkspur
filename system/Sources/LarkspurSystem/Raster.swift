import CFiles
import Foundation
@_spi(Shell) import LarkspurKit

/// The pixels of a picture of any size, as premultiplied BGRA. They never change.
public final class Raster: @unchecked Sendable {
    public let width, height: Int
    public let pixels: UnsafePointer<UInt32>
    private let release: () -> Void
    public var bytes: Int { width * height * 4 }

    public init(width: Int, height: Int, pixels: UnsafePointer<UInt32>, release: @escaping () -> Void) {
        (self.width, self.height, self.pixels, self.release) = (width, height, pixels, release)
    }
    deinit { release() }

    /// A new one whose pixels `fill` writes, several rows at a time on every core.
    public convenience init(width: Int, height: Int, _ fill: (_ rows: Range<Int>, _ out: UnsafeMutablePointer<UInt32>) -> Void) {
        let memory = UnsafeMutablePointer<UInt32>.allocate(capacity: max(1, width * height))
        let band = 64, bands = (height + band - 1) / band
        if width * height < 250_000 { fill(0..<height, memory) }
        else { DispatchQueue.concurrentPerform(iterations: bands) { fill($0 * band..<min(height, ($0 + 1) * band), memory) } }
        self.init(width: width, height: height, pixels: memory) { memory.deallocate() }
    }
    /// What is drawn on an area of this size.
    public convenience init?(width: Int, height: Int, scale: Double = 1, drawing: (Canvas) -> Void) {
        guard width > 0, height > 0, let drawn = Image.render(width: width, height: height, scale: scale, drawing) else { return nil }
        let memory = UnsafeMutablePointer<UInt32>.allocate(capacity: drawn.count)
        drawn.withUnsafeBufferPointer { memory.initialize(from: $0.baseAddress!, count: $0.count) }
        self.init(width: width, height: height, pixels: memory) { memory.deallocate() }
    }

    /// For drawing. Large ones are better drawn in parts.
    public var image: Image? { Image(pixels: UnsafeRawBufferPointer(start: pixels, count: bytes), width: width, height: height) }
    public func image(x: Int, y: Int, width w: Int, height h: Int) -> Image? { cropped(x: x, y: y, width: w, height: h)?.image }
    public var isOpaque: Bool { !UnsafeBufferPointer(start: pixels, count: width * height).contains { $0 >> 24 != 255 } }

    /// The part of this area that is in the picture.
    public func cropped(x: Int, y: Int, width w: Int, height h: Int) -> Raster? {
        let left = max(0, x), top = max(0, y), w = min(width, x + w) - left, h = min(height, y + h) - top
        guard w > 0, h > 0 else { return nil }
        let (from, stride) = (pixels, width)
        return Raster(width: w, height: h) { rows, out in
            for row in rows { (out + row * w).update(from: from + (top + row) * stride + left, count: w) }
        }
    }
    /// Half as wide and high. Each pixel is the middle of four.
    public var halved: Raster {
        let w = max(1, width / 2), h = max(1, height / 2), (from, stride) = (pixels, width), (dx, dy) = (width > 1 ? 1 : 0, height > 1 ? width : 0)
        return Raster(width: w, height: h) { rows, out in
            for row in rows {
                var p = from + row * 2 * stride, o = out + row * w
                for _ in 0..<w {
                    let (a, b, c, d) = (p[0], p[dx], p[dy], p[dx + dy])
                    // Two of the four parts of a pixel at a time, with room between them.
                    let even = (a & 0xff00ff) + (b & 0xff00ff) + (c & 0xff00ff) + (d & 0xff00ff) + 0x20002
                    let odd = (a >> 8 & 0xff00ff) + (b >> 8 & 0xff00ff) + (c >> 8 & 0xff00ff) + (d >> 8 & 0xff00ff) + 0x20002
                    o.pointee = even >> 2 & 0xff00ff | (odd >> 2 & 0xff00ff) << 8
                    p += 2
                    o += 1
                }
            }
        }
    }
    public func scaled(to w: Int, _ h: Int) -> Raster? {
        // By halves first, as one step over many pixels would leave some out.
        var from = self
        while from.width >= w * 2, from.height >= h * 2 { from = from.halved }
        guard let image = from.image else { return nil }
        return Raster(width: w, height: h) { $0.draw(image, in: Rect(0, 0, Double(w), Double(h))) }
    }
    public func turned(_ o: Orientation) -> Raster {
        if o == .upright { return self }
        let (w, h, from) = (width, height, pixels), isAcross = o.quarters % 2 == 1, newWidth = isAcross ? h : w
        func place(_ x: Int, _ y: Int) -> Int {
            let (sx, sy) = switch o.quarters { case 0: (x, y); case 1: (y, h - 1 - x); case 2: (w - 1 - x, h - 1 - y); default: (w - 1 - y, x) }
            return sy * w + (o.isFlipped ? w - 1 - sx : sx)
        }
        let start = place(0, 0), across = place(1, 0) - start, down = place(0, 1) - start
        return Raster(width: newWidth, height: isAcross ? w : h) { rows, out in
            // In small squares, so that what is read lies near by.
            for left in stride(from: 0, to: newWidth, by: 64) {
                for y in rows {
                    var p = start + y * down + left * across
                    for x in left..<min(newWidth, left + 64) { out[y * newWidth + x] = from[p]; p += across }
                }
            }
        }
    }
    public func write(to path: String, as format: Image.Format, quality: Double = 92) -> Bool { Image.write(pixels, width: width, height: height, to: path, as: format, quality: quality) }
    /// A PNG file in memory.
    public var png: Data? {
        let path = NSTemporaryDirectory() + "larkspur-\(getpid())-\(UInt32.random(in: 0 ... .max)).png"
        defer { unlink(path) }
        return write(to: path, as: .png) ? FileManager.default.contents(atPath: path) : nil
    }
}

/// How a picture is turned: first mirrored from left to right or not, and then
/// turned to the right by quarters.
public struct Orientation: Equatable, Sendable {
    public var quarters: Int, isFlipped: Bool
    public init(_ quarters: Int, flipped: Bool = false) { (self.quarters, isFlipped) = (((quarters % 4) + 4) % 4, flipped) }
    public static let upright = Orientation(0), right = Orientation(1), left = Orientation(3), mirrored = Orientation(0, flipped: true), upsideDown = Orientation(2, flipped: true)
    /// This and then another one.
    public func then(_ o: Orientation) -> Orientation { Orientation(o.quarters + (o.isFlipped ? -quarters : quarters), flipped: isFlipped != o.isFlipped) }
    public var inverse: Orientation { isFlipped ? self : Orientation(-quarters) }

    /// The numbers that cameras write into their files.
    private static let codes: [Int: Orientation] = [1: upright, 2: mirrored, 3: Orientation(2), 4: upsideDown, 5: Orientation(3, flipped: true), 6: right, 7: Orientation(1, flipped: true), 8: left]
    public init?(code: Int) { guard let known = Self.codes[code] else { return nil }; self = known }
    public var code: Int { Self.codes.first { $0.value == self }!.key }
}

/// Reads pictures of every format. Each is read by a program that can do nothing
/// else, as a damaged one could otherwise do harm.
public enum PictureFile {
    public struct Found {
        /// One, or more if it moves.
        public var frames: [Raster], milliseconds: [Int]
        /// The size in the file. A drawing can be shown at any size.
        public var width, height: Int, isDrawing: Bool
    }
    public enum Failure: Error { case unreadable, unknown }
    public static let endings: Set = ["png", "jpg", "jpeg", "jpe", "webp", "svg", "svgz", "gif", "bmp", "tif", "tiff", "ico", "xpm", "xbm", "pnm", "ppm", "pgm", "pbm", "tga", "heic", "heif", "avif", "jxl", "icns"]

    /// Programs of ours that apps start, which lie beside them.
    public static func tool(_ name: String) -> String {
        let beside = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent().path + "/" + name
        return access(beside, X_OK) == 0 ? beside : "/opt/larkspur/bin/" + name
    }

    /// One that is in memory, such as out of a book or a message.
    public static func read(_ data: Data, fitting width: Int = 32767, _ height: Int = 32767) -> Result<Found, Failure> {
        let file = cf_memory_file()
        guard file >= 0 else { return .failure(.unreadable) }
        defer { close(file) }
        guard (try? FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)) != nil else { return .failure(.unreadable) }
        return read("/proc/\(getpid())/fd/\(file)", fitting: width, height)
    }
    /// Waits for the result; not for the main thread. Made smaller to fit into
    /// `size`, if that is needed.
    public static func read(_ path: String, fitting width: Int = 32767, _ height: Int = 32767) -> Result<Found, Failure> {
        let file = cf_memory_file()
        guard file >= 0 else { return .failure(.unreadable) }
        defer { close(file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool("larkspur-picture"))
        process.arguments = [path, String(width), String(height)]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle(fileDescriptor: file, closeOnDealloc: false), FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return .failure(.unreadable) }
        process.waitUntilExit()
        var info = stat()
        guard fstat(file, &info) == 0, info.st_size > 0, let memory = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, file, 0), memory != MAP_FAILED else { return .failure(.unknown) }
        let size = Int(info.st_size), shared = Mapping(memory, size)
        let bytes = UnsafeRawBufferPointer(start: memory, count: size)
        guard let end = bytes.prefix(16384).firstIndex(of: 10) else { return .failure(.unknown) }
        let words = String(decoding: bytes[..<end], as: UTF8.self).split(separator: " ").map(String.init)
        guard words.count >= 7, words[0] == "ok", let w = Int(words[1]), let h = Int(words[2]), let fullWidth = Int(words[3]), let fullHeight = Int(words[4]), let count = Int(words[6]) else {
            return .failure(words == ["error", "unreadable"] ? .unreadable : .unknown)
        }
        let start = end + 1, each = w * h * 4
        guard w > 0, h > 0, count > 0, start % 4 == 0, size >= start + each * count else { return .failure(.unknown) }
        let frames = (0..<count).map { i in Raster(width: w, height: h, pixels: (memory + start + i * each).assumingMemoryBound(to: UInt32.self)) { _ = shared } }
        return .success(Found(frames: frames, milliseconds: words.dropFirst(7).map { Int($0) ?? 100 }, width: fullWidth, height: fullHeight, isDrawing: words[5] == "drawing"))
    }
    /// The first picture, of a file that came from somewhere else. Not for the main thread.
    public static func image(_ path: String, fitting width: Int, _ height: Int) -> Image? { (try? read(path, fitting: width, height).get())?.frames.first?.image }
    private final class Mapping {
        let memory: UnsafeMutableRawPointer, size: Int
        init(_ memory: UnsafeMutableRawPointer, _ size: Int) { (self.memory, self.size) = (memory, size) }
        deinit { munmap(memory, size) }
    }
}
