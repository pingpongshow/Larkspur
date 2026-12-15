import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Asks for the password of the keyring when it did not open with the login: after an
/// automatic login, or if the password was changed elsewhere. The keyring looks for whoever
/// has this name on the bus. What is typed goes there encrypted, as others may listen.
final class KeyringQuestions {
    static let shared = KeyringQuestions()
    private static let name = "org.gnome.keyring.SystemPrompter", path = "/org/gnome/keyring/Prompter"
    private static let mine = "org.gnome.keyring.internal.Prompter", theirs = "org.gnome.keyring.internal.Prompter.Callback"

    /// One that asks. It may ask several times, such as after a wrong password.
    private final class Guest {
        let sender: String, path: String, exchange: SecretExchange
        var facts: [String: BusValue] = [:], window: KeyringWindow?, isWaiting = true, hasReceived = false
        init(_ sender: String, _ path: String, _ exchange: SecretExchange) { (self.sender, self.path, self.exchange) = (sender, path, exchange) }
    }
    private var guests: [Guest] = [], watch: Bus.Subscription?

    func start() {
        guard SecretExchange.isThere else { return }
        Bus.session.offer(Self.path) { [unowned self] in handle($0, $1) }
        Bus.session.claim(Self.name)
        watch = Bus.session.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [unowned self] signal in
            if let gone = signal.arguments.first?.string, signal.arguments.last?.string == "" { for g in guests where g.sender == gone { leave(g) } }
        }
    }
    private func handle(_ call: BusMessage, _ reply: Bus.Reply) -> Bool {
        guard call.interface == Self.mine, let path = call.arguments.first?.string else { return false }
        let guest = guests.first { $0.sender == call.sender && $0.path == path }
        func refuse(_ why: String) { reply.refuse("org.freedesktop.DBus.Error.Failed", why) }
        switch call.member {
        case "BeginPrompting":
            guard guest == nil, guests.count < 20, let exchange = SecretExchange() else { refuse("Not possible now"); return true }
            guests.append(Guest(call.sender, path, exchange))
            reply.answer()
            next()
        case "PerformPrompt" where call.arguments.count == 4:
            guard let guest, !guest.isWaiting, guest.window?.isBusy != false else { refuse("Not its turn"); return true }
            guest.facts.merge(call.arguments[2].dictionary) { $1 }
            guard guest.exchange.receive(call.arguments[3].string ?? "") else { refuse("What came can't be read"); return true }
            guest.hasReceived = true
            reply.answer()
            ask(guest, password: call.arguments[1].string == "password")
        case "StopPrompting":
            reply.answer()
            guard let guest else { return true }
            Bus.session.call(guest.sender, guest.path, Self.theirs, "PromptDone") { _ in }
            leave(guest)
        default: return false
        }
        return true
    }
    private func leave(_ guest: Guest) {
        guest.window?.close()
        guests.removeAll { $0 === guest }
        next()
    }
    /// One after the other.
    private func next() {
        guard let first = guests.first, first.isWaiting else { return }
        first.isWaiting = false
        tell(first, "", nil)
    }
    private func tell(_ guest: Guest, _ answer: String, _ secret: String?, choice: Bool? = nil) {
        guard let letter = guest.hasReceived ? guest.exchange.send(secret) : guest.exchange.begin() else { return leave(guest) }
        // The other side takes each value out of two wrappings.
        func fact(_ name: String, _ value: BusValue) -> BusValue { .entry(.string(name), .variant(.variant(value))) }
        var facts = choice.map { [fact("choice-chosen", .bool($0))] } ?? []
        // Without any it asks whether everything shall be kept unencrypted.
        if let secret, !secret.isEmpty { facts.append(fact("password-strength", .int32(Int32(min(secret.count, 100))))) }
        Bus.session.call(guest.sender, guest.path, Self.theirs, "PromptReady", [.string(answer), .array("{sv}", facts), .string(letter)]) { [weak self, weak guest] in
            if case .failure = $0, let self, let guest { leave(guest) }
        }
    }
    private func ask(_ guest: Guest, password: Bool) {
        let text = KeyringWindow.Text(guest.facts, password: password)
        if let window = guest.window, window.isLike(text) { return window.again(text) }
        guest.window?.close()
        guest.window = KeyringWindow(text) { [weak self, weak guest] answer in
            guard let self, let guest else { return }
            switch answer {
            case .yes(let secret, let choice): tell(guest, "yes", secret, choice: choice)
            case .no: tell(guest, "no", nil)
            }
        }
    }
}

