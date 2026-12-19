import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// What apps have to ask for, and a person answers: to show the screen to others,
/// to control the computer from afar, and to use the camera or the microphone. They
/// ask over the desktop portal, as browsers and apps in containers do.
final class SharePortal {
    static let shared = SharePortal()
    private static let portal = "org.freedesktop.impl.portal.desktop.larkspur", path = "/org/freedesktop/portal/desktop"
    private static let cast = "org.freedesktop.impl.portal.ScreenCast", remote = "org.freedesktop.impl.portal.RemoteDesktop", access = "org.freedesktop.impl.portal.Access", background = "org.freedesktop.impl.portal.Background", tool = "org.larkspur.Sharing", toolPath = "/org/larkspur/Sharing"
    private final class Session {
        let handle: String, app: String
        var kinds: UInt32 = 1, showsPointer = false, id: UInt32 = 0, reply: Bus.Reply?, isOn = false
        /// One that may also use the keyboard and the pointer, and which of them.
        let isRemote: Bool
        var devices: UInt32 = Devices.all
        /// How long the answer may be kept, and the screen it was the last time.
        var persistence: UInt32 = 0, restore: String?
        /// What is shown, and how large the app sees it.
        var screen = "", node: UInt32 = 0, width = 0, height = 0
        /// What the app holds down now, let go of when it ends.
        var keys: Set<UInt32> = [], symbols: Set<UInt32> = [], buttons: Set<UInt32> = []
        init(_ handle: String, _ app: String, isRemote: Bool) { (self.handle, self.app, self.isRemote) = (handle, app, isRemote) }
    }
    private enum Devices { static let keyboard: UInt32 = 1, pointer: UInt32 = 2, all = keyboard | pointer }
    /// Where the apps let control the computer without asking are kept, for Settings to show.
    static let store = "org.freedesktop.impl.portal.PermissionStore", storePath = "/org/freedesktop/impl/portal/PermissionStore", storeTable = "larkspur", storeID = "remote-control"
    /// What an app is given to come back with, naming the screen.
    private static let restoreVendor = "larkspur", restoreVersion: UInt32 = 1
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
            switch a.first?.string {
            case Self.cast: all = ["AvailableSourceTypes": .uint32(3), "AvailableCursorModes": .uint32(3), "version": .uint32(3)]
            case Self.remote: all = ["AvailableDeviceTypes": .uint32(Devices.all), "version": .uint32(1)]
            case Self.access, Self.background: all = ["version": .uint32(1)]
            default: return false
            }
            if call.member == "GetAll" { reply.answer([.array("{sv}", all.map { .entry(.string($0), .variant($1)) })]) }
            else if a.count > 1, let value = all[a[1].string ?? ""] { reply.answer([.variant(value)]) } else { return false }
        case (Self.cast, "CreateSession"), (Self.remote, "CreateSession"):
            guard a.count == 4, let handle = a[1].string, let app = a[2].string else { return false }
            sessions[handle] = Session(handle, app, isRemote: call.interface == Self.remote)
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
            // The pointer lands on a screen; a window may move away under it.
            if session.isRemote { session.kinds = 1 }
            if case .uint32(let mode)? = options["cursor_mode"] { session.showsPointer = mode == 2 }
            reply.answer([.uint32(0), Self.nothing])
        case (Self.remote, "SelectDevices"):
            guard a.count == 4, let session = sessions[a[1].string ?? ""], session.isRemote else { reply.answer([.uint32(2), Self.nothing]); return true }
            let options = a[3].dictionary
            if case .uint32(let devices)? = options["types"] { session.devices = devices & Devices.all }
            if case .uint32(let mode)? = options["persist_mode"] { session.persistence = min(mode, 2) }
            if let restore = options["restore_data"]?.plain.items, restore.count == 3, restore[0].string == Self.restoreVendor,
               case .uint32(Self.restoreVersion) = restore[1], let screen = restore[2].string { session.restore = screen }
            reply.answer([.uint32(0), Self.nothing])
        case (Self.cast, "Start"), (Self.remote, "Start"):
            guard a.count == 5, let session = sessions[a[1].string ?? ""], session.isRemote == (call.interface == Self.remote), session.reply == nil, !session.isOn else { reply.answer([.uint32(2), Self.nothing]); return true }
            last &+= 1
            (session.id, session.reply) = (last, reply)
            closable(a[0].string) { [weak self, weak session] in if let session { self?.end(session.handle) } }
            let id = last
            // An app let control the computer without asking comes back to the same screen.
            mayRestore(session) { [weak self] in
                guard let self, self.sessions[session.handle] === session, session.id == id else { return }
                if !$0 { session.restore = nil }
                waiting.append(id)
                share()
                // The program may be missing, or the screen is locked.
                Application.shared.loop.schedule(after: 20) { [weak self] in if self?.waiting.contains(id) == true { self?.refuse(id) } }
            }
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
        case (Self.remote, let member) where member.hasPrefix("Notify"):
            reply.answer()
            if a.count >= 2, let session = sessions[a[0].string ?? ""] { control(session, member, a[1].dictionary, Array(a.dropFirst(2))) }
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
        letGo(session)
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
                // Whether it also controls the computer, may be let do that without asking the next
                // time, and the screen it was let see before.
                reply.answer([.uint32(id), .string(Self.name(session.app)), .uint32(session.kinds), .bool(session.showsPointer),
                              .bool(session.isRemote), .bool(session.isRemote && session.persistence > 0 && !session.app.isEmpty), .string(session.restore ?? "")])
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
            guard a.count == 7, case .uint32(let node) = a[1], case .int32(let w) = a[2], case .int32(let h) = a[3], case .uint32(let kind) = a[4],
                  let screen = a[5].string, let remember = a[6].bool else { return refuse(id) == () }
            let facts: [BusValue] = [.entry(.string("size"), .variant(.structure([.int32(w), .int32(h)]))), .entry(.string("source_type"), .variant(.uint32(kind)))]
            (session.isOn, session.screen, session.node, session.width, session.height) = (true, screen, node, Int(w), Int(h))
            var results: [BusValue] = [.entry(.string("streams"), .variant(.array("(ua{sv})", [.structure([.uint32(node), .array("{sv}", facts)])])))]
            if session.isRemote {
                results.append(.entry(.string("devices"), .variant(.uint32(session.devices))))
                if remember, session.persistence > 0, !session.app.isEmpty, !screen.isEmpty {
                    results.append(.entry(.string("persist_mode"), .variant(.uint32(session.persistence))))
                    results.append(.entry(.string("restore_data"), .variant(.structure([.string(Self.restoreVendor), .uint32(Self.restoreVersion), .variant(.string(screen))]))))
                    allow(session.app, session.persistence == 2)
                } else if !remember, !session.app.isEmpty { forget(session.app) }
            }
            session.reply?.answer([.uint32(0), .array("{sv}", results)])
            session.reply = nil
        case "Refused": refuse(id)
        case "Stopped":
            letGo(session)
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

