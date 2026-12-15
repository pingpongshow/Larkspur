import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// What apps have to ask for, and a person answers: to show the screen to others,
/// and to use the camera or the microphone. They ask over the desktop portal, as
/// browsers and apps in containers do.
final class SharePortal {
    static let shared = SharePortal()
    private static let portal = "org.freedesktop.impl.portal.desktop.larkspur", path = "/org/freedesktop/portal/desktop"
    private static let cast = "org.freedesktop.impl.portal.ScreenCast", access = "org.freedesktop.impl.portal.Access", background = "org.freedesktop.impl.portal.Background", tool = "org.larkspur.Sharing", toolPath = "/org/larkspur/Sharing"
    private final class Session {
        let handle: String, app: String
        var kinds: UInt32 = 1, showsPointer = false, id: UInt32 = 0, reply: Bus.Reply?, isOn = false
        init(_ handle: String, _ app: String) { (self.handle, self.app) = (handle, app) }
    }
    private var sessions: [String: Session] = [:], waiting: [UInt32] = [], last: UInt32 = 0, questions: [String: Window] = [:]
    /// Has the window server start the program that can see the screen.
    private var share: () -> Void = {}

    private weak var server: WindowServer?

    func start(_ server: WindowServer) {
        self.server = server
        share = { [unowned server] in server.share() }
        Bus.session.offer(Self.path) { [unowned self] in handle($0, $1) }
        Bus.session.offer(Self.toolPath) { [unowned self] in fromTool($0, $1) }
        Bus.session.claim(Self.portal)
    }
    private static func name(_ app: String) -> String { app.isEmpty ? tr("An app") : DesktopEntry.find(app)?.name ?? app }
    private static let nothing = BusValue.array("{sv}", [])

    // MARK: Apps

    private func handle(_ call: BusMessage, _ reply: Bus.Reply) -> Bool {
        let a = call.arguments
        switch (call.interface, call.member) {
        case ("org.freedesktop.DBus.Properties", "Get"), ("org.freedesktop.DBus.Properties", "GetAll"):
            let all: [String: BusValue]
            switch a.first?.string { case Self.cast: all = ["AvailableSourceTypes": .uint32(3), "AvailableCursorModes": .uint32(3), "version": .uint32(3)]; case Self.access, Self.background: all = ["version": .uint32(1)]; default: return false }
            if call.member == "GetAll" { reply.answer([.array("{sv}", all.map { .entry(.string($0), .variant($1)) })]) }
            else if a.count > 1, let value = all[a[1].string ?? ""] { reply.answer([.variant(value)]) } else { return false }
        case (Self.cast, "CreateSession"):
            guard a.count == 4, let handle = a[1].string, let app = a[2].string else { return false }
            sessions[handle] = Session(handle, app)
            Bus.session.offer(handle) { [unowned self] call, reply in
                guard call.interface == "org.freedesktop.impl.portal.Session" || call.interface == "org.freedesktop.DBus.Properties" else { return false }
                if call.member == "Close" { reply.answer(); end(handle) } else { reply.answer([call.member == "GetAll" ? .array("{sv}", [.entry(.string("version"), .variant(.uint32(1)))]) : .variant(.uint32(1))]) }
                return true
            }
            reply.answer([.uint32(0), .array("{sv}", [.entry(.string("session_id"), .variant(.string("larkspur")))])])
        case (Self.cast, "SelectSources"):
            guard a.count == 4, let session = sessions[a[1].string ?? ""] else { reply.answer([.uint32(2), Self.nothing]); return true }
            let options = a[3].dictionary
            if case .uint32(let kinds)? = options["types"], kinds & 3 != 0 { session.kinds = kinds & 3 }
            if case .uint32(let mode)? = options["cursor_mode"] { session.showsPointer = mode == 2 }
            reply.answer([.uint32(0), Self.nothing])
        case (Self.cast, "Start"):
            guard a.count == 5, let session = sessions[a[1].string ?? ""], session.reply == nil, !session.isOn else { reply.answer([.uint32(2), Self.nothing]); return true }
            last &+= 1
            (session.id, session.reply) = (last, reply)
            waiting.append(last)
            closable(a[0].string) { [weak self, weak session] in if let session { self?.end(session.handle) } }
            share()
            // The program may be missing, or the screen is locked.
            let id = last
            Application.shared.loop.schedule(after: 20) { [weak self] in if self?.waiting.contains(id) == true { self?.refuse(id) } }
        case (Self.background, "GetAppState"):
            // 0 for one without a window, 1 for one that has some, 2 for the one in front.
            reply.answer([.array("{sv}", (server?.apps ?? []).filter { !$0.id.isEmpty }.map { .entry(.string($0.id), .variant(.uint32($0 === server?.front ? 2 : $0.windows > 0 ? 1 : 0))) })])
        case (Self.background, "NotifyBackground"):
            // The Dock shows what runs, and quits it. Nobody has to be asked about that.
            reply.answer([.uint32(0), .array("{sv}", [.entry(.string("result"), .variant(.uint32(2)))])])
        case (Self.background, "EnableAutostart"):
            guard a.count == 4, let id = a[0].string, let isOn = a[1].bool else { return false }
            var command: String?
            let words = a[2].items.compactMap(\.string)
            if !words.isEmpty { command = words.map { $0.range(of: "^[A-Za-z0-9_./=:@-]+$", options: .regularExpression) != nil ? $0 : "\"" + $0.replacingOccurrences(of: "([\"`$\\\\])", with: "\\\\$1", options: .regularExpression) + "\"" }.joined(separator: " ") }
            if isOn, let entry = DesktopEntry.find(id) { LoginItems.add(entry, command: command) } else { LoginItems.remove(id) }
            reply.answer([.bool(LoginItems.contains(id))])
        case (Self.access, "AccessDialog"):
            guard a.count == 7 else { return false }
            ask(a, reply)
        default: return false
        }
        return true
    }
    /// The app may lose interest while somebody still thinks about it.
    private func closable(_ handle: String?, _ close: @escaping () -> Void) {
        guard let handle, handle.hasPrefix("/org/freedesktop/portal/desktop/request/") else { return }
        Bus.session.offer(handle) { call, reply in
            guard call.interface == "org.freedesktop.impl.portal.Request", call.member == "Close" else { return false }
            reply.answer()
            Bus.session.withdraw(handle)
            close()
            return true
        }
    }
    private func end(_ handle: String) {
        guard let session = sessions.removeValue(forKey: handle) else { return }
        waiting.removeAll { $0 == session.id }
        if session.id != 0 { Bus.session.emit(Self.toolPath, Self.tool, "Ended", [.uint32(session.id)]) }
        session.reply?.answer([.uint32(1), Self.nothing])
        session.reply = nil
        // This is called by what is withdrawn.
        Application.shared.loop.post { Bus.session.withdraw(handle) }
    }
    private func refuse(_ id: UInt32) {
        waiting.removeAll { $0 == id }
        guard let session = sessions.values.first(where: { $0.id == id }) else { return }
        session.reply?.answer([.uint32(1), Self.nothing])
        session.reply = nil
    }

