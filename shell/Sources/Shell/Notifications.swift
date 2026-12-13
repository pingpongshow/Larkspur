import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the user chose for notifications.
struct NotificationSettings: Codable, Equatable {
    enum Style: String, Codable { case banner, quiet, off }
    /// No banners and no sounds, until it is turned off or until a time.
    var isFocused = false
    /// In seconds since 1970.
    var focusEnds: Double?
    /// Only for apps that differ from the usual.
    var apps: [String: Style] = [:]

    static let store = SettingsStore<NotificationSettings>("notifications", initial: .init())

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isFocused = (try? c.decode(Bool.self, forKey: .isFocused)) ?? false
        focusEnds = try? c.decode(Double.self, forKey: .focusEnds)
        apps = ((try? c.decode([String: String].self, forKey: .apps)) ?? [:]).compactMapValues(Style.init)
    }
    func style(of app: String) -> Style { apps[app] ?? .banner }
}

/// Something an app has to say.
final class Notice {
    struct Action: Codable, Equatable { var key: String, title: String }
    enum Urgency: Int, Codable { case low, normal, critical }
    let id: UInt32
    /// On D-Bus; empty for one of our own.
    var sender = ""
    /// Which app it is from: that of its .desktop file, or else its name.
    var app = "", appName = ""
    var title = "", body = "", actions: [Action] = []
    var urgency = Urgency.normal
    /// Not kept once the banner has gone.
    var isTransient = false
    /// Stays after an action was chosen.
    var isResident = false
    /// How far something has come, from 0 to 1.
    var progress: Double?
    var picture: Image?
    /// The name of an icon or the path of a picture.
    var icon = ""
    var date = Date()
    /// In seconds that the app wants the banner to stay; 0 until it is closed.
    var patience: Double?
    /// For those of our own.
    var onPress: (() -> Void)?

    init(id: UInt32) { self.id = id }

    /// A field to type an answer into.
    var reply: Action? { actions.first { $0.key == "inline-reply" } }
    var buttons: [Action] { actions.filter { $0.key != "default" && $0.key != "inline-reply" && !$0.title.isEmpty } }
    var hasDefault: Bool { actions.contains { $0.key == "default" } }
    /// Until someone has seen to it.
    var stays: Bool { urgency == .critical || patience == 0 && !isTransient }

    /// The picture of the app, or of what the app named instead.
    var subject: Icons.Subject {
        if let entry = DesktopEntry.find(app) { return .app(id: entry.id, icon: entry.icon, name: entry.name) }
        return .app(id: app, icon: icon.hasPrefix("/") ? "" : icon, name: appName.isEmpty ? "?" : appName)
    }
}

/// Takes what apps want to tell the user, as all Linux desktops do it, and
/// keeps it until the user has seen to it.
final class Notifications {
    static let shared = Notifications()
    private static let path = "/org/freedesktop/Notifications", interface = "org.freedesktop.Notifications"
    enum Reason: UInt32 { case expired = 1, dismissed, closed }

    /// The newest first.
    private(set) var notices: [Notice] = []
    /// A new one is to be shown, or one that is shown has changed.
    var onArrive: (Notice) -> Void = { _ in }
    var onGone: (Notice) -> Void = { _ in }
    private var observers: [() -> Void] = []
    func observe(_ change: @escaping () -> Void) { observers.append(change) }
    /// Brings the app to the front, or starts it.
    var openApp: (_ id: String) -> Void = { _ in }
    let store = NotificationSettings.store
    private var next: UInt32 = 1
    private var focusTimer: EventLoop.Timer?, saving: EventLoop.Timer?
    private static let most = 200, mostOfApp = 60

    private func changed() { observers.forEach { $0() }; saveSoon() }

    func start() {
        load()
        store.onChange = { [unowned self] in focusChanged(); changed() }
        focusChanged()
        Bus.session.serve("org.freedesktop.Notifications", Self.path) { [unowned self] in handle($0) }
    }

    // MARK: For apps

