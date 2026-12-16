import Foundation
import LarkspurBooks
import LarkspurData
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Accounts on servers, for calendars, reminders and contacts.
final class AccountsPage: Page {
    /// What has to be known about a service to add it.
    private struct Service {
        var name: String, server: String?, hint: String, user: String
        static let all = [
            Service(name: "Fastmail", server: "fastmail.com", hint: tr("Make an app password for calendars and contacts in the settings of Fastmail, under Privacy & Security."), user: "you@fastmail.com"),
            Service(name: "Nextcloud", server: nil, hint: tr("Enter the address at which you open Nextcloud. With two-step sign-in, make an app password there under Settings, Security."), user: tr("User name")),
            Service(name: tr("Other Server"), server: nil, hint: tr("For every service that has CalDAV or CardDAV. The address may be that of the server alone."), user: tr("User name")),
        ]
    }
    private var mine: Card!, title: Heading!, note: Note!, shown: AccountSettings?, isSyncing = false, loop: EventLoop.Timer?
    private var settings: AccountSettings { AccountSettings.store.settings }

    override func build() {
        title = Heading(tr("Accounts"))
        add(title)
        mine = add(nil, [])
        note = Note(tr("They are brought up to date soon after a change, and every quarter of an hour."))
        add(note)
        add(tr("Add an Account"), Service.all.map { service in LinkRow(service.name) { [unowned self] in ask(service) } },
            note: tr("Passwords are kept in your keyring, which is locked with your login password. Google accounts can’t be used yet, as Google does not let other programs in with a password."))
        add(tr("Mail"), [LinkRow(tr("Mail Accounts…")) { Bus.session.call("org.larkspur.Mail", "/org/larkspur/Mail", FilesApp.standard, "ActivateAction", [.string("settings"), .array("v", []), FilesApp.platform(nil)], timeout: 15) { _ in } }],
            note: tr("Accounts for mail are added and changed in Mail itself."))
        AccountSettings.store.onChange = { [weak self] in self?.refresh() }
        watch(Books.shared.observe { [unowned self] in shown = nil; refresh() })
        every(30) { [unowned self] in shown = nil; refresh() }
    }
    override func refresh() {
        guard shown != settings else { return }
        shown = settings
        for view in [title, mine, note] as [View] { view.isHidden = settings.accounts.isEmpty }
        mine.show(settings.accounts.map(row))
    }
    private func row(_ account: Account) -> View {
        let problem = settings.problems[account.id], kinds = (account.calendars == nil ? [] : [tr("Calendars and Reminders")]) + (account.contacts == nil ? [] : [tr("Contacts")])
        var words = problem ?? (kinds.isEmpty ? tr("Nothing is used") : kinds.joined(separator: ", "))
        if problem == nil, !kinds.isEmpty { let used = words; words = settings.synced[account.id].map { tr("\(used) — up to date \(Self.ago($0))") } ?? tr("\(used) — fetching…") }
        var controls: [View] = []
        if problem != nil {
            let button = Button(tr("Enter Password…")) { [unowned self] in askForPassword(account) }
            button.accessibilityLabel = tr("Enter the password of \(account.name)")
            controls.append(button)
        }
        controls.append(MoreButton(tr("Options for \(account.name)")) { [unowned self] in
            Menu([
                MenuItem(tr("Calendars and Reminders"), state: account.calendars == nil ? .off : .on) { [unowned self] in toggle(account, contacts: false) },
                MenuItem(tr("Contacts"), state: account.contacts == nil ? .off : .on) { [unowned self] in toggle(account, contacts: true) }, .separator,
                MenuItem(tr("Refresh Now")) { Books.shared.refresh() },
                MenuItem(tr("Enter Password…")) { [unowned self] in askForPassword(account) },
                MenuItem(tr("Rename…")) { [unowned self] in askForName(account) }, .separator,
                MenuItem(tr("Remove Account…")) { [unowned self] in askToRemove(account) },
            ])
        })
        return Row(account.name, note: (account.name == account.user ? [] : [account.user]).joined() + (account.name == account.user ? "" : "\n") + words, icon: Mark(problem == nil ? .cloud : .warning), controls)
    }
    private static func ago(_ date: Date) -> String {
        let minutes = Int(-date.timeIntervalSinceNow / 60)
        if minutes < 1 { return tr("a moment ago") }
        if minutes < 60 { return tr("\(minutes) minutes ago", one: "a minute ago", count: minutes) }
        let (day, time) = (DateWords.day(date), DateWords.text(date, "jmm"))
        return tr("\(day), \(time)", context: "when")
    }

    // MARK: Adding

