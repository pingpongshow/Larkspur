import CFiles
import CWayland
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the window server tells this program, and no other: what the user asks
/// for, and what can be seen.
final class Connection {
    enum Kind: UInt32 { case screen, area, panel, share }
    struct Window: Equatable { var number: Int, screen: String, title: String, frame: Rect }

    /// The user wants a picture.
    var onAsk: (Kind, _ toClipboard: Bool) -> Void = { _, _ in }
    /// The film is to end.
    var onStop: () -> Void = {}
    /// Pixels in a point, by the name of the screen.
    private(set) var scales: [String: Double] = [:]
    private var object: OpaquePointer?, copier: OpaquePointer?
    private var listed: [Window] = [], onWindows: [([Window]) -> Void] = []

    /// Returns whether this program was started by the window server for this.
    func connect() -> Bool {
        Application.shared.forEachGlobal { [unowned self] registry, name, interface in
            if interface == "zwlr_screencopy_manager_v1", copier == nil { copier = OpaquePointer(wl_registry_bind(registry, name, cwl_zwlr_screencopy_manager_v1(), 3)) }
            guard interface == "larkspur_capture_v1", object == nil else { return }
            object = OpaquePointer(wl_registry_bind(registry, name, cwl_larkspur_capture_v1(), 1))
            larkspur_capture_v1_add_listener(object, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        }
        return object != nil && copier != nil
    }

    /// The windows that can be seen, the one in front first.
    func listWindows(_ then: @escaping ([Window]) -> Void) {
        onWindows.append(then)
        larkspur_capture_v1_list_windows(object)
    }
    func setRecording(_ isOn: Bool) { larkspur_capture_v1_set_recording(object, isOn ? 1 : 0) }
    /// The window server keeps it, as this program soon ends.
    func putOnClipboard(_ png: Data) {
        let file = cf_memory_file()
        guard file >= 0 else { return }
        defer { close(file) }
        FileHandle(fileDescriptor: file, closeOnDealloc: false).write(png)
        lseek(file, 0, SEEK_SET)
        larkspur_capture_v1_put_on_clipboard(object, file)
        wl_display_flush(Application.shared.display)
    }

    /// What a screen shows now, or once it has changed. `area` is in points.
    func take(_ screen: Screen, area: Rect? = nil, pointer: Bool, onChange: Bool = false, reusing old: Pixels? = nil, _ then: @escaping (Pixels?) -> Void) {
        Picture(then, old, onChange).start(copier, screen, area, pointer)
    }
    /// A window alone.
    func take(_ window: Window, shadow: Bool, _ then: @escaping (Raster?, _ scale: Double) -> Void) {
        WindowPicture(then).start(object, UInt32(window.number), shadow)
    }

    private static func this(_ data: UnsafeMutableRawPointer?) -> Connection { Unmanaged<Connection>.fromOpaque(data!).takeUnretainedValue() }
    private static let listener = Listeners.make(larkspur_capture_v1_listener(
        screen: { data, _, name, scale in this(data).scales[String(cString: name!)] = wl_fixed_to_double(scale) },
        asked: { data, _, kind, toClipboard in this(data).onAsk(Kind(rawValue: kind) ?? .panel, toClipboard != 0) },
        stop: { data, _ in this(data).onStop() },
        window: { data, _, number, screen, title, x, y, width, height in
            let frame = Rect(wl_fixed_to_double(x), wl_fixed_to_double(y), wl_fixed_to_double(width), wl_fixed_to_double(height))
            this(data).listed.append(Window(number: Int(number), screen: String(cString: screen!), title: String(cString: title!), frame: frame))
        },
        windows_done: { data, _ in
            let me = this(data), all = me.listed
            me.listed = []
            if !me.onWindows.isEmpty { me.onWindows.removeFirst()(all) }
        }))
}

/// Memory that the window server writes pixels into.
final class Pixels {
    let width, height: Int, memory: UnsafeMutableRawPointer
    let buffer: OpaquePointer
    var bytes: Int { width * height * 4 }