    private func handle(_ message: BusMessage) -> [BusValue]? {
        if message.interface == "org.freedesktop.DBus.Introspectable", message.member == "Introspect" { return [.string(Self.description)] }
        guard message.interface == Self.interface || message.interface.isEmpty else { return nil }
        switch message.member {
        case "GetServerInformation": return ["Larkspur", "Larkspur", "1.0", "1.2"].map(BusValue.string)
        case "GetCapabilities":
            return [.array("s", ["body", "actions", "persistence", "icon-static", "inline-reply", "sound"].map(BusValue.string))]
        case "CloseNotification":
            guard let id = message.arguments.first?.int else { return nil }
            if let notice = notices.first(where: { $0.id == id }) { remove(notice, .closed) }
            return []
        case "Notify":
            guard message.arguments.count == 8, let id = notify(message.arguments, from: message.sender) else { return nil }
            return [.uint32(id)]
        default: return nil
        }
    }

    private func notify(_ values: [BusValue], from sender: String) -> UInt32? {
        guard let appName = values[0].string, let replaces = values[1].int, let icon = values[2].string,
              let title = values[3].string, let body = values[4].string, let patience = values[7].int else { return nil }
        let hints = values[6].dictionary
        // Nobody can replace what another app said.
        let old = notices.first { $0.id == replaces && $0.sender == sender }
        let notice = old ?? Notice(id: newID())
        notice.sender = sender
        (notice.app, notice.appName) = Self.identify(hints["desktop-entry"]?.string ?? "", String(appName.prefix(100)))
        notice.title = NoticeText.plain(title, most: 300).replacingOccurrences(of: "\n", with: " ")
        notice.body = NoticeText.plain(body, most: 4000)
        if notice.title.isEmpty { (notice.title, notice.body) = (notice.body.isEmpty ? notice.appName : notice.body, "") }
        let actions = values[5].items.compactMap(\.string)
        notice.actions = stride(from: 0, to: actions.count - 1, by: 2).prefix(8).map { .init(key: actions[$0], title: String(actions[$0 + 1].prefix(60))) }
        notice.urgency = Notice.Urgency(rawValue: hints["urgency"]?.int ?? 1) ?? .normal
        notice.isTransient = hints["transient"]?.bool ?? (hints["transient"]?.int == 1)
        notice.isResident = hints["resident"]?.bool ?? false
        notice.progress = hints["value"]?.number.flatMap { $0.isFinite ? min(1, max(0, $0 / 100)) : nil }
        notice.icon = Self.path(icon)
        notice.picture = NoticeText.picture(hints["image-data"] ?? hints["image_data"] ?? hints["icon_data"])
        if notice.picture == nil {
            let file = [Self.path(hints["image-path"]?.string ?? hints["image_path"]?.string ?? ""), notice.icon].first { $0.hasPrefix("/") }
            if let file { loadPicture(file, for: notice) }
        }
        notice.patience = patience < 0 ? nil : Double(patience) / 1000
        notice.date = Date()

        let style = store.settings.style(of: notice.app)
        if style == .off {
            // It is told that nobody wanted to see it.
            Application.shared.loop.schedule(after: 0) { [self] in say("NotificationClosed", [.uint32(notice.id), .uint32(Reason.expired.rawValue)], to: sender) }
            return notice.id
        }
        notices.removeAll { $0 === notice }
        notices.insert(notice, at: 0)
        trim(notice.app)
        let isSilent = style == .quiet || store.settings.isFocused && notice.urgency != .critical
        if !isSilent {
            if hints["suppress-sound"]?.bool != true, let sound = hints["sound-name"]?.string, !sound.isEmpty { Sound(sound).play() }
            onArrive(notice)
        } else if notice.isTransient { Application.shared.loop.schedule(after: 0) { [self] in remove(notice, .expired) } }
        changed()
        return notice.id
    }

    /// Says something for the system itself.
    @discardableResult
    func post(_ title: String, _ body: String, app: String, name: String, icon: String = "", urgency: Notice.Urgency = .normal, transient: Bool = false,
              onPress: (() -> Void)? = nil) -> Notice {
        let notice = Notice(id: newID())
        (notice.title, notice.body, notice.app, notice.appName, notice.icon) = (title, body, app, name, icon)
        (notice.urgency, notice.isTransient, notice.onPress) = (urgency, transient, onPress)
        notices.insert(notice, at: 0)
        if !store.settings.isFocused || urgency == .critical { onArrive(notice) }
        changed()
        return notice
    }

