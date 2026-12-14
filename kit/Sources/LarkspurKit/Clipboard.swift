import CWayland
import Foundation

/// Text and files, copied and pasted with every other app. Transfers never block the app.
public final class Clipboard {
    public static let shared = Clipboard()
    private static let types = ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING"]
    private static let limit = 256 << 20

    private(set) var device: OpaquePointer?
    /// What this app copied, until another one copies something.
    private var source: DataSource?
    /// A type that only the last thing we copied has, to know it when the
    /// server tells what there is.
    private var mark = "", copies = 0
    private var ownText: String?, ownPicture: Data?
    private var ownFiles: (paths: [String], isCut: Bool)?
    private var offerTypes: [OpaquePointer: Set<String>] = [:]
    private var offer: OpaquePointer?

    private init() {}

    func connect(manager: OpaquePointer, seat: OpaquePointer) {
        device = wl_data_device_manager_get_data_device(manager, seat)
        wl_data_device_add_listener(device, Self.deviceListener, nil)
    }

    public func copy(_ text: String) {
        offer(Self.types.map { ($0, Data(text.utf8)) })
        ownText = text
    }
    /// For another app or a folder of ours. With `isCut` they move there once
    /// they are pasted; until then nothing happens to them.
    public func copy(files: [String], isCut: Bool = false) {
        guard !files.isEmpty else { return }
        offer(FileList.content(files, isCut: isCut))
        ownText = files.joined(separator: "\n")
        ownFiles = (files, isCut)
    }
    /// A picture as a PNG file, which every app understands.
    public func copy(png: Data) { offer([("image/png", png)]); ownPicture = png }
    /// Whether there is a picture to paste.
    public var hasPicture: Bool {
        if source != nil { return ownPicture != nil }
        return offer.flatMap { offerTypes[$0] }.map { !$0.isDisjoint(with: Self.pictures) } ?? false
    }
    private static let pictures = ["image/png", "image/jpeg", "image/webp", "image/bmp", "image/tiff"]
    /// Calls back with a file's worth of data, or nil when there is none.
    public func readPicture(_ completion: @escaping (Data?) -> Void) {
        if source != nil { return completion(ownPicture) }
        guard let offer, let type = Self.pictures.first(where: { offerTypes[offer]?.contains($0) == true }) else { return completion(nil) }
        Self.receiveData(offer, type) { completion($0?.isEmpty == false ? $0 : nil) }
    }
    private func offer(_ content: [(type: String, data: Data)]) {
        guard let device else { return }
        copies += 1
        mark = "application/x-larkspur-copy;id=\(getpid())-\(copies)"
        let new = DataSource(content + [(mark, Data())])
        (ownText, ownFiles, ownPicture) = (nil, nil, nil)
        new.ended = { [unowned self, unowned new] _ in
            guard source === new else { return }
            (source, ownText, ownFiles, ownPicture) = (nil, nil, nil, nil)
        }
        // The old one ends when the server reports it cancelled.
        source = new
        wl_data_device_set_selection(device, new.handle, Application.shared.lastSerial)
    }

    // MARK: Anything else, for web pages

    /// Copies the same thing in several forms.
    @_spi(Shell) public func copy(_ content: [(type: String, data: Data)]) {
        let text = content.first { $0.type.hasPrefix("text/plain") }?.data
        offer(content.filter { !Self.types.contains($0.type) } + (text.map { t in Self.types.map { ($0, t) } } ?? []))
        ownText = text.map { String(decoding: $0, as: UTF8.self) }
        ownPicture = content.first { $0.type == "image/png" }?.data
    }
    /// The forms of what can be pasted.
    @_spi(Shell) public var contentTypes: [String] {
        if let source { return source.content.keys.filter { $0 != mark }.sorted() }
        return offer.flatMap { offerTypes[$0] }?.sorted() ?? []
    }
    /// Something else is there to be pasted.
    @_spi(Shell) public var onChange: () -> Void = {}
    /// Whether this app copied it.
    @_spi(Shell) public var isOwn: Bool { source != nil }
    /// Waits for it, but not for long. Better is one of the others, which don't wait.
    @_spi(Shell) public func wait(for type: String, within seconds: Double = 1) -> Data? {
        if let source { return source.content[type] }
        var pipe: [Int32] = [0, 0]
        guard let offer, offerTypes[offer]?.contains(type) == true, cwl_pipe(&pipe) == 0 else { return nil }
        wl_data_offer_receive(offer, type, pipe[1])
        wl_display_flush(Application.shared.display)
        close(pipe[1])
        defer { close(pipe[0]) }
        var data = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        let end = EventLoop.now + seconds
        while data.count <= Self.limit {
            var file = pollfd(fd: pipe[0], events: Int16(POLLIN), revents: 0)
            let left = Int32(((end - EventLoop.now) * 1000).rounded(.up))
            guard left > 0, poll(&file, 1, left) > 0 else { return nil }
            let n = read(pipe[0], &chunk, chunk.count)
            if n == 0 { return data }
            if n > 0 { data.append(contentsOf: chunk[..<n]) } else if errno != EINTR, errno != EAGAIN { return nil }
        }
        return nil
    }

    /// Whether there is something to paste as text.
    public var hasText: Bool {
        if source != nil { return ownText != nil }
        guard let offer, let types = offerTypes[offer] else { return false }
        return !types.isDisjoint(with: Self.types)
    }

