import Foundation
import LarkspurBooks
import LarkspurData
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

/// Adding and changing accounts.
enum AccountSheet {
    private struct Typed { var name = NSFullUserName(), email = "", password = "", imap: Server?, smtp: Server?; var address: Address { Address(name: name, email: email) } }
    private static var on: Window? { SettingsWindow.window?.isKey == true ? SettingsWindow.window : MailWindow.current?.window }
    private static let hello = "Enter your address, and its servers are found by themselves."

    static func add() { ask(Typed()) }
    private static func ask(_ typed: Typed, problem: String? = nil, offersServers: Bool = false) {
        let name = TextField(typed.name, placeholder: "Your Name"), email = TextField(typed.email, placeholder: "name@example.org"), password = TextField(typed.password, placeholder: "Password", isSecure: true)
        (name.accessibilityLabel, email.accessibilityLabel, password.accessibilityLabel) = ("Your Name", "Email Address", "Password")
        let alert = Alert("Add a Mail Account", message: problem ?? hello, style: problem == nil ? .message : .warning)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, email, password])
        func now() -> Typed { var t = typed; (t.name, t.email, t.password) = (name.text.trimmingCharacters(in: .whitespaces), email.text.trimmingCharacters(in: .whitespaces), password.text); return t }
        alert.button("Add") { look(now()) }
        if offersServers { alert.button("Enter Servers…") { let t = now(); later { servers(t) } } }
        alert.button("Cancel", role: .cancel)
        var hinted = ""
        func check() {
            let s = AddressField.isValid(Address(email: email.text.trimmingCharacters(in: .whitespaces))) ? Finder.service(email.text.trimmingCharacters(in: .whitespaces)) : nil, hint = s?.hint ?? ""
            if hint != hinted { hinted = hint; alert.setMessage(hint.isEmpty ? problem ?? hello : hint) }
            alert.setReady(AddressField.isValid(now().address) && !password.text.isEmpty && s?.isClosed != true)
        }
        for f in [name, email, password] { f.onChange = { _ in check() } }
        alert.show(on: on).focus(typed.email.isEmpty ? (typed.name.isEmpty ? name : email) : password)
        check()
    }
    private static func later(_ f: @escaping () -> Void) { Application.shared.loop.schedule(after: 0.3, f) }
    /// For servers that nobody knows about.
    private static func servers(_ typed: Typed, problem: String? = nil) {
        let host = typed.email.split(separator: "@").last.map(String.init) ?? ""
        let i = typed.imap ?? Server(host: "imap." + host, port: 993, safety: .tls, user: typed.email), s = typed.smtp ?? Server(host: "smtp." + host, port: 465, safety: .tls, user: typed.email)
        let a = ServerFields("Incoming (IMAP)", i, [993, 143, 143]), b = ServerFields("Outgoing (SMTP)", s, [465, 587, 25])
        let alert = Alert("Servers of “\(typed.email)”", message: problem ?? "Your provider or your administrator can tell you these.", style: problem == nil ? .message : .warning)
        alert.extra = Stack(.vertical, spacing: 12, alignment: .fill, [a, b])
        alert.button("Add") {
            var t = typed
            (t.imap, t.smtp) = (a.server, b.server)
            look(t)
        }.button("Cancel", role: .cancel)
        for f in [a, b] { f.onChange = { alert.setReady(a.isReady && b.isReady) } }
        alert.show(on: on).focus(a.host)
        alert.setReady(a.isReady && b.isReady)
    }
    private static func look(_ t: Typed) {
        guard !Post.shared.accounts.contains(where: { $0.email.lowercased() == t.email.lowercased() }) else { Alert("This account is here already.", message: t.email).show(on: on); return }
        let busy = Alert("Looking for the mail of “\(t.email)”…", message: t.imap?.host ?? "This can take a moment.")
        busy.extra = Stack(.horizontal, [Spacer(), Spinner(), Spacer()])
        var isCancelled = false
        busy.button("Cancel", role: .cancel) { isCancelled = true }
        let window = busy.show(on: on)
        Application.shared.loop.inBackground({ () -> Result<MailAccount, MailProblem> in
            var problem: MailProblem?
            let given = t.imap.flatMap { i in t.smtp.map { s in [(i, s, t.email.split(separator: "@").last.map(String.init) ?? i.host, true)] } } ?? Finder.find(t.email).map { ($0.imap, $0.smtp, $0.title, $0.keepsSent) }
            for (i, s, title, keeps) in given {
                do {
                    let (i, s) = try Finder.check(i, s, password: t.password)
                    var a = MailAccount(title: title, name: t.name, email: t.email, imap: i, smtp: s)
                    a.keepsSent = keeps
                    // It is asked for again at every start, so there is no use in going on without it.
                    guard Keyring.keep(t.password, of: "mail:" + a.id, name: "Mail: " + t.email) else { return .failure(MailProblem(.other, "The password could not be kept in your keyring.")) }
                    return .success(a)
                } catch let p as MailProblem {
                    if p.kind == .password { return .failure(p) }
                    if problem == nil { problem = p }
                } catch {}
            }
            return .failure(problem ?? MailProblem(.other, "Nothing is known about the servers of this address."))
        }) { r in
            if isCancelled { if case .success(let a) = r { Application.shared.loop.inBackground({ Keyring.forget("mail:" + a.id) }) {} }; return }
            window.close()
            switch r {
            case .success(let a):
                MailSettings.store.change { $0.accounts.append(a) }
                SettingsWindow.fill()
                offerMore(a, t.password)
            case .failure(let p):
                var t = t
                if p.kind == .password { t.password = "" }
                later { if t.imap != nil, p.kind != .password { servers(t, problem: p.message) } else { ask(t, problem: p.message, offersServers: true) } }
            }
        }
    }
    /// The same password also opens the calendars and contacts there.
    private static func offerMore(_ a: MailAccount, _ password: String) {
        guard let server = ["iCloud": "icloud.com", "Fastmail": "fastmail.com"][a.title], !AccountSettings.store.settings.accounts.contains(where: { $0.user.lowercased() == a.email.lowercased() }) else { return }
        later {
            Alert("Use the calendars and contacts of \(a.title) too?", message: "They then also appear in Calendar, Reminders and Contacts.").button("Use Them") {
                Accounts.add(server: server, user: a.email, password: password, name: a.title) { p in if let p { MailWindow.current?.say("The calendars and contacts can’t be used.", p.message) } }
            }.button("Not Now", role: .cancel).show(on: on)
        }
    }

    static func askForPassword(_ a: MailAccount, _ problem: String? = nil) {
        let field = TextField("", placeholder: "Password", isSecure: true), hint = Finder.service(a.email)?.hint ?? ""
        field.accessibilityLabel = "Password"
        let alert = Alert("Enter the password of “\(a.email)”.", message: [problem, hint.isEmpty ? nil : hint].compactMap { $0 }.joined(separator: "\n"), style: problem == nil ? .message : .warning)
        alert.extra = field
        alert.button("OK") {
            let p = field.text
            Application.shared.loop.inBackground({ () -> MailProblem? in
                do { _ = try Finder.check(a.imap, a.smtp, password: p) } catch let e as MailProblem where e.kind == .password { return e } catch {}
                return Keyring.keep(p, of: "mail:" + a.id, name: "Mail: " + a.email) ? nil : MailProblem(.other, "The password could not be kept in your keyring.")
            }) { e in if let e { askForPassword(a, e.message) } else { Post.shared.restart(a.id) } }
        }.button("Cancel", role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.show(on: on).focus(field)
        alert.setReady(false)
    }
    static func edit(_ a: MailAccount) {
        let title = TextField(a.title, placeholder: a.email), name = TextField(a.name, placeholder: "Your Name"), others = TextField(a.others.joined(separator: ", "), placeholder: "None")
        let (scroller, text) = TextView.scrolling(a.signature)
        text.tabMovesOn = true
        text.placeholder = "No signature"
        (title.accessibilityLabel, name.accessibilityLabel, others.accessibilityLabel, text.accessibilityLabel) = ("Account Name", "Your Name", "Other Addresses", "Signature")
        let alert = Alert("“\(a.email)”")
        func named(_ t: String, _ v: View) -> View { Stack(.vertical, spacing: 4, alignment: .fill, [Label(t, font: Font(size: 12), isSecondary: true), v]) }
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, [named("Name of the account", title), named("Your name, as others see it", name), named("Other addresses you get mail at, with commas between them", others), named("Signature", Bordered(scroller, 90))])
        alert.button("Save") {
            let o = others.text.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { AddressField.isValid(Address(email: $0)) && $0.lowercased() != a.email.lowercased() }
            let t = title.text.trimmingCharacters(in: .whitespaces)
            MailSettings.store.change { s in
                guard let i = s.accounts.firstIndex(where: { $0.id == a.id }) else { return }
                (s.accounts[i].title, s.accounts[i].name, s.accounts[i].others, s.accounts[i].signature) = (t.isEmpty ? a.email : t, name.text.trimmingCharacters(in: .whitespaces), o, text.text.trimmingCharacters(in: .newlines))
            }
            SettingsWindow.fill()
        }.button("Cancel", role: .cancel).show(on: on).focus(title)
    }
    static func remove(_ a: MailAccount) {
        let waiting = Post.shared.store.sendings(a.id).count
        Alert("Remove “\(a.title)”?", message: "Its messages are removed from this computer, and stay on the server." + (waiting > 0 ? " \(waiting == 1 ? "One message" : "\(waiting) messages") in the outbox will not be sent." : ""), style: .warning).button("Remove", role: .destructive) {
            MailSettings.store.change { $0.accounts.removeAll { $0.id == a.id } }
            Application.shared.loop.inBackground({ Keyring.forget("mail:" + a.id) }) {}
            SettingsWindow.fill()
        }.button("Cancel", role: .cancel).show(on: on)
    }
}