    private func newID() -> UInt32 {
        defer { next = next == .max ? 1 : next + 1 }
        return next
    }

    /// Both what it is called and what its windows are called.
    private static func identify(_ entry: String, _ name: String) -> (app: String, name: String) {
        let id = entry.hasSuffix(".desktop") ? String(entry.dropLast(8)) : entry
        for guess in [id, name, name.lowercased().replacingOccurrences(of: " ", with: "-")] {
            if let found = DesktopEntry.find(guess) { return (found.id, found.name) }
        }
        return (id.isEmpty ? name : id, name.isEmpty ? id : name)
    }
    private static func path(_ text: String) -> String {
        guard text.hasPrefix("file://") else { return text }
        return URL(string: text)?.path ?? ""
    }
    private func loadPicture(_ file: String, for notice: Notice) {
        Application.shared.loop.inBackground({ () -> Image? in
            // A device or a pipe would keep us waiting for ever.
            let about = try? FileManager.default.attributesOfItem(atPath: (file as NSString).resolvingSymlinksInPath)
            guard about?[.type] as? FileAttributeType == .typeRegular, (about?[.size] as? Int ?? .max) < 20 << 20 else { return nil }
            return Image(path: file, fitting: 256, 256)
        }) { [self] picture in
            guard let picture, notices.contains(where: { $0 === notice }) else { return }
            notice.picture = picture
            changed()
        }
    }

    private func say(_ signal: String, _ values: [BusValue], to sender: String) {
        guard !sender.isEmpty else { return }
        Bus.session.emit(Self.path, Self.interface, signal, values, to: sender)
    }

    // MARK: For the user

    /// The banner went away by itself.
    func bannerEnded(_ notice: Notice) { if notice.isTransient { remove(notice, .expired) } }
    func dismiss(_ notice: Notice) { remove(notice, .dismissed) }
    func dismissAll(of app: String? = nil) {
        for notice in notices where app == nil || notice.app == app { remove(notice, .dismissed, tells: false) }
        changed()
    }
    private func remove(_ notice: Notice, _ reason: Reason, tells: Bool = true) {
        guard notices.contains(where: { $0 === notice }) else { return }
        notices.removeAll { $0 === notice }
        say("NotificationClosed", [.uint32(notice.id), .uint32(reason.rawValue)], to: notice.sender)
        onGone(notice)
        if tells { changed() }
    }

    /// A click on it, or on one of its buttons.
    func choose(_ notice: Notice, _ action: Notice.Action? = nil) {
        if let press = notice.onPress, action == nil { remove(notice, .dismissed); return press() }
        let key = action?.key ?? (notice.hasDefault ? "default" : nil)
        guard let key, !notice.sender.isEmpty else {
            if !notice.app.isEmpty { openApp(notice.app) }
            return remove(notice, .dismissed)
        }
        let (id, sender) = (notice.id, notice.sender)
        Application.shared.activationToken(for: notice.app) { [self] token in
            if let token { say("ActivationToken", [.uint32(id), .string(token)], to: sender) }
            say("ActionInvoked", [.uint32(id), .string(key)], to: sender)
            // Many apps do what is asked, but stay in the background.
            if key == "default" { openApp(notice.app) }
            if !notice.isResident { remove(notice, .dismissed) }
        }
    }
    func reply(_ notice: Notice, _ text: String) {
        say("NotificationReplied", [.uint32(notice.id), .string(text)], to: notice.sender)
        if !notice.isResident { remove(notice, .dismissed) }
    }

    func setStyle(_ style: NotificationSettings.Style, of app: String) {
        store.change { $0.apps[app] = style == .banner ? nil : style }
        if style == .off { dismissAll(of: app) }
    }

    /// What can be chosen for the app of one.
    func menu(for notice: Notice) -> Menu {
        let app = notice.app, now = store.settings.style(of: app)
        func item(_ title: String, _ style: NotificationSettings.Style) -> MenuItem {
            MenuItem(title, state: now == style ? .on : .off) { [unowned self] in setStyle(style, of: app) }
        }
        return Menu([.heading("Notifications of \(notice.appName)"), item("Show Banners", .banner), item("Deliver Quietly", .quiet), item("Turn Off", .off)])
    }

