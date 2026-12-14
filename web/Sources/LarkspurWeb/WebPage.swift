import CWeb
import Foundation
@_spi(Shell) import LarkspurKit

/// A page with its history, as a tab of a browser has one. `WebPageView` shows it.
public final class WebPage {
    public enum News { case title, address, progress, loading, sound, color, icon, capture, target }
    public enum Load { case starts, moves, shows, ends }
    public enum Decision { case use, ignore, download }
    public struct Visit {
        public let address: String, type: String?
        /// 2 for the middle one; 0 if it was none.
        public let button: Int, modifiers: Modifiers
        public let isNewWindow, isByUser: Bool
        /// It has begun to come in, and this is what it is.
        public let isFile, canShow: Bool
    }
    public struct Spot {
        public let location: Point, link, linkText, image, media: String?
        public let hasSelection, isEditable: Bool
    }
    public struct Option { public let title: String, isGroup, isEnabled, isChosen: Bool }
    public enum Dialog { case alert, confirm, prompt, leave }
    public enum Permission { case place, camera, microphone, cameraAndMicrophone, screen, notifications, pointer, devices, cookies, other }
    public enum Protection { case none, good, bad }
    public struct Problem {
        public let address, reason: String, code: Int
        /// The other side could not prove who it is. Then `visitAnyway` may be offered.
        public let isCertificate: Bool
        public let visitAnyway: () -> Void
    }

    let handle: OpaquePointer
    public let session: WebSession
    private let box: Box<WebPage>
    weak var view: WebPageView?
    /// The last picture of it.
    var last: UnsafeMutableRawPointer?

    // What the browser answers and wants to know.
    public var onNews: (News) -> Void = { _ in }
    public var onLoad: (Load) -> Void = { _ in }
    public var onProblem: (Problem) -> Bool = { _ in false }
    public var onVisit: (Visit) -> Decision = { $0.canShow ? .use : .download }
    public var onOpen: (Visit, (WebPage) -> WebPage) -> WebPage? = { _, _ in nil }
    public var onReady: (Size?, _ isPlain: Bool) -> Void = { _, _ in }
    public var onClose: () -> Void = {}
    public var onCrash: (_ outOfMemory: Bool) -> Void = { _ in }
    public var onFullscreen: (Bool) -> Void = { _ in }
    public var onMenu: (Spot) -> Void = { _ in }
    public var onDialog: (Dialog, _ text: String, _ proposed: String?, _ answer: @escaping (Bool, String?) -> Void) -> Void = { _, _, _, answer in answer(false, nil) }
    public var onPermission: (Permission, _ answer: @escaping (Bool) -> Void) -> Void = { _, answer in answer(false) }
    public var onFiles: (_ many: Bool, _ types: [String], _ answer: @escaping ([String]) -> Void) -> Void = { _, _, answer in answer([]) }
    public var onCredentials: (_ host: String, _ realm: String, _ again: Bool, _ answer: @escaping ((user: String, password: String)?) -> Void) -> Void = { _, _, _, answer in answer(nil) }
    public var onNotification: (_ number: UInt64, _ title: String, _ text: String) -> Void = { _, _, _ in }
    /// The page took one back, or it was closed.
    public var onNotificationGone: (_ number: UInt64) -> Void = { _ in }
    public func notificationPressed(_ number: UInt64) { cw_page_notification_pressed(handle, number) }
    public func notificationClosed(_ number: UInt64) { cw_page_notification_closed(handle, number) }
    public var onFound: (Int) -> Void = { _ in }
    public var onMessage: (_ name: String, _ json: String) -> Void = { _, _ in }

    public init(_ session: WebSession) {
        (self.session, box) = (session, Box())
        handle = cw_page_create(session.handle, Self.events(box))
        box.object = self
    }
    /// A window that another page opens, which the two may talk about.
    private init(openedBy page: WebPage) {
        (session, box) = (page.session, Box())
        handle = cw_page_create_for(page.handle, Self.events(box))
        box.object = self
    }
    deinit { cw_page_destroy(handle) }

