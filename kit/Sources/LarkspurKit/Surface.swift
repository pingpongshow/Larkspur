import CGraphics
import CWayland
import Foundation

/// Where a window's pixels go: GPU buffers, or shared memory without a GPU.
/// Sizes are in pixels.
protocol DrawingSurface: AnyObject {
    /// Nil means no buffer is free yet, or the GPU was lost.
    func begin(width: Int, height: Int) -> (canvas: Canvas, age: Int)?
    /// Sends the frame with everything that was requested on the surface.
    func end(damage: mg_irect) -> Bool
    var isLost: Bool { get }
}

final class GPUSurface: DrawingSurface {
    private let window: OpaquePointer
    private(set) var isLost = false

    init?(gpu: OpaquePointer, surface: OpaquePointer, width: Int, height: Int) {
        guard let w = mg_window_create(gpu, UnsafeMutableRawPointer(surface), Int32(width), Int32(height)) else { return nil }
        window = w
    }
    deinit { mg_window_destroy(window) }

    func begin(width: Int, height: Int) -> (canvas: Canvas, age: Int)? {
        mg_window_resize(window, Int32(width), Int32(height))
        var age: Int32 = 0
        guard let canvas = mg_window_begin(window, &age) else { isLost = true; return nil }
        return (Canvas(canvas), Int(age))
    }
    func end(damage: mg_irect) -> Bool {
        var damage = damage
        if !mg_window_end(window, &damage, 1) { isLost = true }
        return !isLost
    }
}

final class SoftwareSurface: DrawingSurface {
    private let surface: OpaquePointer
    private var buffers: [Buffer] = []
    private var current: (buffer: Buffer, canvas: OpaquePointer)?
    private var frame = 0
    let isLost = false

    init(surface: OpaquePointer) { self.surface = surface }

    func begin(width: Int, height: Int) -> (canvas: Canvas, age: Int)? {
        buffers.removeAll { !$0.isBusy && ($0.width != width || $0.height != height) }
        let buffer: Buffer
        if let free = buffers.filter({ !$0.isBusy && $0.width == width && $0.height == height }).max(by: { $0.frame < $1.frame }) {
            buffer = free
        } else {
            guard buffers.count < 4 else { return nil }
            guard let new = Buffer(width: width, height: height) else {
                fatalError("Out of shared memory for a \(width)x\(height) window")
            }
            buffers.append(new)
            buffer = new
        }
        guard let canvas = mg_canvas_create_raster(buffer.pixels, Int32(width), Int32(height), width * 4) else { return nil }
        current = (buffer, canvas)
        return (Canvas(canvas), buffer.frame == 0 ? 0 : frame + 1 - buffer.frame)
    }

    func end(damage: mg_irect) -> Bool { end(damage: damage, offset: (0, 0)) }
    /// `offset` moves the surface, as for the picture of a drag.
    func end(damage: mg_irect, offset: (x: Int32, y: Int32)) -> Bool {
        guard let (buffer, canvas) = current else { return false }
        mg_canvas_destroy(canvas)
        current = nil
        frame += 1
        buffer.frame = frame
        buffer.isBusy = true
        wl_surface_attach(surface, buffer.handle, offset.x, offset.y)
        wl_surface_damage_buffer(surface, damage.x, damage.y, damage.width, damage.height)
        wl_surface_commit(surface)
        return true
    }
}

/// Pixels shared with the server, which reads them until it says `release`.
private final class Buffer {
    let width, height: Int
    let handle: OpaquePointer
    let pixels: UnsafeMutableRawPointer
    var isBusy = false
    var frame = 0

    init?(width: Int, height: Int) {
        let length = width * height * 4
        let fd = cwl_shared_memory(length)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let map = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), map != MAP_FAILED else { return nil }
        let pool = wl_shm_create_pool(Application.shared.shm, fd, Int32(length))
        defer { wl_shm_pool_destroy(pool) }
        handle = wl_shm_pool_create_buffer(
            pool, 0, Int32(width), Int32(height), Int32(width * 4), WL_SHM_FORMAT_ARGB8888.rawValue)
        pixels = map
        self.width = width
        self.height = height
        wl_buffer_add_listener(handle, Self.listener, Unmanaged.passUnretained(self).toOpaque())
    }
    deinit {
        wl_buffer_destroy(handle)
        munmap(pixels, width * height * 4)
    }
    private static let listener = Listeners.make(wl_buffer_listener(
        release: { data, _ in Unmanaged<Buffer>.fromOpaque(data!).takeUnretainedValue().isBusy = false }))
}