    // MARK: The program that sees the screen

    private func fromTool(_ call: BusMessage, _ reply: Bus.Reply) -> Bool {
        guard call.interface == Self.tool else { return false }
        let a = call.arguments
        if call.member == "Next" {
            while let id = waiting.first {
                waiting.removeFirst()
                guard let session = sessions.values.first(where: { $0.id == id }) else { continue }
                reply.answer([.uint32(id), .string(Self.name(session.app)), .uint32(session.kinds), .bool(session.showsPointer)])
                return true
            }
            reply.refuse("org.larkspur.Sharing.Nothing", "Nobody asks.")
            return true
        }
        guard case .uint32(let id)? = a.first else { return false }
        reply.answer()
        guard let session = sessions.values.first(where: { $0.id == id }) else { return true }
        switch call.member {
        case "Shared":
            guard a.count == 5, case .uint32(let node) = a[1], case .int32(let w) = a[2], case .int32(let h) = a[3], case .uint32(let kind) = a[4] else { return refuse(id) == () }
            let facts: [BusValue] = [.entry(.string("size"), .variant(.structure([.int32(w), .int32(h)]))), .entry(.string("source_type"), .variant(.uint32(kind)))]
            session.isOn = true
            session.reply?.answer([.uint32(0), .array("{sv}", [.entry(.string("streams"), .variant(.array("(ua{sv})", [.structure([.uint32(node), .array("{sv}", facts)])])))])])
            session.reply = nil
        case "Refused": refuse(id)
        case "Stopped":
            session.id = 0
            Bus.session.emit(session.handle, "org.freedesktop.impl.portal.Session", "Closed")
            end(session.handle)
        default: break
        }
        return true
    }

    // MARK: Questions

    private func ask(_ a: [BusValue], _ reply: Bus.Reply) {
        let handle = a[0].string ?? "", options = a[6].dictionary, subtitle = a[4].string ?? "", body = a[5].string ?? ""
        func label(_ name: String, _ usual: String) -> String { options[name]?.string.map { $0.replacingOccurrences(of: "_", with: "") }.flatMap { $0.isEmpty ? nil : String($0.prefix(40)) } ?? usual }
        var isAnswered = false
        func answer(_ isAllowed: Bool) {
            guard !isAnswered else { return }
            isAnswered = true
            questions[handle] = nil
            reply.answer([.uint32(isAllowed ? 0 : 1), Self.nothing])
            Application.shared.loop.post { Bus.session.withdraw(handle) }
        }
        // What an app writes there itself is shown as its words, below ours.
        let alert = Alert(String((a[3].string ?? "").prefix(200)), message: [subtitle, body].filter { !$0.isEmpty }.joined(separator: "\n\n").prefix(600).description)
        alert.button(label("grant_label", tr("Allow")), role: .permission) { answer(true) }
        alert.button(label("deny_label", tr("Don’t Allow")), role: .cancel) { answer(false) }
        let window = alert.show()
        questions[handle] = window
        closable(handle) { [weak self] in self?.questions[handle]?.close(); answer(false) }
    }
}