    init?(width: Int, height: Int, hasAlpha: Bool) {
        let size = width * height * 4, file = cf_memory_file()
        guard width > 0, height > 0, size <= Int(Int32.max), file >= 0 else { return nil }
        defer { close(file) }
        guard ftruncate(file, off_t(size)) == 0, let memory = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), memory != MAP_FAILED else { return nil }
        let pool = wl_shm_create_pool(Application.shared.shm, file, Int32(size))
        buffer = wl_shm_pool_create_buffer(pool, 0, Int32(width), Int32(height), Int32(width * 4), (hasAlpha ? WL_SHM_FORMAT_ARGB8888 : WL_SHM_FORMAT_XRGB8888).rawValue)
        wl_shm_pool_destroy(pool)
        (self.width, self.height, self.memory) = (width, height, memory)
    }
    deinit {
        wl_buffer_destroy(buffer)
        munmap(memory, bytes)
    }
    /// The same memory as a picture. What has no alpha has anything there.
    func raster(isOpaque: Bool) -> Raster {
        let p = memory.assumingMemoryBound(to: UInt32.self)
        if isOpaque { for i in 0..<width * height { p[i] |= 0xff00_0000 } }
        return Raster(width: width, height: height, pixels: p) { _ = self }
    }
}

/// One picture of a screen on its way here. It keeps itself alive until then.
private final class Picture {
    private let then: (Pixels?) -> Void, onChange: Bool
    private var pixels: Pixels?, frame: OpaquePointer?, size: (Int, Int) = (0, 0)
    init(_ then: @escaping (Pixels?) -> Void, _ old: Pixels?, _ onChange: Bool) { (self.then, pixels, self.onChange) = (then, old, onChange) }

    func start(_ copier: OpaquePointer?, _ screen: Screen, _ area: Rect?, _ pointer: Bool) {
        let cursor: Int32 = pointer ? 1 : 0
        if let area { frame = zwlr_screencopy_manager_v1_capture_output_region(copier, cursor, screen.output, Int32(area.x), Int32(area.y), Int32(area.width), Int32(area.height)) }
        else { frame = zwlr_screencopy_manager_v1_capture_output(copier, cursor, screen.output) }
        zwlr_screencopy_frame_v1_add_listener(frame, Self.listener, Unmanaged.passRetained(self).toOpaque())
    }
    private func copy() {
        if pixels.map({ ($0.width, $0.height) != size }) ?? true { pixels = Pixels(width: size.0, height: size.1, hasAlpha: false) }
        guard let pixels else { return end(nil) }
        if onChange { zwlr_screencopy_frame_v1_copy_with_damage(frame, pixels.buffer) } else { zwlr_screencopy_frame_v1_copy(frame, pixels.buffer) }
    }
    private func end(_ result: Pixels?) {
        zwlr_screencopy_frame_v1_destroy(frame)
        Unmanaged.passUnretained(self).release()
        then(result)
    }
    private static func this(_ data: UnsafeMutableRawPointer?) -> Picture { Unmanaged<Picture>.fromOpaque(data!).takeUnretainedValue() }
    private static let listener = Listeners.make(zwlr_screencopy_frame_v1_listener(
        buffer: { data, _, _, width, height, _ in this(data).size = (Int(width), Int(height)) },
        flags: { _, _, _ in },
        ready: { data, _, _, _, _ in this(data).end(this(data).pixels) },
        failed: { data, _ in this(data).end(nil) },
        damage: { _, _, _, _, _, _ in },
        linux_dmabuf: { _, _, _, _, _ in },
        buffer_done: { data, _ in this(data).copy() }))
}

private final class WindowPicture {
    private let then: (Raster?, Double) -> Void
    private var object: OpaquePointer?, pixels: Pixels?, scale = 1.0
    init(_ then: @escaping (Raster?, Double) -> Void) { self.then = then }

    func start(_ capture: OpaquePointer?, _ number: UInt32, _ shadow: Bool) {
        object = larkspur_capture_v1_take_window(capture, number, shadow ? 1 : 0)
        larkspur_picture_v1_add_listener(object, Self.listener, Unmanaged.passRetained(self).toOpaque())
    }
    private func end(_ result: Raster?) {
        larkspur_picture_v1_destroy(object)
        Unmanaged.passUnretained(self).release()
        then(result, scale)
    }
    private static func this(_ data: UnsafeMutableRawPointer?) -> WindowPicture { Unmanaged<WindowPicture>.fromOpaque(data!).takeUnretainedValue() }
    private static let listener = Listeners.make(larkspur_picture_v1_listener(
        size: { data, _, width, height, scale in
            let me = this(data)
            me.scale = wl_fixed_to_double(scale)
            me.pixels = Pixels(width: Int(width), height: Int(height), hasAlpha: true)
            if let pixels = me.pixels { larkspur_picture_v1_copy(me.object, pixels.buffer) } else { me.end(nil) }
        },
        ready: { data, _ in this(data).end(this(data).pixels?.raster(isOpaque: false)) },
        failed: { data, _ in this(data).end(nil) }))
}
