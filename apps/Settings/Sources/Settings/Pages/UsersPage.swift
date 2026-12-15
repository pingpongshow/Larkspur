import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class UsersPage: Page {
    private let users = Users.shared
    private var mine: Card!, others: Card!, othersTitle: Heading!, shown: [Users.User]?
    private lazy var addRow: View = Inset(Stack(.horizontal, [Spacer(), Button(tr("Add User…")) { [unowned self] in askForNew() }]), Insets(top: 8, left: 12, bottom: 8, right: 12))

    override func build() {
        mine = add(tr("You"), [])
        othersTitle = Heading(tr("Other Users"))
        add(othersTitle)
        others = add(nil, [addRow], note: tr("Everybody has their own files, apps and settings. Administrators may also change what concerns the whole computer, and add users."))
        if AutomaticLogin.exists {
            add(nil, [Row(tr("Log in automatically as"), automatic)], note: tr("Nobody is asked for a password when the computer starts. Only for computers that nobody else can reach."))
        }
        watch(users.observe { [unowned self] in refresh() })
    }
    private lazy var automatic = PopUpButton([tr("Off")]) { [unowned self] i in
        AutomaticLogin.set(i > 0 ? (shown ?? [])[i - 1].login : nil) { [weak self] problem in
            self?.report(tr("This cannot be changed."), problem)
            self?.showAutomatic()
        }
    }
    private func showAutomatic() {
        let all = shown ?? [], login = AutomaticLogin.login
        automatic.choices = [tr("Off")] + all.map(\.title)
        automatic.selected = all.firstIndex { $0.login == login }.map { $0 + 1 } ?? 0
    }
    override func refresh() {
        guard users.all != shown else { return }
        shown = users.all
        mine.show(users.all.filter(\.isMe).flatMap { user -> [View] in
            let password = Button(tr("Change…")) { [unowned self] in askForPassword(user) }
            password.accessibilityLabel = tr("Change Password")
            return [row(user), Row(tr("Password"), password)]
        })
        others.show(users.all.filter { !$0.isMe }.map(row) + [addRow])
        showAutomatic()
    }
    /// The last administrator has to stay one, or nobody could change anything any more.
    private func isOnlyAdministrator(_ user: Users.User) -> Bool { user.isAdministrator && users.all.filter(\.isAdministrator).count == 1 }
    private func row(_ user: Users.User) -> View {
        let more = MoreButton(tr("Options for \(user.title)")) { [unowned self] in
            var items = [
                MenuItem(tr("Change Name…")) { [unowned self] in askForName(user) },
                MenuItem(tr("Choose Picture…")) { [unowned self] in choosePicture(user) },
            ]
            if !user.isMe { items.append(MenuItem(tr("Change Password…")) { [unowned self] in askForPassword(user) }) }
            items.append(MenuItem(user.isAdministrator ? tr("Make Standard User") : tr("Make Administrator"), isEnabled: !isOnlyAdministrator(user)) { [unowned self] in
                users.setAdministrator(user, !user.isAdministrator) { [weak self] in self?.report(tr("The account cannot be changed."), $0) }
            })
            if !user.isMe { items += [.separator, MenuItem(tr("Delete User…")) { [unowned self] in askToDelete(user) }] }
            return Menu(items)
        }
        return Row(user.title, note: user.isAdministrator ? tr("Administrator — \(user.login)") : tr("Standard user — \(user.login)"), icon: Portrait(user), more)
    }

    private func askForName(_ user: Users.User) {
        let field = TextField(user.name, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("What is the name?"), message: tr("The account stays “\(user.login)”."))
        alert.extra = field
        alert.button(tr("Rename")) { [unowned self] in
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != user.name else { return }
            users.rename(user, name) { [weak self] in self?.report(tr("The name cannot be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(field)
    }
    private func choosePicture(_ user: Users.User) {
        FileDialog.open(tr("Choose a Picture"), kinds: tr("Pictures"), endings: ["png", "jpg", "jpeg", "webp"], several: false) { [weak self] files in
            // A small square is enough, and the system takes no large files.
            let target = NSTemporaryDirectory() + "larkspur-picture-\(UInt32.random(in: 0 ... .max)).png"
            let side = 256.0
            guard let self, let picture = PictureFile.image(files[0], fitting: 1024, 1024), let small = Image(width: Int(side), height: Int(side), { canvas in
                let w = Double(picture.width), h = Double(picture.height), scale = side / min(w, h)
                canvas.draw(picture, in: Rect((side - w * scale) / 2, (side - h * scale) / 2, w * scale, h * scale))
            }), small.save(to: target) else { self?.report(tr("This picture cannot be used."), tr("It may be damaged.")); return }
            // The accounts service reads it with the rights of the system.
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target)
            users.setPicture(user, target) { [weak self] in
                try? FileManager.default.removeItem(atPath: target)
                self?.report(tr("The picture cannot be changed."), $0)
            }
        }
    }
    private func askForPassword(_ user: Users.User, _ problem: String = "") {
        // The same password opens the disk, and the disk has to be opened to change it.
        let disk = DiskEncryption.shared, isOfDisk = disk.state?.isEncrypted == true && disk.state?.user == user.login
        if isOfDisk { return DiskQuestions(owner.window).askForPassword { [weak self] in self?.refresh() } }
        let first = TextField(placeholder: tr("New password"), isSecure: true), second = TextField(placeholder: tr("Once more"), isSecure: true)
        (first.accessibilityLabel, second.accessibilityLabel) = (tr("New Password"), tr("Repeat Password"))
        let alert = Alert(user.isMe ? tr("Choose a new password.") : tr("Choose a new password for “\(user.title)”."), message: problem)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [first, second])
        alert.button(tr("Change")) { [unowned self] in
            if let problem = Self.problem(first.text, second.text) { return askForPassword(user, problem) }
            users.setPassword(user, first.text) { [weak self] in self?.report(tr("The password cannot be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(first)
    }
    private static func problem(_ password: String, _ again: String) -> String? {
        if password.count < Users.shortestPassword { return tr("A password needs at least \(Users.shortestPassword) characters. A few words are good.") }
        return password == again ? nil : tr("The two were not the same.")
    }

    private func askForNew(name: String = "", login: String = "", administrator: Bool = false, _ problem: String = "") {
        let taken = users.all.map(\.login)
        let names = TextField(name, placeholder: tr("Full name")), account = TextField(login, placeholder: tr("Account name"))
        let first = TextField(placeholder: tr("Password"), isSecure: true), second = TextField(placeholder: tr("Once more"), isSecure: true)
        let allowed = Checkbox(tr("Administrator"), state: administrator ? .on : .off)
        for (field, label) in [(names, tr("Full Name")), (account, tr("Account Name")), (first, tr("Password")), (second, tr("Repeat Password"))] { field.accessibilityLabel = label }
        // It follows the name until somebody changes it.
        var suggested = login
        names.onChange = { [unowned account] text in
            guard account.text == suggested else { return }
            suggested = text.isEmpty ? "" : Users.login(for: text, taken: taken)
            account.text = suggested
        }
        let alert = Alert(tr("Add a user."), message: problem)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [names, account, first, second, allowed])
        alert.button(tr("Add")) { [unowned self] in
            let name = names.text.trimmingCharacters(in: .whitespaces)
            if let problem = name.isEmpty ? tr("A name is needed.") : Users.problem(login: account.text, taken: taken) ?? Self.problem(first.text, second.text) {
                return askForNew(name: name, login: account.text, administrator: (allowed.state == .on), problem)
            }
            users.add(name: name, login: account.text, password: first.text, isAdministrator: (allowed.state == .on)) { [weak self] in self?.report(tr("The user cannot be added."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(names)
    }
    private func askToDelete(_ user: Users.User) {
        func delete(_ withFiles: Bool) { users.delete(user, withFiles: withFiles) { [weak self] in self?.report(tr("The user cannot be deleted."), $0) } }
        Alert(tr("Delete “\(user.title)”?"), message: tr("The files can stay in the folder “\(user.login)”, where administrators find them. Deleted files cannot be brought back."), style: .warning)
            .button(tr("Delete, and Keep the Files")) { delete(false) }
            .button(tr("Delete the Files Too"), role: .destructive) { delete(true) }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
}

/// The picture of somebody, or the first letter of the name.
final class Portrait: View {
    private let user: Users.User
    private var image: Image?
    init(_ user: Users.User) {
        self.user = user
        super.init()
        // Everybody chooses their own, so it is read where it can do no harm.
        guard let path = user.picture else { return }
        Application.shared.loop.inBackground({ PictureFile.image(path, fitting: 128, 128) }) { [weak self] found in
            self?.image = found
            self?.setNeedsDisplay()
        }
    }
    private static let colors: [UInt32] = [0x5B7FE8, 0x2AA5B8, 0x3BA55D, 0xD98A2B, 0xDB3F73, 0x9468DC]
    override func draw(_ canvas: Canvas) {
        if let image { return canvas.draw(image, in: bounds, radius: bounds.width / 2) }
        canvas.fill(bounds, radius: bounds.width / 2, Color(hex: Self.colors[user.uid % Self.colors.count]))
        let letter = TextLayout(user.title.prefix(1).localizedUppercase, font: Font(size: 13, weight: 600), color: Color(1, 1, 1), alignment: .center, maxLines: 1, maxWidth: bounds.width)
        canvas.draw(letter, at: Point(0, (bounds.height - letter.height) / 2))
    }
}
