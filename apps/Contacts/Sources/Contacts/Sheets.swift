import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Cards to and from files.
enum Sheets {
    static func export(_ some: [Contact], _ c: ContactsWindow, name: String? = nil) {
        guard !some.isEmpty else { Alert("There is nobody in it.").show(on: c.window); return }
        let title = name ?? (some.count == 1 ? some[0].name : "Contacts")
        FileDialog.save("Export Contacts", name: title.replacingOccurrences(of: "/", with: "-") + ".vcf", [.init("Contacts", ["vcf"])], on: c.window) { answer in
            guard let path = answer?.files.first else { return }
            do { try Data(some.map(\.person.written).joined().utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
                Alert("“\(title)” can’t be exported.", message: error.localizedDescription, style: .warning).show(on: c.window)
            }
        }
    }
    static func importFiles(_ c: ContactsWindow) { FileDialog.open("Import Contacts", kinds: "Contacts", endings: ["vcf", "vcard"], on: c.window) { add($0, c) } }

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
                Alert("There are no contacts in “\(name)”.", message: "It may be damaged, or not be a file with contacts.", style: .warning).show(on: c.window)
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
        place.accessibilityLabel = "Address Book"
        let words = shown.count == 1 ? (shown[0].phones + shown[0].emails).prefix(3).map(\.value).joined(separator: "\n") : shown.prefix(4).map(\.name).joined(separator: ", ") + (shown.count > 4 ? " and \(shown.count - 4) more" : "")
        let again = old == 0 ? "" : shown.count == 1 ? "\nThis contact is here already and will be brought up to date." : "\n\(old) of them are here already and will be brought up to date."
        let alert = Alert(shown.count == 1 ? "Add “\(shown[0].name)”?" : "Add \(shown.count) contacts?", message: words + again)
        alert.extra = place
        alert.button("Add") {
            let to = books[place.selected].id
            var first: (String, String)?
            Books.shared.step(shown.count == 1 ? "Add Contact" : "Add Contacts") {
                Books.shared.together {
                    for one in some {
                        let at = known[one.uid], name = Books.shared.save(one, as: at?.item, in: at?.book ?? to)
                        if first == nil, !one.isGroup { first = (at?.book ?? to, name) }
                    }
                }
            }
            People.shared.reload()
            if let first { c.reveal(book: first.0, item: first.1) }
        }.button("Cancel", role: .cancel).show(on: c.window)
    }
}

/// What is chosen once.
enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let books = People.shared.books.filter { !People.shared.isFixed($0.id) }, now = ContactsSettings.now
        let order = PopUpButton(["Last Name", "First Name"], selected: now.familyFirst ? 0 : 1) { i in ContactsSettings.store.change { $0.familyFirst = i == 0 } }
        let book = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == People.shared.bookForNew } ?? 0) { i in ContactsSettings.store.change { $0.book = books[i].id } }
        let accounts = LinkRow("Accounts", value: "\(AccountSettings.store.settings.accounts.count)") { SettingsApp.open(.accounts) }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Card([Row("Sort by", order), Row("Address book for new contacts", book)]), Card([accounts])])
        let size = Size(460, stack.naturalSize(forWidth: 460).height.rounded(.up)), new = Window(title: "Contacts Settings", size: size, minimumSize: Size(460, 160), kind: .settings)
        new.content.addSubview(Filling(ScrollView(stack)))
        new.onClose = { window = nil }
        window = new
    }
}