    /// Whether there are files to paste.
    public var hasFiles: Bool {
        if source != nil { return ownFiles != nil }
        return offer.flatMap { offerTypes[$0] }?.contains(FileList.type) ?? false
    }
    /// Calls back with nil when there are none. If they were cut, move them.
    public func readFiles(_ completion: @escaping ((paths: [String], isCut: Bool)?) -> Void) {
        if source != nil { return completion(ownFiles) }
        guard let offer, let types = offerTypes[offer], types.contains(FileList.type) else { return completion(nil) }
        func finish(_ isCut: Bool) {
            guard self.offer == offer else { return completion(nil) }
            Self.receive(offer, FileList.type) { text in
                let files = text.map(FileList.paths) ?? []
                completion(files.isEmpty ? nil : (files, isCut))
            }
        }
        if types.contains(FileList.gnome) { Self.receive(offer, FileList.gnome) { finish($0?.hasPrefix("cut") == true) } }
        else if types.contains(FileList.kde) { Self.receive(offer, FileList.kde) { finish($0?.hasPrefix("1") == true) } }
        else { finish(false) }
    }
    /// After files that were cut have been moved, they cannot be pasted again.
    public func clear() {
        guard source != nil, let device else { return }
        wl_data_device_set_selection(device, nil, Application.shared.lastSerial)
    }

    private(set) var drop: DropSession?

    /// Calls back with nil when the clipboard holds no text.
    public func readText(_ completion: @escaping (String?) -> Void) {
        if source != nil { return completion(ownText) }
        guard let offer, let type = Self.types.first(where: { offerTypes[offer]?.contains($0) == true }) else {
            return completion(nil)
        }
        Self.receive(offer, type, completion)
    }

    /// Asks another app for what it offers.
    static func receive(_ offer: OpaquePointer, _ type: String, _ completion: @escaping (String?) -> Void) {
        receiveData(offer, type) { completion($0.map { String(decoding: $0, as: UTF8.self) }) }
    }
    private static func receiveData(_ offer: OpaquePointer, _ type: String, _ completion: @escaping (Data?) -> Void) {
        var pipe: [Int32] = [0, 0]
        guard cwl_pipe(&pipe) == 0 else { return completion(nil) }
        wl_data_offer_receive(offer, type, pipe[1])
        wl_display_flush(Application.shared.display)
        close(pipe[1])

        let loop = Application.shared.loop, fd = pipe[0]
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var data = Data()
        var timeout: EventLoop.Timer?
        let finish = { (data: Data?) in
            timeout?.cancel()
            loop.stopReading(fd)
            close(fd)
            completion(data)
        }
        // The other app may hang; give up rather than wait for ever.
        timeout = loop.schedule(after: 5) { finish(nil) }
        loop.whenReadable(fd) {
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(fd, &chunk, chunk.count)
                if n > 0 {
                    data.append(contentsOf: chunk[..<n])
                    if data.count > Self.limit { return finish(nil) }
                } else if n == 0 {
                    return finish(data)
                } else if errno == EAGAIN {
                    return
                } else if errno != EINTR {
                    return finish(nil)
                }
            }
        }
    }

    private static let deviceListener = Listeners.make({
        var l = wl_data_device_listener()
        l.data_offer = { _, _, offer in
            shared.offerTypes[offer!] = []
            wl_data_offer_add_listener(offer, offerListener, nil)
        }
        l.selection = { _, _, offer in
            if let old = shared.offer, old != offer {
                shared.offerTypes[old] = nil
                wl_data_offer_destroy(old)
            }
            shared.offer = offer
            // The server may have refused what we copied, as it does for apps
            // without the keyboard. Then that is not what there is to paste.
            if shared.source != nil, offer.flatMap({ shared.offerTypes[$0] })?.contains(shared.mark) != true {
                (shared.source, shared.ownText, shared.ownFiles, shared.ownPicture) = (nil, nil, nil, nil)
            }
            shared.onChange()
        }
        l.enter = { _, _, serial, surface, x, y, offer in
            guard let offer, let types = shared.offerTypes.removeValue(forKey: offer) else { return }
            guard let host = Application.shared.host(of: surface) else { return wl_data_offer_destroy(offer) }
            shared.drop = DropSession(offer, types: types, host: host, at: Point(wl_fixed_to_double(x), wl_fixed_to_double(y)), serial: serial)
        }
        l.leave = { _, _ in
            // Also comes after a drop, whose offer is still being read.
            if let drop = shared.drop, !drop.isDropped { drop.leave() }
            shared.drop = nil
        }
        l.motion = { _, _, _, x, y in shared.drop?.move(to: Point(wl_fixed_to_double(x), wl_fixed_to_double(y))) }
        l.drop = { _, _ in shared.drop?.finish() }
        return l
    }())

    private static let offerListener = Listeners.make({
        var l = wl_data_offer_listener()
        l.offer = { _, offer, type in shared.offerTypes[offer!]?.insert(String(cString: type!)) }
        l.source_actions = { _, _, _ in }
        l.action = { _, offer, action in if let drop = shared.drop, drop.offer == offer { drop.chosen = Drop.Operation(wayland: action) } }
        return l
    }())
}