    // MARK: Control from afar

    /// Apps that may come back without asking while they run. Those let do so until the user
    /// says no are kept for Settings. Apps not in a container can't be told apart, so they always ask.
    private var allowedWhileRunning: Set<String> = []

    private func mayRestore(_ session: Session, _ answer: @escaping (Bool) -> Void) {
        guard session.isRemote, session.restore != nil, session.persistence > 0, !session.app.isEmpty else { return answer(false) }
        if allowedWhileRunning.contains(session.app) { return answer(true) }
        Bus.session.call(Self.store, Self.storePath, Self.store, "Lookup", [.string(Self.storeTable), .string(Self.storeID)]) { result in
            guard case .success(let a) = result, let apps = a.first?.dictionary else { return answer(false) }
            answer(apps[session.app]?.items.first?.string == "yes")
        }
    }
    private func allow(_ app: String, _ isLasting: Bool) {
        guard isLasting else { allowedWhileRunning.insert(app); return }
        Bus.session.call(Self.store, Self.storePath, Self.store, "SetPermission", [.string(Self.storeTable), .bool(true), .string(Self.storeID), .string(app), .array("s", [.string("yes")])]) { _ in }
    }
    private func forget(_ app: String) {
        allowedWhileRunning.remove(app)
        Bus.session.call(Self.store, Self.storePath, Self.store, "DeletePermission", [.string(Self.storeTable), .string(Self.storeID), .string(app)]) { _ in }
    }