/// Longer text in a dialog.
private final class Bordered: View {
    private let inner: View, height: Double
    init(_ v: View, _ height: Double) { (inner, self.height) = (v, height); super.init(); addSubview(v) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, height) }
    override func layout() { inner.frame = bounds.insetBy(1) }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, radius: 7, theme.fieldBackground); canvas.stroke(bounds.insetBy(0.5), radius: 6.5, width: 1, theme.separator) }
}

private final class ServerFields: View {
    let host: TextField
    private let title: Label, port: TextField, user: TextField, safety: PopUpButton, stack: Stack
    var onChange: () -> Void = {}
    init(_ t: String, _ s: Server, _ ports: [Int]) {
        title = Label(t, font: Font(size: 12, weight: 600))
        host = TextField(s.host, placeholder: "Server")
        port = TextField(String(s.port), placeholder: "Port")
        user = TextField(s.user, placeholder: "User Name")
        safety = PopUpButton(["TLS", "STARTTLS", "Not Protected"], selected: [.tls: 0, .startTLS: 1, .none: 2][s.safety]!)
        let kind = t.hasPrefix("Incoming") ? "Incoming" : "Outgoing"
        stack = Stack(.vertical, spacing: 6, alignment: .fill, [title, host, Stack(.horizontal, spacing: 8, [Sized(port, Size(70, 28)), safety]), user])
        super.init()
        (host.accessibilityLabel, port.accessibilityLabel, user.accessibilityLabel, safety.accessibilityLabel) = (kind + " Server", kind + " Port", kind + " User Name", kind + " Protection")
        addSubview(stack)
        for f in [host, port, user] { f.onChange = { [unowned self] _ in onChange() } }
        safety.onChange = { [unowned self] i in if ports.contains(Int(port.text) ?? 0) || port.text.isEmpty { port.text = String(ports[i]) }; onChange() }
    }
    var server: Server { Server(host: host.text.trimmingCharacters(in: .whitespaces), port: Int(port.text) ?? 0, safety: [.tls, .startTLS, .none][safety.selected], user: user.text.trimmingCharacters(in: .whitespaces)) }
    var isReady: Bool { let s = server; return !s.host.isEmpty && !s.user.isEmpty && (1...65535).contains(s.port) && !s.host.contains { $0.isWhitespace || "/@?#\\".contains($0) } }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
    override func layout() { stack.frame = bounds }
}