/// The question itself. It stays until whoever asked is content or it is cancelled.
final class KeyringWindow {
    enum Answer { case yes(String?, Bool?), no }
    struct Text: Equatable {
        var title = "", message = "", warning = "", choice = "", yes = "", no = ""
        var isChosen = false, isNew = false, wantsPassword = false
        init(_ facts: [String: BusValue], password: Bool) {
            func text(_ name: String) -> String { String((facts[name]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)) }
            (title, message, warning) = (text("message"), text("description"), text("warning"))
            // Says less than what comes below it.
            if title.isEmpty || title == "Authentication required" { title = text("title").isEmpty ? tr("A password is needed") : text("title") }
            (title, message) = (Self.simple(title), Self.simple(message))
            (choice, yes, no) = (text("choice-label"), Self.plain(text("continue-label")), Self.plain(text("cancel-label")))
            (isChosen, isNew, wantsPassword) = (facts["choice-chosen"]?.bool == true, password && facts["password-new"]?.bool == true, password)
            if yes.isEmpty { yes = tr("Continue") }
            if no.isEmpty { no = tr("Cancel") }
        }
        /// The keyring speaks of itself. People know it as the place where their passwords are. What isn't known stays as it is.
        static func simple(_ s: String) -> String {
            let words = s.split(omittingEmptySubsequences: false) { "'\"“”‘’".contains($0) }
            switch s {
            case "Choose password for new keyring", "New Keyring Password": return tr("Choose a password for your saved passwords")
            case "Unlock Login Keyring", "Unlock Keyring", "Enter password to unlock your login keyring": return tr("Unlock your saved passwords")
            case "Change Keyring Password": return tr("Change the password of your saved passwords")
            case "Store passwords unencrypted?": return tr("Keep your passwords without protection?")
            case "The login keyring did not get unlocked when you logged into your computer.": return tr("They did not open when you logged in. Enter the password of your account.")
            case "The password you use to log in to your computer no longer matches that of your login keyring.": return tr("The password of your account was changed, theirs was not. Enter the one you had before.")
            case let s where s.hasPrefix("By choosing to use a blank password"): return tr("Everybody who gets to your files could read them.")
            case let s where s.hasPrefix("An application wants to create a new keyring called"): return tr("An app wants to keep something secret for you. From now on this password opens what apps keep.")
            case let s where s.hasPrefix("An application wants access to the keyring") && words.count > 2 && s.hasSuffix("but it is locked"):
                return ["login", "Login", "Default keyring", "Default Keyring"].contains(words[1]) ? tr("An app needs one of them.") : tr("An app needs one of those in “\(words[1])”.")
            default: return s
            }
        }
        /// Others mark the letter for the keyboard.
        static func plain(_ s: String) -> String { s.replacingOccurrences(of: "_", with: "") }
        var hint: String { [warning, message].filter { !$0.isEmpty }.joined(separator: "\n") }
    }
    private var text: Text, answer: (Answer) -> Void, alert: Alert, window: Window?
    private let field = TextField(placeholder: tr("Password"), isSecure: true), repeated = TextField(placeholder: tr("Once More"), isSecure: true)
    private var box: Checkbox?
    private(set) var isBusy = false

