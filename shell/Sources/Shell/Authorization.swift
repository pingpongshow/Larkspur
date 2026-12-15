import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Asks for a password when something needs an administrator, for all apps.
/// The system (polkit) decides when that is so. The password goes only to the
/// system's own helper, which checks it, and is kept nowhere.
final class Authorization {
    static let shared = Authorization()
    private static let name = "org.freedesktop.PolicyKit1", authority = "/org/freedesktop/PolicyKit1/Authority"
    private static let path = "/org/larkspur/Authorization", agent = "org.freedesktop.PolicyKit1.AuthenticationAgent"

    /// Somebody who may allow it.
    struct Person: Equatable {
        var login: String, name: String
        init?(uid: Int) {
            guard let entry = getpwuid(uid_t(uid)) else { return nil }
            login = String(cString: entry.pointee.pw_name)
            let full = String(cString: entry.pointee.pw_gecos).split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            name = full.isEmpty ? login : full
        }
        init(login: String, name: String) { (self.login, self.name) = (login, name) }
    }
    private struct Request {
        var message: String, cookie: String, people: [Person], reply: Bus.Reply
    }
    private var waiting: [Request] = [], current: (request: Request, prompt: PasswordPrompt)?
    private var watch: Bus.Subscription?

    func start() {
        Bus.system.offer(Self.path) { [unowned self] in handle($0, $1) }
        // The service ends when nobody needs it, and has to be told again.
        watch = Bus.system.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [unowned self] signal in
            if signal.arguments.first?.string == Self.name, signal.arguments.last?.string?.isEmpty == false { register() }
        }
        register()
    }
    private func register() {
        if let id = ProcessInfo.processInfo.environment["XDG_SESSION_ID"], !id.isEmpty { return register(session: id) }
        // A service of the user belongs to the session that is at the screen.
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1/user/self", "org.freedesktop.DBus.Properties", "Get",
                        [.string("org.freedesktop.login1.User"), .string("Display")]) { [self] in
            if case .success(let values) = $0, case .structure(let display)? = values.first?.plain, let id = display.first?.string, !id.isEmpty { register(session: id) }
        }
    }
    private func register(session: String) {
        let subject = BusValue.structure([.string("unix-session"), .array("{sv}", [.entry(.string("session-id"), .variant(.string(session)))])])
        let language = ProcessInfo.processInfo.environment["LANG"] ?? "C.UTF-8"
        Bus.system.call(Self.name, Self.authority, "org.freedesktop.PolicyKit1.Authority", "RegisterAuthenticationAgent", [subject, .string(language), .string(Self.path)], timeout: 10) {
            if case .failure(let error) = $0 { FileHandle.standardError.write(Data("Passwords cannot be asked for: \(error.message)\n".utf8)) }
        }
    }

    private func handle(_ call: BusMessage, _ reply: Bus.Reply) -> Bool {
        guard call.interface == Self.agent else { return false }
        switch call.member {
        case "BeginAuthentication" where call.arguments.count == 6:
            let people = call.arguments[5].items.compactMap { identity -> Person? in
                guard case .structure(let parts) = identity, parts.count == 2, parts[0].string == "unix-user", let uid = parts[1].dictionary["uid"]?.int else { return nil }
                return Person(uid: uid)
            }
            guard !people.isEmpty else { reply.refuse(Self.name + ".Error.Failed", "Nobody may allow it"); return true }
            waiting.append(Request(message: Self.question(for: call.arguments[0].string ?? "") ?? call.arguments[1].string ?? "", cookie: call.arguments[4].string ?? "", people: people, reply: reply))
            next()
        case "CancelAuthentication":
            let cookie = call.arguments.first?.string
            waiting.removeAll { $0.cookie == cookie }
            if let current, current.request.cookie == cookie { current.prompt.close(); self.current = nil; next() }
            reply.answer()
        default: return false
        }
        return true
    }

    /// The services describe what they are asked for in the words of their
    /// makers. These are the ones that people meet.
    static func question(for action: String) -> String? {
        let known = [
            ("org.freedesktop.timedate1.set-timezone", tr("A password is needed to change the time zone.")), ("org.freedesktop.timedate1.", tr("A password is needed to change the clock.")),
            ("org.freedesktop.hostname1.", tr("A password is needed to rename this computer.")), ("org.freedesktop.locale1.", tr("A password is needed to change the language of this computer.")),
            ("org.freedesktop.accounts.change-own-", tr("A password is needed to change your account.")), ("org.freedesktop.accounts.", tr("A password is needed to change the users of this computer.")),
            ("org.larkspur.login.automatic", tr("A password is needed to change who is logged in automatically.")),
            ("org.freedesktop.NetworkManager.", tr("A password is needed to change the network settings.")), ("org.freedesktop.udisks2.", tr("A password is needed to change a disk.")),
            ("org.freedesktop.login1.reboot", tr("A password is needed to restart although others use this computer.")), ("org.freedesktop.login1.power-off", tr("A password is needed to shut down although others use this computer.")),
        ]
        return known.first { action.hasPrefix($0.0) }?.1
    }

    /// One question at a time.
    private func next() {
        guard current == nil, !waiting.isEmpty else { return }
        let request = waiting.removeFirst()
        let prompt = PasswordPrompt(request.message, cookie: request.cookie, people: Self.order(request.people, me: NSUserName())) { [unowned self] allowed in
            if allowed { request.reply.answer() } else { request.reply.refuse(Self.name + ".Error.Cancelled", "The user said no") }
            current = nil
            next()
        }
        current = (request, prompt)
        prompt.show()
    }
    /// Whoever is at the computer comes first.
    static func order(_ people: [Person], me: String) -> [Person] {
        people.filter { $0.login == me } + people.filter { $0.login != me }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The question itself. It stays until the password is right or it is cancelled.
private final class PasswordPrompt {
    private let message: String, cookie: String, people: [Authorization.Person], done: (Bool) -> Void
    private var window: Window?, checker: PasswordChecker?, person: Authorization.Person, isOver = false
    private let field = TextField(placeholder: tr("Password"), isSecure: true)
    private var alert: Alert!

    init(_ message: String, cookie: String, people: [Authorization.Person], _ done: @escaping (Bool) -> Void) {
        (self.message, self.cookie, self.people, self.done, person) = (message, cookie, people, done, people[0])
    }
    func show() {
        alert = Alert(message, message: hint, style: .locked)
        field.accessibilityLabel = tr("Password")
        if people.count > 1 {
            let who = PopUpButton(people.map(\.name), selected: 0) { [unowned self] i in
                person = people[i]
                field.text = ""
                alert.setMessage(hint)
                window?.focus(field)
            }
            who.accessibilityLabel = tr("Administrator")
            alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [who, field])
        } else { alert.extra = field }
        alert.button(tr("Allow"), staysOpen: true) { [unowned self] in check() }
        alert.button(tr("Cancel"), role: .cancel) { [unowned self] in end(false) }
        window = alert.show()
        window?.focus(field)
    }
    private var hint: String { person.login == NSUserName() ? tr("Enter your password to allow this.") : tr("Enter the password of \(person.name) to allow this.") }

    private func check() {
        guard checker == nil else { return }
        setBusy(true)
        let password = field.text
        checker = PasswordChecker(person.login, cookie: cookie, password: password) { [weak self] result in
            guard let self, !isOver else { return }
            checker = nil
            switch result {
            case .right: window?.close(); end(true)
            case .wrong(let reason):
                setBusy(false)
                field.text = ""
                alert.setMessage(reason ?? tr("The password is not right. Try again."))
                Sound.alert()
                window?.focus(field)
            }
        }
    }
    private func setBusy(_ busy: Bool) {
        field.isEnabled = !busy
        alert.setReady(!busy)
    }
    private func end(_ allowed: Bool) {
        guard !isOver else { return }
        isOver = true
        checker?.stop()
        field.text = ""
        done(allowed)
    }
    /// Whoever wanted it does not any more.
    func close() { isOver = true; checker?.stop(); window?.close() }
}

