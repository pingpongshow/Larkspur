import CGraphics
import CWayland
import Foundation

/// Something offered to other apps: on the clipboard, or under the mouse.
final class DataSource {
    let handle: OpaquePointer
    /// What to send for each type.
    let content: [String: Data]
    var ended: (Drop.Operation) -> Void = { _ in }
    private var action = Drop.Operation.none, wasDropped = false
    /// The server keeps the number, we keep the object until it says `cancelled`
    /// or that a drag is over.
    private static var alive: [OpaquePointer: DataSource] = [:]

    init(_ content: [(type: String, data: Data)]) {
        handle = wl_data_device_manager_create_data_source(Application.shared.dataDevices)
        self.content = Dictionary(content.map { ($0.type, $0.data) }) { first, _ in first }
        for (type, _) in content { wl_data_source_offer(handle, type) }
        wl_data_source_add_listener(handle, Self.listener, nil)
        Self.alive[handle] = self
    }

    private func end(_ operation: Drop.Operation) {
        guard Self.alive.removeValue(forKey: handle) != nil else { return }
        wl_data_source_destroy(handle)
        ended(operation)
    }

    private static let listener = Listeners.make({
        var l = wl_data_source_listener()
        l.target = { _, _, _ in }
        l.send = { _, source, type, fd in
            guard let bytes = alive[source!]?.content[String(cString: type!)] else { close(fd); return }
            // The reader may be slow, so write from another thread.
            DispatchQueue.global().async {
                var sent = 0
                while sent < bytes.count {
                    let n = bytes[(bytes.startIndex + sent)...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { break }
                    sent += n
                }
                close(fd)
            }
        }
        l.cancelled = { _, source in alive[source!]?.end(.none) }
        l.dnd_drop_performed = { _, source in alive[source!]?.wasDropped = true }
        l.dnd_finished = { _, source in if let source = alive[source!] { source.end(source.action) } }
        l.action = { _, source, action in alive[source!]?.action = Drop.Operation(wayland: action) }
        return l
    }())
}

/// Files that the user drags out of one of our windows.
final class FileDrag {
    private static var current: FileDrag?
    static var isActive: Bool { current != nil }
    private let surface: OpaquePointer
    private let viewport: OpaquePointer?
    private let picture: SoftwareSurface

    static func begin(_ files: [String], from host: SurfaceHost, size: Size, grab: Point, draw: (Canvas) -> Void, ended: @escaping (Drop.Operation) -> Void) {
        let app = Application.shared
        guard let device = Clipboard.shared.device, !files.isEmpty else { return ended(.none) }
        let source = DataSource(FileList.content(files, isCut: false))
        wl_data_source_set_actions(source.handle, Drop.Operation.copy.wayland | Drop.Operation.move.wayland)
        let drag = FileDrag(app)
        source.ended = { operation in
            if current === drag { current = nil }
            ended(operation)
        }
        current = drag
        wl_data_device_start_drag(device, source.handle, host.surface, drag.surface, app.pressSerial)
        drag.draw(size, scale: host.scale, grab: grab, draw)
    }

    private init(_ app: Application) {
        let new: OpaquePointer = wl_compositor_create_surface(app.compositor)
        surface = new
        viewport = app.viewporter.flatMap { wp_viewporter_get_viewport($0, new) }
        picture = SoftwareSurface(surface: surface)
    }
    deinit {
        if let viewport { wp_viewport_destroy(viewport) }
        wl_surface_destroy(surface)
    }

    /// The point `grab` of the picture stays under the pointer.
    private func draw(_ size: Size, scale: Double, grab: Point, _ draw: (Canvas) -> Void) {
        let size = Size(size.width.rounded(.up), size.height.rounded(.up)), scale = viewport == nil ? 1 : scale
        let (width, height) = (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
        guard width > 0, height > 0, let (canvas, _) = picture.begin(width: width, height: height) else { return }
        mg_canvas_clear(canvas.handle, mg_color())
        mg_canvas_scale(canvas.handle, Float(Double(width) / size.width), Float(Double(height) / size.height))
        draw(canvas)
        if let viewport { wp_viewport_set_destination(viewport, Int32(size.width), Int32(size.height)) }
        // Nothing around it should react to the mouse in its place.
        if let empty = wl_compositor_create_region(Application.shared.compositor) {
            wl_surface_set_input_region(surface, empty)
            wl_region_destroy(empty)
        }
        _ = picture.end(damage: mg_irect(x: 0, y: 0, width: Int32(width), height: Int32(height)),
                        offset: (-Int32(grab.x.rounded()), -Int32(grab.y.rounded())))
    }
}

/// How lists of files are passed between apps on Linux.
enum FileList {
    static let type = "text/uri-list"
    /// GNOME's file manager and many others say here whether to copy or move.
    static let gnome = "x-special/gnome-copied-files"
    static let kde = "application/x-kde-cutselection"

    static func content(_ files: [String], isCut: Bool) -> [(type: String, data: Data)] {
        let urls = files.map { URL(fileURLWithPath: $0).absoluteString }
        let names = Data(files.joined(separator: "\n").utf8)
        return [(type, Data(urls.map { $0 + "\r\n" }.joined().utf8)),
                (gnome, Data(([isCut ? "cut" : "copy"] + urls).joined(separator: "\n").utf8)),
                (kde, Data((isCut ? "1" : "0").utf8)),
                ("text/plain;charset=utf-8", names), ("text/plain", names), ("UTF8_STRING", names)]
    }
    /// The local files in a list of addresses.
    static func paths(_ list: String) -> [String] {
        list.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#"), let url = URL(string: line.trimmingCharacters(in: .whitespaces)), url.isFileURL else { return nil }
            return url.path
        }
    }
}

extension View {
    /// Lets the user drag files to any app. Call it from `mouseDragged` once the
    /// mouse has moved a little; the view gets no more events of this press.
    /// The picture is drawn at once, and its point `grab` stays under the mouse.
    /// `ended` says what was done with the files: whoever takes them moves them.
    public func beginDrag(files: [String], size: Size, grab: Point, ended: @escaping (Drop.Operation) -> Void = { _ in }, draw: (Canvas) -> Void) {
        guard let host else { return ended(.none) }
        FileDrag.begin(files, from: host, size: size, grab: grab, draw: draw, ended: ended)
    }
}