    // MARK: Do Not Disturb

    var isFocused: Bool { store.settings.isFocused }
    func setFocused(_ on: Bool, until end: Date? = nil) {
        store.change { ($0.isFocused, $0.focusEnds) = (on, on ? end?.timeIntervalSince1970 : nil) }
    }
    private func focusChanged() {
        focusTimer?.cancel()
        focusTimer = nil
        guard store.settings.isFocused, let end = store.settings.focusEnds else { return }
        let left = end - Date().timeIntervalSince1970
        if left <= 0 { return setFocused(false) }
        // The clock may be set, or the computer may sleep meanwhile.
        focusTimer = Application.shared.loop.schedule(after: min(left + 0.05, 30)) { [unowned self] in focusChanged() }
    }
    var focusMenu: Menu {
        let calendar = Calendar.current, now = Date()
        let tomorrow = calendar.nextDate(after: now, matching: DateComponents(hour: 7), matchingPolicy: .nextTime)
        let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now).flatMap { $0.timeIntervalSince(now) > 1800 ? $0 : nil }
        var items = [MenuItem("On", state: isFocused && store.settings.focusEnds == nil ? .on : .off) { [unowned self] in setFocused(true) },
                     MenuItem("For 1 Hour") { [unowned self] in setFocused(true, until: Date().addingTimeInterval(3600)) }]
        if let evening { items.append(MenuItem("Until This Evening") { [unowned self] in setFocused(true, until: evening) }) }
        items.append(MenuItem("Until Tomorrow Morning") { [unowned self] in setFocused(true, until: tomorrow) })
        if isFocused { items += [.separator, MenuItem("Turn Off") { [unowned self] in setFocused(false) }] }
        return Menu(items)
    }
    var focusSummary: String {
        guard isFocused else { return "Off" }
        guard let end = store.settings.focusEnds else { return "On" }
        let format = DateFormatter()
        format.setLocalizedDateFormatFromTemplate("jmm")
        return "Until " + format.string(from: Date(timeIntervalSince1970: end))
    }

    // MARK: Keeping them

    private func trim(_ app: String) {
        let ofApp = notices.filter { $0.app == app }
        for notice in ofApp.dropFirst(Self.mostOfApp) + notices.dropFirst(Self.most) { remove(notice, .expired, tells: false) }
    }

    /// What a new start of the shell takes over. It ends with the session, as
    /// nobody could act on them afterwards.
    private struct Kept: Codable {
        struct One: Codable {
            var id: UInt32, sender: String, app: String, appName: String, title: String, body: String, actions: [Notice.Action]
            var urgency: Notice.Urgency, isResident: Bool, icon: String, date: Date
        }
        var session: String?, next: UInt32, notices: [One]
    }
    private static let session = ProcessInfo.processInfo.environment["LARKSPUR_SESSION"]
    private static let file = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].map { $0 + "/larkspur-notifications.json" }
    private func saveSoon() {
        guard saving == nil, Self.file != nil else { return }
        saving = Application.shared.loop.schedule(after: 0.5) { [unowned self] in
            saving = nil
            let all = notices.filter { !$0.isTransient && !$0.sender.isEmpty }.map {
                Kept.One(id: $0.id, sender: $0.sender, app: $0.app, appName: $0.appName, title: $0.title, body: $0.body, actions: $0.actions,
                         urgency: $0.urgency, isResident: $0.isResident, icon: $0.icon, date: $0.date)
            }
            guard let data = try? JSONEncoder().encode(Kept(session: Self.session, next: next, notices: all)), let file = Self.file else { return }
            // Its folder is for this user only, and so is the file.
            let fd = open(file + ".new", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            if (try? handle.write(contentsOf: data)) != nil { rename(file + ".new", file) }
        }
    }
    private func load() {
        guard let file = Self.file, let data = FileManager.default.contents(atPath: file), let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return }
        next = max(next, kept.next)
        guard kept.session == Self.session else { return }
        notices = kept.notices.map { one in
            let notice = Notice(id: one.id)
            (notice.sender, notice.app, notice.appName, notice.title, notice.body) = (one.sender, one.app, one.appName, one.title, one.body)
            (notice.actions, notice.urgency, notice.isResident, notice.icon, notice.date) = (one.actions, one.urgency, one.isResident, one.icon, one.date)
            return notice
        }
    }

    private static let description = """
        <!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
        <node><interface name="org.freedesktop.Notifications">
        <method name="Notify"><arg type="s" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>\
        <arg type="s" direction="in"/><arg type="as" direction="in"/><arg type="a{sv}" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="out"/></method>
        <method name="CloseNotification"><arg type="u" direction="in"/></method>
        <method name="GetCapabilities"><arg type="as" direction="out"/></method>
        <method name="GetServerInformation"><arg type="s" direction="out"/><arg type="s" direction="out"/><arg type="s" direction="out"/><arg type="s" direction="out"/></method>
        <signal name="NotificationClosed"><arg type="u"/><arg type="u"/></signal>
        <signal name="ActionInvoked"><arg type="u"/><arg type="s"/></signal>
        <signal name="ActivationToken"><arg type="u"/><arg type="s"/></signal>
        <signal name="NotificationReplied"><arg type="u"/><arg type="s"/></signal>
        </interface></node>
        """
}