    private struct Typed { var server = "", user = "", password = "" }
    private func ask(_ service: Service, _ typed: Typed = Typed(), problem: String? = nil) {
        let server = TextField(typed.server, placeholder: "cloud.example.org"), user = TextField(typed.user, placeholder: service.user), password = TextField(typed.password, placeholder: tr("Password"), isSecure: true)
        (server.accessibilityLabel, user.accessibilityLabel, password.accessibilityLabel) = (tr("Server"), service.user.contains("@") ? "Email Address" : tr("User Name"), tr("Password"))
        let alert = Alert(service.name == "Other Server" ? tr("Add an Account") : tr("Add a \(service.name) Account"), message: problem.map { $0 + "\n" + service.hint } ?? service.hint, style: problem == nil ? .message : .warning)
        let fields = (service.server == nil ? [server] : []) + [user, password]
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, fields)
        alert.button(tr("Add")) { [unowned self] in
            let typed = Typed(server: server.text.trimmingCharacters(in: .whitespaces), user: user.text.trimmingCharacters(in: .whitespaces), password: password.text)
            if Self.isOpen(typed.server) { return askAboutOpen(service, typed) }
            add(service, typed)
        }
        alert.button(tr("Cancel"), role: .cancel)
        func check() { alert.setReady(!user.text.trimmingCharacters(in: .whitespaces).isEmpty && !password.text.isEmpty && (service.server != nil || server.text.contains { $0 != " " })) }
        for field in fields { field.onChange = { _ in check() } }
        let first = problem != nil && !typed.user.isEmpty ? password : fields[0]
        alert.show(on: owner.window).focus(first)
        check()
    }
    /// The password would go through the network for all to read.
    private static func isOpen(_ server: String) -> Bool {
        guard server.lowercased().hasPrefix("http://"), let host = URL(string: server)?.host else { return false }
        return !["localhost", "127.0.0.1", "::1"].contains(host)
    }
    private func askAboutOpen(_ service: Service, _ typed: Typed) {
        Alert(tr("The connection to this server is not protected."), message: tr("Everybody in the same network could read your password and your data. Use an address that begins with https:// if there is one."), style: .warning)
            .button(tr("Go Back")) { [unowned self] in ask(service, typed) }
            .button(tr("Use It Anyway")) { [unowned self] in add(service, typed) }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    private func add(_ service: Service, _ typed: Typed) {
        guard !settings.accounts.contains(where: { $0.user == typed.user && $0.server == service.server ?? typed.server }) else { return report(tr("This account is here already."), tr("Change it with the button beside it.")) }
        let busy = Alert(tr("Looking for calendars and contacts…"), message: service.server ?? typed.server)
        let spinner = Spinner()
        busy.extra = Stack(.horizontal, [Spacer(), spinner, Spacer()])
        var isCancelled = false
        busy.button(tr("Cancel"), role: .cancel) { isCancelled = true }
        let window = busy.show(on: owner.window), name = ["Nextcloud", tr("Other Server")].contains(service.name) ? URL(string: typed.server.contains("://") ? typed.server : "https://" + typed.server)?.host ?? service.name : service.name
        Accounts.add(server: service.server ?? typed.server, user: typed.user, password: typed.password, name: name, isWanted: { !isCancelled }) { [weak self] problem in
            guard !isCancelled else { return }
            window.close()
            // The next dialog comes once this one has gone.
            guard let problem else { return }
            var typed = typed
            if problem.kind == .password { typed.password = "" }
            Application.shared.loop.schedule(after: 0.3) { [weak self] in self?.ask(service, typed, problem: problem.message) }
        }
    }

    // MARK: Changing

    private func toggle(_ account: Account, contacts: Bool) {
        let isOn = (contacts ? account.contacts : account.calendars) != nil
        func go() { Accounts.set(account, contacts: contacts, !isOn) { [weak self] in self?.report(contacts ? tr("The contacts can’t be used.") : tr("The calendars can’t be used."), $0?.message) } }
        guard isOn else { return go() }
        Alert(contacts ? tr("Stop using the contacts of “\(account.name)”?") : tr("Stop using the calendars and reminders of “\(account.name)”?"), message: tr("They are removed from this computer, and stay on the server."))
            .button(tr("Stop Using")) { go() }.button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    private func askForPassword(_ account: Account, problem: String? = nil) {
        let field = TextField("", placeholder: tr("Password"), isSecure: true)
        field.accessibilityLabel = tr("Password")
        let alert = Alert(tr("Enter the password of “\(account.name)”."), message: problem ?? account.user, style: problem == nil ? .message : .warning)
        alert.extra = field
        alert.button(tr("OK")) { [unowned self] in
            Accounts.change(account, password: field.text) { [weak self] problem in if let problem { self?.askForPassword(account, problem: problem.message) } }
        }
        alert.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.show(on: owner.window).focus(field)
        alert.setReady(false)
    }
    private func askForName(_ account: Account) {
        let field = TextField(account.name, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("What should the account be called?"))
        alert.extra = field
        alert.button(tr("Rename")) { let name = field.text.trimmingCharacters(in: .whitespaces); if !name.isEmpty { Accounts.rename(account, name) } }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(field)
    }
    private func askToRemove(_ account: Account) {
        Alert(tr("Remove “\(account.name)”?"), message: tr("Its calendars, reminders and contacts are removed from this computer, and stay on the server. Changes that have not got there yet are lost."), style: .warning)
            .button(tr("Remove"), role: .destructive) { Accounts.remove(account) }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
}