    public func load(_ address: String) { cw_page_load(handle, address) }
    /// Shows this in the place of something that could not be loaded.
    public func show(html: String, for address: String) { cw_page_load_html(handle, html, address) }
    public func reload(all: Bool = false) { cw_page_reload(handle, all) }
    public func stop() { cw_page_stop(handle) }
    public func move(_ steps: Int) { cw_page_move(handle, Int32(steps)) }
    public func canMove(_ steps: Int) -> Bool { cw_page_can_move(handle, Int32(steps)) }
    public func list(after: Bool) -> [(address: String, title: String)] {
        final class List { var all: [(String, String)] = [] }
        let list = List()
        cw_page_list(handle, after, Unmanaged.passUnretained(list).toOpaque()) { Unmanaged<List>.fromOpaque($0!).takeUnretainedValue().all.append((String(cString: $1!), String(cString: $2!))) }
        return list.all
    }
    public var title: String { cw_page_title(handle).map { String(cString: $0) } ?? "" }
    public var address: String { cw_page_address(handle).map { String(cString: $0) } ?? "" }
    /// The link under the mouse.
    public var target: String? { cw_page_target(handle).map { String(cString: $0) } }
    public var progress: Double { cw_page_progress(handle) }
    public var isLoading: Bool { cw_page_is_loading(handle) }
    public var makesSound: Bool { cw_page_makes_sound(handle) }
    public var isMuted: Bool { get { cw_page_is_muted(handle) } set { cw_page_mute(handle, newValue) } }
    public var usesCamera: Bool { cw_page_camera(handle) > 0 }
    public var usesMicrophone: Bool { cw_page_microphone(handle) > 0 }
    public func stopCapture() { cw_page_stop_capture(handle) }
    public var protection: Protection { [.none, .good, .bad][Int(cw_page_protection(handle, nil))] }
    /// The color that the page says goes with it.
    public var color: Color? {
        var c: [Float] = [0, 0, 0, 0]
        return cw_page_color(handle, &c) ? Color(Double(c[0]), Double(c[1]), Double(c[2]), Double(c[3])) : nil
    }
    private static let takePixels: cw_pixels = { context, pixels, width, height, stride in
        let once = Unmanaged<Once<Image?>>.fromOpaque(context!).takeRetainedValue()
        guard let pixels, width > 0, height > 0 else { return once.call(nil) }
        var rows = [UInt8](repeating: 0, count: Int(width * height) * 4)
        rows.withUnsafeMutableBytes { for y in 0..<Int(height) { memcpy($0.baseAddress! + y * Int(width) * 4, pixels + y * stride, Int(width) * 4) } }
        once.call(rows.withUnsafeBytes { Image(pixels: $0, width: Int(width), height: Int(height)) })
    }
    public var icon: Image? {
        var found: Image?
        cw_page_icon(handle, hold { found = $0 }, Self.takePixels)
        return found
    }
    /// What is seen of it now.
    public func snapshot(_ done: @escaping (Image?) -> Void) { cw_page_snapshot(handle, hold(done), Self.takePixels) }
    /// Everything needed to go on later with the same history.
    public var state: Data {
        var size = 0
        guard let bytes = cw_page_state(handle, &size) else { return Data() }
        return Data(bytesNoCopy: bytes, count: size, deallocator: .free)
    }
    public func restore(_ state: Data) -> Bool { state.withUnsafeBytes { cw_page_restore(handle, $0.bindMemory(to: UInt8.self).baseAddress, state.count) } }