/// Reads what apps send, which may be anything.
enum NoticeText {
    /// Without the marks that some put into their text although we ask for none.
    static func plain(_ text: String, most: Int) -> String {
        var out = "", rest = text.prefix(most * 2)
        while let c = rest.first {
            if c == "<", let end = rest.prefix(400).firstIndex(of: ">") {
                let inner = rest[rest.index(after: rest.startIndex)..<end]
                let name = inner.drop { $0 == "/" }.prefix { $0.isLetter }.lowercased()
                if ["b", "i", "u", "a", "img", "br", "p"].contains(name) {
                    if name == "br" || name == "p" && inner.hasPrefix("/") { out += "\n" }
                    rest = rest[rest.index(after: end)...]
                    continue
                }
            }
            if c == "&", let end = rest.prefix(10).firstIndex(of: ";"), let sign = sign(rest[rest.index(after: rest.startIndex)..<end]) {
                out += sign
                rest = rest[rest.index(after: end)...]
                continue
            }
            // Apart from line breaks, what cannot be seen has no place here.
            if c == "\n" || c == "\r\n" { out += "\n" } else if c == "\t" { out += " " } else if !c.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .control }) { out.append(c) }
            rest = rest.dropFirst()
        }
        return String(out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(most))
    }
    private static func sign(_ name: Substring) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        default:
            guard name.hasPrefix("#") else { return nil }
            let number = name.dropFirst(), code = number.lowercased().hasPrefix("x") ? UInt32(number.dropFirst(), radix: 16) : UInt32(number)
            return code.flatMap(UnicodeScalar.init).flatMap { $0.value < 32 ? nil : String($0) }
        }
    }

    /// Width, height, bytes per row, whether it has alpha, bits, channels and
    /// the pixels, as red, green, blue and alpha.
    static func picture(_ value: BusValue?) -> Image? {
        guard let parts = value?.items, parts.count == 7, let width = parts[0].int, let height = parts[1].int, let stride = parts[2].int,
              let hasAlpha = parts[3].bool, parts[4].int == 8, let channels = parts[5].int, let data = parts[6].data else { return nil }
        guard (1...2048).contains(width), (1...2048).contains(height), channels == (hasAlpha ? 4 : 3), stride >= width * channels, stride <= 1 << 16,
              data.count >= stride * (height - 1) + width * channels else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        data.withUnsafeBytes { from in
            for y in 0..<height {
                for x in 0..<width {
                    let a = y * stride + x * channels, b = (y * width + x) * 4, alpha = hasAlpha ? Int(from[a + 3]) : 255
                    for (i, channel) in [2, 1, 0].enumerated() { pixels[b + i] = UInt8((Int(from[a + channel]) * alpha + 127) / 255) }
                    pixels[b + 3] = UInt8(alpha)
                }
            }
        }
        return pixels.withUnsafeBytes { Image(pixels: $0, width: width, height: height) }
    }
}
