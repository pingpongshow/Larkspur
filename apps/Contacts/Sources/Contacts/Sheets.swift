import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Cards to and from files.
enum Sheets {
    static func export(_ some: [Contact], _ c: ContactsWindow, name: String? = nil) {
        guard !some.isEmpty else { Alert(tr("There is nobody in it.")).show(on: c.window); return }
        let title = name ?? (some.count == 1 ? some[0].name : tr("Contacts"))
        FileDialog.save(tr("Export Contacts"), name: title.replacingOccurrences(of: "/", with: "-") + ".vcf", [.init(tr("Contacts"), ["vcf"])], on: c.window) { answer in
            guard let path = answer?.files.first else { return }
            do { try Data(some.map { written($0.person) }.joined().utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
                Alert(tr("“\(title)” can’t be exported."), message: error.localizedDescription, style: .warning).show(on: c.window)
            }
        }
    }
    /// As the settings say: with or without the picture and the note.
    static func written(_ p: Person) -> String {
        let now = ContactsSettings.now
        guard !now.exportsPhotos || !now.exportsNotes else { return p.written }
        var out = p
        if !now.exportsPhotos { out.photo = nil }
        if !now.exportsNotes { out.note = "" }
        return out.written
    }
    static func importFiles(_ c: ContactsWindow) { FileDialog.open(tr("Import Contacts"), kinds: tr("Contacts"), endings: ["vcf", "vcard"], on: c.window) { add($0, c) } }

    /// Cards of files, such as of one that came with a mail.
    static func add(_ paths: [String], _ c: ContactsWindow) {
        Application.shared.loop.inBackground({ () -> (people: [Person], bad: [String]) in
            var out: [Person] = [], bad: [String] = []
            for path in paths {
                guard let data = FileManager.default.contents(atPath: path), data.count < 256 << 20 else { bad.append(path); continue }
                let all = Person.all(in: String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? "")
                if all.isEmpty { bad.append(path) } else { out += all }
            }
            return (out, bad)
        }) { [weak c] people, bad in
            guard let c else { return }
            if people.isEmpty {
                let name = bad.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                Alert(tr("There are no contacts in “\(name)”."), message: tr("It may be damaged, or not be a file with contacts."), style: .warning).show(on: c.window)
                return
            }
            ask(people, c)
        }
    }
    private static func ask(_ some: [Person], _ c: ContactsWindow) {
        let books = People.shared.books.filter { !People.shared.isFixed($0.id) }
        guard let usual = People.shared.bookForNew else { return c.newBook() }
        // Those that are here already get what the file says now.
        var known: [String: (book: String, item: String)] = [:]
        for book in books { for item in book.items.values { if let uid = item.person?.uid { known[uid] = (book.id, item.name) } } }
        let shown = some.filter { !$0.isGroup }, old = shown.filter { known[$0.uid] != nil }.count, place = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == usual } ?? 0)
        place.accessibilityLabel = tr("Address Book")
        let words = shown.count == 1 ? (shown[0].phones + shown[0].emails).prefix(3).map(\.value).joined(separator: "\n") : (shown.count > 4 ? tr("\(shown.prefix(4).map(\.name).joined(separator: ", ")) and \(shown.count - 4) more") : shown.prefix(4).map(\.name).joined(separator: ", "))
        let again = old == 0 ? "" : "\n" + (shown.count == 1 ? tr("This contact is here already and will be brought up to date.") : tr("\(old) of them are here already and will be brought up to date.", one: "\(old) of them is here already and will be brought up to date.", count: old))
        let alert = Alert(shown.count == 1 ? tr("Add “\(shown[0].name)”?") : tr("Add \(shown.count) contacts?", one: "Add \(shown.count) contact?", count: shown.count), message: words + again)
        alert.extra = place
        alert.button(tr("Add")) {
            let to = books[place.selected].id
            var first: (String, String)?
            Books.shared.step(shown.count == 1 ? tr("Add Contact", context: "undo") : tr("Add Contacts", context: "undo")) {
                Books.shared.together {
                    for one in some {
                        let at = known[one.uid], name = Books.shared.save(one, as: at?.item, in: at?.book ?? to)
                        if first == nil, !one.isGroup { first = (at?.book ?? to, name) }
                    }
                }
            }
            People.shared.reload()
            if let first { c.reveal(book: first.0, item: first.1) }
        }.button(tr("Cancel"), role: .cancel).show(on: c.window)
    }
}

/// What is chosen once.
enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let books = People.shared.books.filter { !People.shared.isFixed($0.id) }, now = ContactsSettings.now
        let order = PopUpButton([tr("Last Name"), tr("First Name")], selected: now.familyFirst ? 0 : 1) { i in ContactsSettings.store.change { $0.familyFirst = i == 0 } }
        let shown = PopUpButton([tr("Before last name"), tr("Following last name")], selected: now.showsFamilyFirst ? 1 : 0) { i in ContactsSettings.store.change { $0.showsFamilyFirst = i == 1 } }
        let photos = Switch(isOn: now.exportsPhotos) { on in ContactsSettings.store.change { $0.exportsPhotos = on } }
        let notes = Switch(isOn: now.exportsNotes) { on in ContactsSettings.store.change { $0.exportsNotes = on } }
        let book = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == People.shared.bookForNew } ?? 0) { i in ContactsSettings.store.change { $0.book = books[i].id } }
        let accounts = LinkRow(tr("Accounts"), value: "\(AccountSettings.store.settings.accounts.count)") { SettingsApp.open(.accounts) }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Card([Row(tr("Show first name"), shown), Row(tr("Sort by"), order), Row(tr("Address book for new contacts"), book)]),
            Heading(tr("vCard")), Card([Row(tr("Export photos"), photos), Row(tr("Export notes"), notes)]), Card([accounts]),
        ])
        let size = Size(460, stack.naturalSize(forWidth: 460).height.rounded(.up)), new = Window(title: tr("Contacts Settings"), size: size, minimumSize: Size(460, 160), kind: .settings)
        new.content.addSubview(Filling(ScrollView(stack)))
        new.onClose = { window = nil }
        window = new
    }
}
