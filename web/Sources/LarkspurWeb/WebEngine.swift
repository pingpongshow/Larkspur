import CWeb
import Foundation
@_spi(Shell) import LarkspurKit

/// Starts WebKit once: tells it of the screen, the graphics chip and the clipboard, and lets
/// its loop run inside of ours.
enum WebEngine {
    private static var isStarted = false

    static func start() {
        guard !isStarted else { return }
        isStarted = true
        let app = Application.shared
        // The way it draws with several threads is made for screens of its own.
        var formats: [UInt32] = [], modifiers: [UInt64] = []
        for one in Sheet.formats { formats.append(one.format); modifiers.append(one.modifier) }
        let device = formats.isEmpty ? nil : Sheet.device
        func begin(_ name: UnsafePointer<CChar>?) {
            var setup = cw_setup()
            (setup.device, setup.format_count) = (name, Int32(name == nil ? 0 : formats.count))
            setup.read = { type, data, size in
                guard let found = Clipboard.shared.wait(for: String(cString: type!)), let copy = malloc(max(found.count, 1)) else { return false }
                found.copyBytes(to: copy.assumingMemoryBound(to: UInt8.self), count: found.count)
                (data!.pointee, size!.pointee) = (copy.assumingMemoryBound(to: UInt8.self), found.count)
                return true
            }
            setup.write = { pieces, count in
                Clipboard.shared.copy((0..<count).map { (String(cString: pieces![$0].type), Data(bytes: pieces![$0].data, count: pieces![$0].size)) })
            }
            formats.withUnsafeBufferPointer { f in modifiers.withUnsafeBufferPointer { m in
                (setup.formats, setup.modifiers) = (f.baseAddress, m.baseAddress)
                cw_start(&setup)
            } }
        }
        if let device { device.withCString { begin($0) } } else { begin(nil) }

        looksChanged()
        Clipboard.shared.onChange = tellClipboard
        tellClipboard()
        app.loop.guest = EventLoop.Guest(prepare: {
            var files = [pollfd](repeating: pollfd(), count: 64), wait: Int32 = -1
            let count = Int(cw_loop_prepare(&files, 64, &wait))
            return (Array(files[..<count]), wait)
        }, run: { files in
            var files = files
            cw_loop_run(&files, Int32(files.count))
        })
    }
    static func looksChanged() { cw_set_looks(Theme.appearance == .dark, Theme.reducesMotion) }
    private static func tellClipboard() {
        guard !Clipboard.shared.isOwn else { return }
        let names = Clipboard.shared.contentTypes.map { strdup($0) }
        defer { names.forEach { free($0) } }
        cw_clipboard_changed(names.map { UnsafePointer($0) } + [nil])
    }
}

/// What is kept between visits: cookies, files of pages, and what is being downloaded.
public final class WebSession {
    let handle: OpaquePointer
    public let isPrivate: Bool
    public var onDownload: (WebDownload) -> Void = { _ in }
    private var downloads: [OpaquePointer: WebDownload] = [:]

    /// Without a folder nothing is kept.
    public init(folder: String?, cache: String? = nil) {
        WebEngine.start()
        isPrivate = folder == nil
        var tell = cw_session_events()
        let box = Box<WebSession>()
        tell.context = Unmanaged.passRetained(box).toOpaque()
        tell.download = { context, download, news, name in
            Unmanaged<Box<WebSession>>.fromOpaque(context!).takeUnretainedValue().object?.heard(download!, news, name.map { String(cString: $0) })
        }
        handle = cw_session_create(folder, cache ?? folder, tell)
        box.object = self
    }
    deinit { cw_session_destroy(handle) }

    private func heard(_ handle: OpaquePointer, _ news: cw_download_news, _ name: String?) {
        switch news {
        case CW_DOWNLOAD_STARTS:
            let new = WebDownload(handle, name: name ?? "Download")
            downloads[handle] = new
            onDownload(new)
        case CW_DOWNLOAD_GROWS: downloads[handle]?.grow()
        case CW_DOWNLOAD_ENDS: downloads.removeValue(forKey: handle)?.end(nil)
        default: downloads[handle]?.end(name ?? "It stopped")
            if news == CW_DOWNLOAD_FAILS { downloads[handle] = nil }
        }
    }
    public func download(_ address: String) { cw_session_download(handle, address) }
    /// Accepts a certificate that is wrong for this host, until the app ends.
    func trust(_ host: String, _ certificate: UnsafeMutableRawPointer) { cw_session_trust(handle, host, certificate) }

    /// Who was kept from following the user across sites, and on how many.
    public func followers(_ done: @escaping ([(domain: String, sites: Int)]) -> Void) {
        final class List { var all: [(String, Int)] = []; let done: ([(domain: String, sites: Int)]) -> Void; init(_ d: @escaping ([(domain: String, sites: Int)]) -> Void) { done = d } }
        cw_session_followers(handle, Unmanaged.passRetained(List(done)).toOpaque()) { context, domain, sites in
            let list = Unmanaged<List>.fromOpaque(context!)
            if let domain { list.takeUnretainedValue().all.append((String(cString: domain), Int(sites))) } else { let l = list.takeRetainedValue(); l.done(l.all) }
        }
    }
    /// Forgets what came in the last `seconds`, or all of it.
    public func forget(last seconds: Double? = nil, cookies: Bool = true, cache: Bool = true, _ done: @escaping () -> Void = {}) {
        cw_session_forget(handle, seconds ?? 0, cookies, cache, hold(done)) { Unmanaged<Once<Void>>.fromOpaque($0!).takeRetainedValue().call(()) }
    }
}

public final class WebDownload {
    private var handle: OpaquePointer?
    public let name: String, address: String
    public private(set) var path: String?, progress = 0.0, size = 0, isOver = false, problem: String?
    public var onChange: () -> Void = {}

    fileprivate init(_ handle: OpaquePointer, name: String) {
        (self.handle, self.name) = (handle, name)
        address = String(cString: cw_download_address(handle))
    }
    /// It waits until this says where to.
    public func save(to path: String) { self.path = path; if let handle { cw_download_to(handle, path) } }
    public func cancel() { if let handle { cw_download_cancel(handle) } }
    fileprivate func grow() {
        guard let handle else { return }
        (progress, size) = (cw_download_progress(handle), Int(cw_download_size(handle)))
        onChange()
    }
    fileprivate func end(_ problem: String?) {
        guard !isOver else { return }
        (isOver, self.problem, handle) = (true, problem, nil)
        if problem == nil { progress = 1 }
        onChange()
    }
}

/// Something that C holds on to, whether or not the object still exists.
final class Box<T: AnyObject> { weak var object: T? }
/// A function that C calls once.
final class Once<T> { let call: (T) -> Void; init(_ call: @escaping (T) -> Void) { self.call = call } }
func hold<T>(_ call: @escaping (T) -> Void) -> UnsafeMutableRawPointer { Unmanaged.passRetained(Once(call)).toOpaque() }