/// Talks to the helper of polkit, which asks the system's sign-in rules (PAM).
final class PasswordChecker {
    enum Result: Equatable { case right, wrong(String?) }
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data(), password: String?, reason: String?, done: ((Result) -> Void)?

    /// What the helper says, a line at a time.
    enum Line: Equatable {
        case question, remark(String), success, failure, other
        init(_ text: String) {
            if text.hasPrefix("PAM_PROMPT_ECHO_OFF") || text.hasPrefix("PAM_PROMPT_ECHO_ON") { self = .question }
            else if text.hasPrefix("PAM_ERROR_MSG ") { self = .remark(Self.plain(text.dropFirst(14))) }
            else if text == "SUCCESS" { self = .success }
            else if text == "FAILURE" { self = .failure }
            else { self = .other }
        }
        /// It writes special characters as in C.
        static func plain(_ s: Substring) -> String {
            var bytes: [UInt8] = [], rest = Array(s.utf8)[...]
            while let c = rest.popFirst() {
                guard c == UInt8(ascii: "\\"), let next = rest.first else { bytes.append(c); continue }
                let digits = rest.prefix(3).prefix { (48...55).contains($0) }
                if !digits.isEmpty { bytes.append(UInt8(truncatingIfNeeded: digits.reduce(0) { $0 * 8 + Int($1) - 48 })); rest = rest.dropFirst(digits.count) }
                else { bytes.append(next == UInt8(ascii: "n") || next == UInt8(ascii: "t") ? 32 : next); rest = rest.dropFirst() }
            }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    init(_ login: String, cookie: String, password: String, _ done: @escaping (Result) -> Void) {
        (self.password, self.done) = (password, done)
        let places = ["/usr/lib/polkit-1/polkit-agent-helper-1", "/usr/libexec/polkit-agent-helper-1"]
        var helper = places.first { FileManager.default.isExecutableFile(atPath: $0) } ?? places[0]
        let environment = ProcessInfo.processInfo.environment
        if environment["LARKSPUR_DEBUG"] != nil, let test = environment["LARKSPUR_PASSWORD_HELPER"] { helper = test }
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = [login]
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { end(.wrong(tr("Passwords cannot be checked on this computer."))); return }
        Application.shared.loop.whenReadable(output.fileHandleForReading.fileDescriptor) { [weak self] in self?.read() }
        send(cookie)
    }
    private func send(_ line: String) { try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) }
    private func read() {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let count = Foundation.read(output.fileHandleForReading.fileDescriptor, &bytes, bytes.count)
        guard count > 0 else { return end(.wrong(reason)) }
        buffer.append(contentsOf: bytes[..<count])
        while done != nil, let i = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...i)
            switch Line(line) {
            // A second question, for a new password or a code, has no answer here.
            case .question: if let password { self.password = nil; send(password) } else { end(.wrong(tr("This account needs more than a password."))) }
            case .remark(let text): reason = text
            case .success: end(.right)
            case .failure: end(.wrong(reason))
            case .other: break
            }
        }
    }
    private func end(_ result: Result) {
        guard let done else { return }
        stop()
        // Never within the call that started it.
        Application.shared.loop.schedule(after: 0) { done(result) }
    }
    func stop() {
        guard done != nil else { return }
        (done, password) = (nil, nil)
        Application.shared.loop.stopReading(output.fileHandleForReading.fileDescriptor)
        // Without an answer it ends by itself; it belongs to root, so it could not be stopped.
        try? input.fileHandleForWriting.close()
    }
}