enum SettingsWindow {
    private(set) static var window: Window?
    static func show() {
        if window == nil {
            let w = Window(title: "Mail Settings", size: Size(540, 420), minimumSize: Size(540, 300), kind: .settings)
            w.onClose = { window = nil; watch = nil }
            window = w
            watch = Post.shared.observe { if problems != now { fill() } }
            fill()
        }
        window!.activate()
    }
    private static var watch: Observation?, problems: [String] = []
    private static func problem(_ a: MailAccount) -> MailProblem? { if case .problem(let p)? = Post.shared.engines[a.id]?.status { p } else { nil } }
    private static var now: [String] { Post.shared.accounts.map { problem($0)?.message ?? "" } }
    static func fill() {
        guard let window else { return }
        problems = now
        let s = MailSettings.store.settings
        var views: [View] = [Heading("Accounts")]
        let rows = s.accounts.map { a -> View in
            let on = Switch(isOn: a.isOn) { v in MailSettings.store.change { s in if let i = s.accounts.firstIndex(where: { $0.id == a.id }) { s.accounts[i].isOn = v } }; fill() }
            on.accessibilityLabel = "Use \(a.title)"
            let p = problem(a)
            return Row(a.title, note: (a.title == a.email ? "" : a.email) + (a.isOn ? p.map { "\n" + $0.message } ?? "" : "\nNot used at the moment"), icon: nil, (p?.kind == .password ? [Button("Enter Password…") { AccountSheet.askForPassword(a, p?.message) }] : []) + [on, MoreButton("Options for \(a.title)") {
                Menu([MenuItem("Edit…") { AccountSheet.edit(a) }, MenuItem("Enter Password…") { AccountSheet.askForPassword(a) }, .separator, MenuItem("Remove Account…") { AccountSheet.remove(a) }])
            }])
        }
        views.append(Card(rows + [LinkRow("Add Account…") { AccountSheet.add() }]))
        func toggle(_ t: String, _ note: String, _ k: WritableKeyPath<MailSettings, Bool>) -> Row {
            let v = Switch(isOn: s[keyPath: k]) { on in MailSettings.store.change { $0[keyPath: k] = on }; if k == \.loadsPictures { MailWindow.current?.reloadPages() } }
            v.accessibilityLabel = t
            return Row(t, note: note, v)
        }
        views.append(Heading("Reading"))
        var reading: [View] = [toggle("Notify about new mail", "For messages that come into an inbox.", \.notifies), toggle("Show pictures from the net", "The sender can tell then when and where you read a message.", \.loadsPictures)]
        if !s.trusted.isEmpty, !s.loadsPictures { reading.append(Row("Pictures are shown for \(s.trusted.count == 1 ? "one sender" : "\(s.trusted.count) senders")", Button("Ask Again") { MailSettings.store.change { $0.trusted = [] }; fill() })) }
        views.append(Card(reading))
        views.append(Heading("Writing"))
        let times = [0, 5, 10, 20, 30], wait = PopUpButton(times.map { $0 == 0 ? "Off" : "\($0) seconds" }, selected: times.firstIndex(of: s.undoSeconds) ?? 2) { i in MailSettings.store.change { $0.undoSeconds = times[i] } }
        wait.accessibilityLabel = "Time to take back"
        var writing: [View] = [Row("Time to take back", note: "Messages wait this long before they are sent.", wait)]
        if s.accounts.count > 1 {
            let main = PopUpButton(s.accounts.map(\.title), selected: s.accounts.firstIndex { $0.id == s.main } ?? 0) { i in MailSettings.store.change { $0.main = s.accounts[i].id } }
            main.accessibilityLabel = "New messages from"
            writing.append(Row("New messages from", main))
        }
        views.append(Card(writing))
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, views)
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(stack))
        window.resizeContent(to: Size(540, stack.naturalSize(forWidth: 540).height.rounded(.up)))
    }
}
