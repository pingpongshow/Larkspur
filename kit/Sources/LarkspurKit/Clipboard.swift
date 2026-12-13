import CWayland
import Foundation

/// Plain text copy and paste with every other app. Transfers never block the app.
public final class Clipboard {
    public static let shared = Clipboard()
    private static let types = ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING"]
    private static let limit = 64 << 20

    private var manager: OpaquePointer?
    private var device: OpaquePointer?
    private var source: OpaquePointer?
    private var ownText: String?
    private var offerTypes: [OpaquePointer: Set<String>] = [:]
    private var offer: OpaquePointer?

    private init() {}

    func connect(manager: OpaquePointer, seat: OpaquePointer) {
        self.manager = manager
        device = wl_data_device_manager_get_data_device(manager, seat)
        wl_data_device_add_listener(device, Self.deviceListener, nil)
    }

    public func copy(_ text: String) {
        guard let manager, let device else { return }
        let source = wl_data_device_manager_create_data_source(manager)
        for type in Self.types { wl_data_source_offer(source, type) }
        wl_data_source_add_listener(source, Self.sourceListener, nil)
        wl_data_device_set_selection(device, source, Application.shared.lastSerial)
        // The old source is destroyed when the server reports it cancelled.
        self.source = source
        ownText = text
    }

    /// Whether there is something to paste as text.
    public var hasText: Bool {
        if source != nil { return ownText != nil }
        guard let offer, let types = offerTypes[offer] else { return false }
        return !types.isDisjoint(with: Self.types)
    }

    private var drop: DropSession?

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
        var pipe: [Int32] = [0, 0]
        guard cwl_pipe(&pipe) == 0 else { return completion(nil) }
        wl_data_offer_receive(offer, type, pipe[1])
        wl_display_flush(Application.shared.display)
        close(pipe[1])

        let loop = Application.shared.loop, fd = pipe[0]
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var data = Data()
        var timeout: EventLoop.Timer?
        let finish = { (text: String?) in
            timeout?.cancel()
            loop.stopReading(fd)
            close(fd)
            completion(text)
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
                    return finish(String(decoding: data, as: UTF8.self))
                } else if errno == EAGAIN {
                    return
                } else if errno != EINTR {
                    return finish(nil)
                }
            }
        }
    }

    private static let sourceListener = Listeners.make({
        var l = wl_data_source_listener()
        l.target = { _, _, _ in }
        l.send = { _, source, _, fd in
            guard source == shared.source, let text = shared.ownText else { close(fd); return }
            // The reader may be slow, so write from another thread.
            DispatchQueue.global().async {
                let bytes = Array(text.utf8)
                var sent = 0
                while sent < bytes.count {
                    let n = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { break }
                    sent += n
                }
                close(fd)
            }
        }
        l.cancelled = { _, source in
            wl_data_source_destroy(source)
            if source == shared.source { shared.source = nil; shared.ownText = nil }
        }
        l.dnd_drop_performed = { _, _ in }
        l.dnd_finished = { _, _ in }
        l.action = { _, _, _ in }
        return l
    }())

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
        l.action = { _, _, _ in }
        return l
    }())
}