    /// The window does not fill the screen any more.
    public func leaveFullscreen() { cw_page_left_fullscreen(handle) }
    /// 1 is as the page was made.
    public var zoom: Double { get { cw_page_get_zoom(handle) } set { cw_page_zoom(handle, newValue) } }
    /// Nil ends it.
    public func find(_ text: String?, backwards: Bool = false) { cw_page_find(handle, text, backwards) }
    public func findNext(backwards: Bool = false) { cw_page_find_next(handle, backwards) }
    public func save(to path: String, _ done: @escaping (Bool) -> Void) { cw_page_save(handle, path, hold(done)) { Unmanaged<Once<Bool>>.fromOpaque($0!).takeRetainedValue().call($1) } }
    public func inspect() { cw_page_inspect(handle) }
    public func command(_ name: String, _ argument: String? = nil) { cw_page_command(handle, name, argument) }

    /// Runs where the page's own scripts can't see it. The answer is JSON.
    public func run(_ script: String, _ done: @escaping (String?) -> Void = { _ in }) {
        cw_page_run(handle, script, hold(done)) { Unmanaged<Once<String?>>.fromOpaque($0!).takeRetainedValue().call($1.map { String(cString: $0) }) }
    }
    /// Runs in every page from now on. With `message`, it can call `onMessage` by that name.
    public func add(script: String, message: String? = nil, atStart: Bool = false) { cw_page_add_script(handle, script, message, atStart) }
    /// Within the page, which can see and change it. Only for what a page expects to be there.
    public func add(ownScript: String) { cw_page_add_own_script(handle, ownScript) }
    public func add(style: String) { cw_page_add_style(handle, style) }
    public var runsScripts = true { didSet { cw_page_set_javascript(handle, runsScripts) } }
    public func use(_ new: WebRules?) {
        guard new !== rules else { return }
        if rules != nil { cw_page_remove_rules(handle) }
        if let new { cw_page_add_rules(handle, new.handle) }
        rules = new
    }
    private var rules: WebRules?