    /// What the app does with the keyboard and the pointer, once the user let it.
    private func control(_ session: Session, _ member: String, _ options: [String: BusValue], _ a: [BusValue]) {
        guard session.isRemote, session.isOn, let server else { return }
        let pointer = session.devices & Devices.pointer != 0, keyboard = session.devices & Devices.keyboard != 0
        func number(_ i: Int) -> Double? { a.count > i ? a[i].number : nil }
        func pressed(_ i: Int) -> Bool? { a.count > i ? a[i].int.map { $0 == 1 } : nil }
        switch member {
        case "NotifyPointerMotion" where pointer:
            guard let dx = number(0), let dy = number(1), dx.isFinite, dy.isFinite else { return }
            server.remote(.move(dx: dx, dy: dy))
        case "NotifyPointerMotionAbsolute" where pointer:
            guard case .uint32(let stream)? = a.first, stream == session.node, let x = number(1), let y = number(2), x.isFinite, y.isFinite else { return }
            server.remote(.point(screen: session.screen, x: x, y: y, width: session.width, height: session.height))
        case "NotifyPointerButton" where pointer:
            guard let button = a.first?.int, (0x110...0x11f).contains(button), let down = pressed(1) else { return }
            let code = UInt32(button)
            guard down ? session.buttons.insert(code).inserted : session.buttons.remove(code) != nil else { return }
            server.remote(.button(code, pressed: down))
        case "NotifyPointerAxis" where pointer:
            guard let dx = number(0), let dy = number(1), dx.isFinite, dy.isFinite else { return }
            server.remote(.scroll(dx: min(max(dx, -2000), 2000), dy: min(max(dy, -2000), 2000), finished: options["finish"]?.bool ?? false))
        case "NotifyPointerAxisDiscrete" where pointer:
            guard let axis = a.first?.int, let steps = a.count > 1 ? a[1].int : nil, steps != 0 else { return }
            let n = Int32(clamping: steps)
            server.remote(axis == 1 ? .steps(x: n, y: 0) : .steps(x: 0, y: n))
        case "NotifyKeyboardKeycode" where keyboard:
            guard let key = a.first?.int, (1..<0x300).contains(key), let down = pressed(1) else { return }
            let code = UInt32(key)
            guard down ? session.keys.insert(code).inserted : session.keys.remove(code) != nil else { return }
            server.remote(.key(code, isSymbol: false, pressed: down))
        case "NotifyKeyboardKeysym" where keyboard:
            guard let symbol = a.first?.int, symbol > 0, symbol <= 0x1ffffff, let down = pressed(1) else { return }
            let code = UInt32(symbol)
            guard down ? session.symbols.insert(code).inserted : session.symbols.remove(code) != nil else { return }
            server.remote(.key(code, isSymbol: true, pressed: down))
        default: break
        }
    }
    /// Nothing the app held down stays down after it.
    private func letGo(_ session: Session) {
        guard let server else { return }
        for key in session.keys { server.remote(.key(key, isSymbol: false, pressed: false)) }
        for symbol in session.symbols { server.remote(.key(symbol, isSymbol: true, pressed: false)) }
        for button in session.buttons { server.remote(.button(button, pressed: false)) }
        (session.keys, session.symbols, session.buttons) = ([], [], [])
    }
}
