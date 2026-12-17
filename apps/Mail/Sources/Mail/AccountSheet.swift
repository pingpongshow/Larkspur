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
    private static let hello = tr("Enter your address, and its servers are found by themselves.")

    static func add() { ask(Typed()) }
    private static func ask(_ typed: Typed, problem: String? = nil, offersServers: Bool = false) {
        let name = TextField(typed.name, placeholder: tr("Your Name")), email = TextField(typed.email, placeholder: "name@example.org"), password = TextField(typed.password, placeholder: tr("Password"), isSecure: true)
        (name.accessibilityLabel, email.accessibilityLabel, password.accessibilityLabel) = (tr("Your Name"), tr("Email Address"), tr("Password"))
        let alert = Alert(tr("Add a Mail Account"), message: problem ?? hello, style: problem == nil ? .message : .warning)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, email, password])
        func now() -> Typed { var t = typed; (t.name, t.email, t.password) = (name.text.trimmingCharacters(in: .whitespaces), email.text.trimmingCharacters(in: .whitespaces), password.text); return t }
        alert.button(tr("Add")) { look(now()) }
        if offersServers { alert.button(tr("Enter Servers…")) { let t = now(); later { servers(t) } } }
        alert.button(tr("Cancel"), role: .cancel)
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
        let a = ServerFields(tr("Incoming (IMAP)"), isIncoming: true, i, [993, 143, 143]), b = ServerFields(tr("Outgoing (SMTP)"), isIncoming: false, s, [465, 587, 25])
        let alert = Alert(tr("Servers of “\(typed.email)”"), message: problem ?? tr("Your provider or your administrator can tell you these."), style: problem == nil ? .message : .warning)
        alert.extra = Stack(.vertical, spacing: 12, alignment: .fill, [a, b])
        alert.button(tr("Add")) {
            var t = typed
            (t.imap, t.smtp) = (a.server, b.server)
            look(t)
        }.button(tr("Cancel"), role: .cancel)
        for f in [a, b] { f.onChange = { alert.setReady(a.isReady && b.isReady) } }
        alert.show(on: on).focus(a.host)
        alert.setReady(a.isReady && b.isReady)
    }
    private static func look(_ t: Typed) {
        guard !Post.shared.accounts.contains(where: { $0.email.lowercased() == t.email.lowercased() }) else { Alert(tr("This account is here already."), message: t.email).show(on: on); return }
        let busy = Alert(tr("Looking for the mail of “\(t.email)”…"), message: t.imap?.host ?? tr("This can take a moment."))
        busy.extra = Stack(.horizontal, [Spacer(), Spinner(), Spacer()])
        var isCancelled = false
        busy.button(tr("Cancel"), role: .cancel) { isCancelled = true }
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
                    guard Keyring.keep(t.password, of: "mail:" + a.id, name: tr("Mail: \(t.email)")) else { return .failure(MailProblem(.other, tr("The password could not be kept in your keyring."))) }
                    return .success(a)
                } catch let p as MailProblem {
                    if p.kind == .password { return .failure(p) }
                    if problem == nil { problem = p }
                } catch {}
            }
            return .failure(problem ?? MailProblem(.other, tr("Nothing is known about the servers of this address.")))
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
        guard let server = ["Fastmail": "fastmail.com"][a.title], !AccountSettings.store.settings.accounts.contains(where: { $0.user.lowercased() == a.email.lowercased() }) else { return }
        later {
            Alert(tr("Use the calendars and contacts of \(a.title) too?"), message: tr("They then also appear in Calendar, Reminders and Contacts.")).button(tr("Use Them")) {
                Accounts.add(server: server, user: a.email, password: password, name: a.title) { p in if let p { MailWindow.current?.say("The calendars and contacts can’t be used.", p.message) } }
            }.button(tr("Not Now"), role: .cancel).show(on: on)
        }
    }

    static func askForPassword(_ a: MailAccount, _ problem: String? = nil) {
        let field = TextField("", placeholder: tr("Password"), isSecure: true), hint = Finder.service(a.email)?.hint ?? ""
        field.accessibilityLabel = tr("Password")
        let alert = Alert(tr("Enter the password of “\(a.email)”."), message: [problem, hint.isEmpty ? nil : hint].compactMap { $0 }.joined(separator: "\n"), style: problem == nil ? .message : .warning)
        alert.extra = field
        alert.button(tr("OK")) {
            let p = field.text
            Application.shared.loop.inBackground({ () -> MailProblem? in
                do { _ = try Finder.check(a.imap, a.smtp, password: p) } catch let e as MailProblem where e.kind == .password { return e } catch {}
                return Keyring.keep(p, of: "mail:" + a.id, name: tr("Mail: \(a.email)")) ? nil : MailProblem(.other, tr("The password could not be kept in your keyring."))
            }) { e in if let e { askForPassword(a, e.message) } else { Post.shared.restart(a.id) } }
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.show(on: on).focus(field)
        alert.setReady(false)
    }
    static func edit(_ a: MailAccount) {
        let title = TextField(a.title, placeholder: a.email), name = TextField(a.name, placeholder: tr("Your Name")), others = TextField(a.others.joined(separator: ", "), placeholder: tr("None"))
        let (scroller, text) = TextView.scrolling(a.signature)
        text.tabMovesOn = true
        text.placeholder = tr("No signature")
        (title.accessibilityLabel, name.accessibilityLabel, others.accessibilityLabel, text.accessibilityLabel) = (tr("Account Name"), tr("Your Name"), tr("Other Addresses"), tr("Signature"))
        let alert = Alert("“\(a.email)”")
        func named(_ t: String, _ v: View) -> View { Stack(.vertical, spacing: 4, alignment: .fill, [Label(t, font: Font(size: 12), isSecondary: true), v]) }
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, [named(tr("Name of the account"), title), named(tr("Your name, as others see it"), name), named(tr("Other addresses you get mail at, with commas between them"), others), named(tr("Signature"), Bordered(scroller, 90))])
        alert.button(tr("Save")) {
            let o = others.text.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { AddressField.isValid(Address(email: $0)) && $0.lowercased() != a.email.lowercased() }
            let t = title.text.trimmingCharacters(in: .whitespaces)
            MailSettings.store.change { s in
                guard let i = s.accounts.firstIndex(where: { $0.id == a.id }) else { return }
                (s.accounts[i].title, s.accounts[i].name, s.accounts[i].others, s.accounts[i].signature) = (t.isEmpty ? a.email : t, name.text.trimmingCharacters(in: .whitespaces), o, text.text.trimmingCharacters(in: .newlines))
            }
            SettingsWindow.fill()
        }.button(tr("Cancel"), role: .cancel).show(on: on).focus(title)
    }
    static func remove(_ a: MailAccount) {
        let waiting = Post.shared.store.sendings(a.id).count
        let message = waiting == 0 ? tr("Its messages are removed from this computer, and stay on the server.")
            : tr("Its messages are removed from this computer, and stay on the server. \(waiting) messages in the outbox will not be sent.",
                 one: "Its messages are removed from this computer, and stay on the server. One message in the outbox will not be sent.", count: waiting)
        Alert(tr("Remove “\(a.title)”?"), message: message, style: .warning).button(tr("Remove"), role: .destructive) {
            MailSettings.store.change { $0.accounts.removeAll { $0.id == a.id } }
            Application.shared.loop.inBackground({ Keyring.forget("mail:" + a.id) }) {}
            SettingsWindow.fill()
        }.button(tr("Cancel"), role: .cancel).show(on: on)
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
    init(_ t: String, isIncoming: Bool, _ s: Server, _ ports: [Int]) {
        title = Label(t, font: Font(size: 12, weight: 600))
        host = TextField(s.host, placeholder: tr("Server"))
        port = TextField(String(s.port), placeholder: tr("Port"))
        user = TextField(s.user, placeholder: tr("User Name"))
        safety = PopUpButton(["TLS", "STARTTLS", tr("Not Protected")], selected: [.tls: 0, .startTLS: 1, .none: 2][s.safety]!)
        stack = Stack(.vertical, spacing: 6, alignment: .fill, [title, host, Stack(.horizontal, spacing: 8, [Sized(port, Size(70, 28)), safety]), user])
        super.init()
        (host.accessibilityLabel, port.accessibilityLabel, user.accessibilityLabel, safety.accessibilityLabel) = isIncoming
            ? (tr("Incoming Server"), tr("Incoming Port"), tr("Incoming User Name"), tr("Incoming Protection"))
            : (tr("Outgoing Server"), tr("Outgoing Port"), tr("Outgoing User Name"), tr("Outgoing Protection"))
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
            let w = Window(title: tr("Mail Settings"), size: Size(540, 420), minimumSize: Size(540, 300), kind: .settings)
            w.onClose = { window = nil; watch = nil }
            window = w
            watch = Post.shared.observe { if problems != now { fill() } }
            fill()
        }
        window!.activate()
    }
    private static var watch: Observation?, problems: [String] = []
    private static func move(_ id: String, _ by: Int) {
        MailSettings.store.change { s in
            guard let i = s.rules.firstIndex(where: { $0.id == id }), s.rules.indices.contains(i + by) else { return }
            s.rules.swapAt(i, i + by)
        }
        fill()
    }
    private static func problem(_ a: MailAccount) -> MailProblem? { if case .problem(let p)? = Post.shared.engines[a.id]?.status { p } else { nil } }
    private static var now: [String] { Post.shared.accounts.map { problem($0)?.message ?? "" } }
    static func fill() {
        guard let window else { return }
        problems = now
        let s = MailSettings.store.settings
        var views: [View] = [Heading(tr("Accounts"))]
        let rows = s.accounts.map { a -> View in
            let on = Switch(isOn: a.isOn) { v in MailSettings.store.change { s in if let i = s.accounts.firstIndex(where: { $0.id == a.id }) { s.accounts[i].isOn = v } }; fill() }
            on.accessibilityLabel = tr("Use \(a.title)")
            let p = problem(a)
            return Row(a.title, note: (a.title == a.email ? "" : a.email) + (a.isOn ? p.map { "\n" + $0.message } ?? "" : "\n" + tr("Not used at the moment")), icon: nil, (p?.kind == .password ? [Button(tr("Enter Password…")) { AccountSheet.askForPassword(a, p?.message) }] : []) + [on, MoreButton(tr("Options for \(a.title)")) {
                Menu([MenuItem(tr("Edit…")) { AccountSheet.edit(a) }, MenuItem(tr("Enter Password…")) { AccountSheet.askForPassword(a) }, .separator, MenuItem(tr("Remove Account…")) { AccountSheet.remove(a) }])
            }])
        }
        views.append(Card(rows + [LinkRow(tr("Add Account…")) { AccountSheet.add() }]))
        func toggle(_ t: String, _ note: String, _ k: WritableKeyPath<MailSettings, Bool>) -> Row {
            let v = Switch(isOn: s[keyPath: k]) { on in MailSettings.store.change { $0[keyPath: k] = on }; if k == \.loadsPictures { MailWindow.current?.reloadPages() } else { MailWindow.current?.refresh() } }
            v.accessibilityLabel = t
            return Row(t, note: note, v)
        }
        views.append(Heading(tr("Reading")))
        var reading: [View] = [toggle(tr("Notify about new mail"), tr("For messages that come into an inbox."), \.notifies), toggle(tr("Show pictures from the net"), tr("The sender can tell then when and where you read a message."), \.loadsPictures),
                               toggle(tr("Sort the inbox into categories"), tr("Primary, Transactions, Updates and Promotions. Mail sorts on this computer."), \.showsCategories), toggle(tr("Show contact photos"), tr("In the list of messages."), \.showsPhotos)]
        if !s.trusted.isEmpty, !s.loadsPictures { reading.append(Row(tr("Pictures are shown for \(s.trusted.count) senders", one: "Pictures are shown for one sender", count: s.trusted.count), Button(tr("Ask Again")) { MailSettings.store.change { $0.trusted = [] }; fill() })) }
        views.append(Card(reading))
        views.append(Heading(tr("Writing")))
        let times = [0, 5, 10, 20, 30], wait = PopUpButton(times.map { $0 == 0 ? tr("Off") : tr("\($0) seconds", one: "\($0) second", count: $0) }, selected: times.firstIndex(of: s.undoSeconds) ?? 2) { i in MailSettings.store.change { $0.undoSeconds = times[i] } }
        wait.accessibilityLabel = tr("Time to take back")
        var writing: [View] = [Row(tr("Time to take back"), note: tr("Messages wait this long before they are sent."), wait), toggle(tr("Suggest follow-ups"), tr("Messages you sent that got no answer in three days come back to the top of the inbox."), \.followsUp)]
        if s.accounts.count > 1 {
            let main = PopUpButton(s.accounts.map(\.title), selected: s.accounts.firstIndex { $0.id == s.main } ?? 0) { i in MailSettings.store.change { $0.main = s.accounts[i].id } }
            main.accessibilityLabel = tr("New messages from")
            writing.append(Row(tr("New messages from"), main))
        }
        views.append(Card(writing))
        // Rules, in the order they are applied.
        views.append(Heading(tr("Rules")))
        let rules = s.rules.map { r -> View in
            let on = Switch(isOn: r.isOn) { v in MailSettings.store.change { s in if let i = s.rules.firstIndex(where: { $0.id == r.id }) { s.rules[i].isOn = v } } }
            on.accessibilityLabel = tr("Use this rule")
            return Row(RuleSheet.title(r), [on, MoreButton(tr("Options for this rule")) {
                Menu([MenuItem(tr("Edit…")) { RuleSheet.edit(r.id, on: window) }, MenuItem(tr("Move Up"), isEnabled: s.rules.first?.id != r.id) { move(r.id, -1) }, MenuItem(tr("Move Down"), isEnabled: s.rules.last?.id != r.id) { move(r.id, 1) }, .separator, MenuItem(tr("Delete Rule")) { MailSettings.store.change { $0.rules.removeAll { $0.id == r.id } }; fill() }])
            }])
        }
        views.append(Card(rules + [LinkRow(tr("Add Rule…")) { RuleSheet.edit(nil, on: window) }]))
        let blocked = Post.shared.store.senders(vip: false), vips = Post.shared.vips
        if !blocked.isEmpty || !vips.isEmpty {
            views.append(Heading(tr("Senders")))
            views.append(Card(vips.map { e in Row(e, note: tr("VIP"), Button(tr("Remove")) { Post.shared.store.setSender(e) { $0.isVIP = false }; Post.shared.reload(); fill() }) }
                              + blocked.map { e in Row(e, note: tr("Blocked: messages go to the Trash"), Button(tr("Unblock")) { Post.shared.store.setSender(e) { $0.isBlocked = false }; Post.shared.reload(); fill() }) }))
        }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, views), scroller = ScrollView(stack)
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(scroller))
        window.resizeContent(to: Size(540, min(680, stack.naturalSize(forWidth: 540).height.rounded(.up))))
    }
}