    private static func events(_ box: Box<WebPage>) -> cw_page_events {
        func page(_ context: UnsafeMutableRawPointer?) -> WebPage? { Unmanaged<Box<WebPage>>.fromOpaque(context!).takeUnretainedValue().object }
        func text(_ s: UnsafePointer<CChar>?) -> String? { s.map { String(cString: $0) } }
        func visit(_ v: cw_visit) -> Visit {
            Visit(address: text(v.address) ?? "", type: text(v.type), button: Int(v.button), modifiers: Modifiers(rawValue: UInt8(v.modifiers)), isNewWindow: v.is_new_window, isByUser: v.is_by_user, isFile: v.is_file, canShow: v.can_show)
        }
        var e = cw_page_events()
        // It stays for good, as WebKit may still say something at the very end. It is small.
        e.context = Unmanaged.passRetained(box).toOpaque()
        e.picture = { c, p in if let view = page(c)?.view { view.take(p!.pointee) } else if p!.pointee.fence >= 0 { close(p!.pointee.fence) } }
        e.buffer_gone = { WebPageView.sheets[$0!] = nil }
        e.news = { c, n in page(c)?.onNews([.title, .address, .progress, .loading, .sound, .color, .icon, .capture, .target][Int(n.rawValue)]) }
        e.load = { c, l in page(c)?.onLoad([.starts, .moves, .shows, .ends][Int(l.rawValue)]) }
        e.failed = { c, address, reason, code, certificate in
            guard let page = page(c) else { return false }
            let address = text(address) ?? "", host = URL(string: address)?.host
            return page.onProblem(Problem(address: address, reason: text(reason) ?? "", code: Int(code), isCertificate: certificate != nil) { [weak page] in
                guard let page, let host else { return }
                cw_page_trust(page.handle, host)
                page.load(address)
            })
        }
        e.cursor = { c, name in page(c)?.view?.setCursor(text(name) ?? "default") }
        e.visit = { c, v in [.use: CW_USE, .ignore: CW_IGNORE, .download: CW_DOWNLOAD][page(c)?.onVisit(visit(v!.pointee)) ?? .ignore]! }
        e.opens = { c, v in
            guard let page = page(c) else { return nil }
            return page.onOpen(visit(v!.pointee)) { WebPage(openedBy: $0) }?.handle
        }
        e.ready = { c, w, h, plain in page(c)?.onReady(w > 0 && h > 0 ? Size(Double(w), Double(h)) : nil, plain) }
        // Not in the middle of what WebKit does, as they take the page away.
        e.closes = { c in Application.shared.loop.post { page(c)?.onClose() } }
        e.crashed = { c, memory in Application.shared.loop.post { page(c)?.onCrash(memory) } }
        e.fullscreen = { c, yes in page(c)?.onFullscreen(yes) }
        e.menu = { c, s in
            let s = s!.pointee
            page(c)?.onMenu(Spot(location: Point(s.x, s.y), link: text(s.link), linkText: text(s.link_text), image: text(s.image), media: text(s.media), hasSelection: s.has_selection, isEditable: s.is_editable))
        }
        e.options = { c, x, y, w, h, options, count, question in
            let all = (0..<Int(count)).map { i in Option(title: text(options![i].title) ?? "", isGroup: options![i].is_group, isEnabled: options![i].is_enabled, isChosen: options![i].is_chosen) }
            guard let view = page(c)?.view else { return cw_answer_option(question, -1) }
            view.choose(all, under: Rect(x, y, w, h)) { cw_answer_option(question, Int32($0 ?? -1)) }
        }
        e.dialog = { c, kind, words, proposed, question in
            guard let page = page(c) else { return cw_answer(question, false, nil) }
            page.onDialog([.alert, .confirm, .prompt, .leave][Int(kind.rawValue)], text(words) ?? "", text(proposed)) { cw_answer(question, $0, $1) }
        }
        e.permission = { c, what, question in
            guard let page = page(c) else { return cw_answer(question, false, nil) }
            let all: [Permission] = [.place, .camera, .microphone, .cameraAndMicrophone, .screen, .notifications, .pointer, .devices, .cookies, .other]
            page.onPermission(all[Int(what.rawValue)]) { cw_answer(question, $0, nil) }
        }
        e.files = { c, many, types, question in
            guard let page = page(c) else { return cw_answer_files(question, nil, 0) }
            var all: [String] = [], next = types
            while let t = next?.pointee { all.append(String(cString: t)); next = next! + 1 }
            page.onFiles(many, all) { paths in
                let names = paths.map { strdup($0) }
                defer { names.forEach { free($0) } }
                cw_answer_files(question, names.map { UnsafePointer($0) }, Int32(names.count))
            }
        }
        e.credentials = { c, host, realm, again, question in
            guard let page = page(c) else { return cw_answer_credentials(question, nil, nil) }
            page.onCredentials(text(host) ?? "", text(realm) ?? "", again) { cw_answer_credentials(question, $0?.user, $0?.password) }
        }
        e.notification = { c, number, title, body in page(c)?.onNotification(number, text(title) ?? "", text(body) ?? "") }
        e.notification_gone = { c, number in page(c)?.onNotificationGone(number) }
        e.found = { c, count in page(c)?.onFound(Int(count)) }
        e.message = { c, name, json in page(c)?.onMessage(text(name) ?? "", text(json) ?? "null") }
        e.typing = { c in page(c)?.view?.typingChanged() }
        return e
    }
}

/// What pages may not load, such as what follows the user. In the form that Safari's content
/// blockers have.
public final class WebRules {
    let handle: OpaquePointer
    private init(_ handle: OpaquePointer) { self.handle = handle }
    public static func compile(_ json: String, name: String, folder: String, _ done: @escaping (WebRules?) -> Void) {
        WebEngine.start()
        cw_rules_load(folder, name, json, hold { (h: OpaquePointer?) in done(h.map(WebRules.init)) }) { Unmanaged<Once<OpaquePointer?>>.fromOpaque($0!).takeRetainedValue().call($1) }
    }
}