    init(_ text: Text, _ answer: @escaping (Answer) -> Void) {
        (self.text, self.answer, alert) = (text, answer, Alert(text.title, message: text.hint, style: .locked))
        var parts: [View] = []
        (field.accessibilityLabel, repeated.accessibilityLabel) = (tr("Password"), tr("Once More"))
        if text.wantsPassword { parts.append(field) }
        if text.isNew { parts.append(repeated) }
        if !text.choice.isEmpty { let b = Checkbox(text.choice, state: text.isChosen ? .on : .off); box = b; parts.append(b) }
        if !parts.isEmpty { alert.extra = parts.count == 1 ? parts[0] : Stack(.vertical, spacing: 8, alignment: .fill, parts) }
        alert.button(text.yes, staysOpen: true) { [weak self] in self?.accept() }
        alert.button(text.no, role: .cancel) { [weak self] in self?.window = nil; self?.answer(.no) }
        window = alert.show()
        if text.wantsPassword { window?.focus(field) }
    }
    private func accept() {
        guard !isBusy else { return }
        if text.isNew, field.text != repeated.text {
            repeated.text = ""
            alert.setMessage(tr("The passwords are not the same.") + "\n" + text.message)
            Sound.alert()
            window?.focus(repeated)
            return
        }
        setBusy(true)
        let secret = text.wantsPassword ? field.text : nil
        (field.text, repeated.text) = ("", "")
        answer(.yes(secret, box.map { $0.state == .on }))
    }
    private func setBusy(_ busy: Bool) {
        isBusy = busy
        (field.isEnabled, repeated.isEnabled) = (!busy, !busy)
        alert.setReady(!busy)
    }
    /// The same question again, mostly because the password was wrong.
    func isLike(_ other: Text) -> Bool {
        window != nil && (text.title, text.choice, text.yes, text.no, text.isNew, text.wantsPassword) == (other.title, other.choice, other.yes, other.no, other.isNew, other.wantsPassword)
    }
    func again(_ new: Text) {
        text = new
        setBusy(false)
        alert.setMessage(new.hint)
        if !new.warning.isEmpty { Sound.alert() }
        window?.focus(field)
    }
    func close() { (field.text, repeated.text) = ("", ""); window?.close(); window = nil }
}

/// Agrees on a key with the other side, and encrypts with it. The keyring's own library does
/// it, in its part that has no windows. It is there wherever the keyring is.
final class SecretExchange {
    private typealias Text = UnsafeMutablePointer<CChar>
    private struct Library {
        let make: @convention(c) (UnsafePointer<CChar>?) -> OpaquePointer?
        let begin: @convention(c) (OpaquePointer) -> Text?
        let receive: @convention(c) (OpaquePointer, UnsafePointer<CChar>) -> Int32
        let send: @convention(c) (OpaquePointer, UnsafePointer<CChar>?, Int) -> Text?
        let drop: @convention(c) (OpaquePointer) -> Void, free: @convention(c) (UnsafeMutableRawPointer?) -> Void
        init?() {
            guard let handle = dlopen("libgcr-base-3.so.1", RTLD_NOW | RTLD_LOCAL) else { return nil }
            func find<T>(_ name: String, _: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: T.self) } }
            guard let make = find("gcr_secret_exchange_new", (@convention(c) (UnsafePointer<CChar>?) -> OpaquePointer?).self),
                  let begin = find("gcr_secret_exchange_begin", (@convention(c) (OpaquePointer) -> Text?).self),
                  let receive = find("gcr_secret_exchange_receive", (@convention(c) (OpaquePointer, UnsafePointer<CChar>) -> Int32).self),
                  let send = find("gcr_secret_exchange_send", (@convention(c) (OpaquePointer, UnsafePointer<CChar>?, Int) -> Text?).self),
                  let drop = find("g_object_unref", (@convention(c) (OpaquePointer) -> Void).self),
                  let free = find("g_free", (@convention(c) (UnsafeMutableRawPointer?) -> Void).self) else { return nil }
            (self.make, self.begin, self.receive, self.send, self.drop, self.free) = (make, begin, receive, send, drop, free)
        }
    }
    private static let library = Library()
    static var isThere: Bool { library != nil }
    private let library: Library, object: OpaquePointer

    init?() {
        guard let library = Self.library, let object = library.make(nil) else { return nil }
        (self.library, self.object) = (library, object)
    }
    deinit { library.drop(object) }
    private func take(_ text: Text?) -> String? { defer { library.free(text) }; return text.map { String(cString: $0) } }
    func begin() -> String? { take(library.begin(object)) }
    func receive(_ letter: String) -> Bool { library.receive(object, letter) != 0 }
    func send(_ secret: String?) -> String? { take(secret.map { library.send(object, $0, -1) } ?? library.send(object, nil, -1)) }
}
