import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class ContactsWindow {
    private(set) static var current: ContactsWindow?
    static func show(token: String? = nil) {
        if current == nil { current = ContactsWindow() }
        current!.window.activate(token: token)
    }
    let window: Window, people = People.shared
    private(set) var place = Place.all, shown: [Contact] = [], selection: [String] = []
    private let side = SourceList<Place>(), table: TableView, search = SearchField(tr("Search Contacts")), split: SplitView, inner: SplitView, add: ToolbarButton, pane = CardPane()
    private var observation: Observation?, typing: EventLoop.Timer?, editor: CardEditor?, editing: String?
    /// The rows of the list: a letter, or the one at that place in `shown`.
    private enum Line { case letter(String), one(Int) }
    private var lines: [Line] = []
    private let count = Label("", font: Font(size: 11), isSecondary: true)
    var isEditing: Bool { editor != nil }

    private init() {
        var one: (Int) -> Contact? = { _ in nil }
        var letter: (Int) -> String? = { _ in nil }
        let column = TableColumn("", isFlexible: true) { letter($0) ?? one($0)?.name ?? "" }
        column.picture = { row, pixels in one(row).flatMap { Faces.shared.image(of: $0.face, pixels: pixels) } }
        column.pictureSize = 26
        table = TableView([column], style: .inset, rowHeight: 36, showsHeader: false)
        table.allowsMultipleSelection = true
        table.accessibilityLabel = tr("Contacts")
        count.alignment = .center
        inner = SplitView(side: BelowToolbar(ListWithCount(table, count)), main: BelowToolbar(pane), length: 230, limits: 180...360, canCollapse: false)
        inner.minimumMain = 380
        split = SplitView(side: SidebarBackground(side), main: inner, length: 180, limits: 150...280)
        split.minimumMain = 570
        side.accessibilityLabel = tr("Address Books")
        let toggle = ToolbarButton(.sidebar, tr("Address Books")) {}
        add = ToolbarButton(.plus, tr("New Contact")) {}
        window = Window(title: tr("Contacts"), size: Size(920, 600), minimumSize: Size(600, 380), toolbar: Toolbar(leading: [toggle, add], search: search), isFullHeight: true)
        let commands = Commands(split)
        window.content.addSubview(Filling(commands))
        split.setCollapsed(!ContactsSettings.now.showsSidebar, animated: false)
        one = { [unowned self] in if lines.indices.contains($0), case .one(let i) = lines[$0] { shown[i] } else { nil } }
        letter = { [unowned self] in if lines.indices.contains($0), case .letter(let l) = lines[$0] { l } else { nil } }
        table.isHeading = { letter($0) != nil }
        pane.controller = self
        commands.controller = self
        toggle.action = { [unowned self] in toggleSidebar() }
        add.action = { [unowned self] in create() }
        side.onSelect = { [unowned self] in show($0) }
        side.menuOf = { [unowned self] in menu(of: $0) }
        table.onSelect = { [unowned self] rows in select(rows.compactMap { one($0)?.key }) }
        table.onOpen = { [unowned self] _ in edit() }
        table.rowMenu = { [unowned self] rows in rows.isEmpty ? Menu([MenuItem(tr("New Contact"), isEnabled: people.bookForNew != nil) { [unowned self] in create() }]) : menu(of: rows.compactMap(one)) }
        search.onChange = { [unowned self] _ in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.15) { [unowned self] in finish(); refresh(picksFirst: true) }
        }
        search.onClear = { [unowned self] in typing?.cancel(); refresh() }
        search.onEnter = { [unowned self] in finish(); refresh(picksFirst: true); table.focus() }
        search.onLeave = { [unowned self] in table.focus() }
        observation = Books.shared.observe { [unowned self] in reload() }
        Faces.shared.onLoad = { [unowned self] in table.reload(); pane.redraw() }
        window.onClose = { [unowned self] in
            finish()
            typing?.cancel()
            Faces.shared.onLoad = {}
            Self.current = nil
        }
        reload()
        table.focus()
    }

    // MARK: What is seen

    func reload() { people.reload(); refresh() }
    func refresh(picksFirst: Bool = false) {
        let books = people.books, teams = people.teams
        switch place {
        case .book(let id) where Books.shared.hasLoaded && !books.contains { $0.id == id }: place = .all
        case .team(let key) where Books.shared.hasLoaded && !teams.contains { $0.key == key }: place = .all
        default: break
        }
        let smart = ContactsSettings.now.smart
        if case .smart(let id) = place, !smart.contains(where: { $0.id == id }) { place = .all }
        side.groups = [("", [.init(.all, tr("All Contacts"), .people)]), (tr("Address Books"), books.map { .init(.book($0.id), $0.info.name, .person) }), (tr("Groups"), teams.map { .init(.team($0.key), $0.name, .folder) }),
                       (tr("Smart Groups"), smart.map { .init(.smart($0.id), $0.name, .smartGroup) })]
        side.selected = place
        shown = people.find(place, search.text)
        let keys = Set(shown.map(\.key))
        selection = selection.filter(keys.contains)
        if selection.isEmpty && editor == nil || picksFirst && !search.text.isEmpty, let first = shown.first { selection = [first.key] }
        table.emptyMessage = !Books.shared.hasLoaded ? "" : search.text.allSatisfy(\.isWhitespace) ? tr("No Contacts") : tr("Nobody has “\(search.text)” in their card.")
        fillLines()
        table.refresh(count: lines.count, selected: selectedRows)
        count.text = shown.isEmpty ? "" : tr("\(shown.count) cards", one: "\(shown.count) card", count: shown.count)
        add.isEnabled = people.bookForNew != nil
        showCard()
        MainMenu.refresh()
    }
    private func showCard() {
        guard editor == nil else { return }
        let some = selected
        if some.count > 1 { pane.show(words: tr("\(some.count) Contacts", one: "\(some.count) Contact", count: some.count)) } else if let one = some.first { pane.show(one, self) } else { pane.show(words: "") }
    }
    var selected: [Contact] { selection.compactMap { people[$0] } }
    /// A letter above the first of those that begin with it, while the list is in the order of names.
    private func fillLines() {
        lines = []
        var last: String?
        for (i, one) in shown.enumerated() {
            if one.letter != last { lines.append(.letter(one.letter)); last = one.letter }
            lines.append(.one(i))
        }
    }
    private var selectedRows: IndexSet { IndexSet(lines.indices.filter { if case .one(let i) = lines[$0] { selection.contains(shown[i].key) } else { false } }) }
    private func row(of key: String) -> Int? { lines.firstIndex { if case .one(let i) = $0 { shown[i].key == key } else { false } } }

    /// The chosen contacts on paper, one below the other, as on their cards.
    func printPages() -> PrintPages? {
        let some = selected.filter { !$0.person.isGroup }
        guard !some.isEmpty else { return nil }
        let pages = PrintPages(title: some.count == 1 ? some[0].name : tr("\(some.count) Contacts", one: "\(some.count) Contact", count: some.count))
        for (i, one) in some.enumerated() {
            if i > 0 { pages.space(12); pages.line(); pages.space(8) }
            let p = one.person
            pages.heading(one.name.isEmpty ? tr("No Name") : one.name, size: 15)
            let job = p.isCompany ? p.title : [p.title, p.company].filter { !$0.isEmpty }.joined(separator: ", ")
            if !job.isEmpty { pages.text(job, font: Font(size: 10.5), color: Color(hex: 0x555A62)); pages.space(6) }
            for way in p.phones + p.emails { pages.field(way.label, way.value) }
            for way in p.pages { pages.field(way.label == "other" ? "page" : way.label, way.value) }
            for place in p.addresses { pages.field(place.label, place.value.lines.joined(separator: "\n")) }
            if let day = p.birthday { pages.field("birthday", CardView.words(day)) }
            if !p.note.isEmpty { pages.field("note", p.note) }
        }
        return pages
    }
    func select(_ keys: [String]) {
        guard keys != selection else { return }
        finish()
        selection = keys
        showCard()
        MainMenu.refresh()
    }
    /// Selects somebody and brings them into view.
    private func pick(_ key: String) {
        selection = [key]
        refresh()
        if let row = row(of: key) { Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.table.scrollToRow(row) } }
    }
    func show(_ new: Place) {
        finish()
        typing?.cancel()
        (place, search.text) = (new, "")
        selection = []
        refresh()
    }
    func reveal(book: String, item: String) {
        guard people[book + "/" + item] != nil else { return }
        finish()
        (place, search.text) = (.all, "")
        pick(book + "/" + item)
        table.focus()
    }
    func toggleSidebar() {
        split.setCollapsed(!split.isCollapsed)
        ContactsSettings.store.change { $0.showsSidebar = !split.isCollapsed }
    }
    func editSearch() { search.edit() }
    func cardResized() { pane.resized() }

    // MARK: Editing

    func create() {
        finish()
        guard people.bookForNew != nil else { return }
        (editing, selection) = (nil, [])
        search.text = ""
        refreshEmpty()
        begin(nil)
    }
    private func refreshEmpty() { shown = people.find(place, ""); fillLines(); table.refresh(count: lines.count, selected: []) }
    func edit() {
        guard !isEditing, selection.count == 1, let one = selected.first, !people.isFixed(one.book) else { return }
        editing = one.key
        begin(people.person(one.key))
    }
    private func begin(_ person: Person?) {
        let new = CardEditor(person, self)
        editor = new
        pane.show(new)
        new.start()
        MainMenu.refresh()
    }
    /// Keeps what was typed, unless it was to be forgotten.
    func finish(keeps: Bool = true) {
        guard let editor else { return }
        let key = editing, hadKeys = sequence(first: window.focusedView, next: { $0?.superview }).prefix { $0 != nil }.contains { $0 === editor }
        // A field that is left says what is in it.
        if hadKeys { table.focus() }
        (self.editor, editing) = (nil, nil)
        if keeps, editor.draft != editor.old {
            if let key { people.save(editor.draft, since: editor.old, key); return pick(key) }
            if !editor.draft.isEmpty {
                var book = people.bookForNew, team: String?
                switch place {
                case .book(let id) where !people.isFixed(id): book = id
                case .team(let key): if let one = people.teams.first(where: { $0.key == key }), !people.isFixed(one.book) { (book, team) = (one.book, key) }
                default: break
                }
                if let book { let new = people.add(editor.draft, to: book, team: team); people.reload(); if people.find(place, "").contains(where: { $0.key == new }) == false { place = .all }; return pick(new) }
            }
        }
        refresh()
    }
    func delete() {
        let some = selected.filter { !people.isFixed($0.book) }
        guard !some.isEmpty, !isEditing else { return }
        Alert(some.count == 1 ? tr("Delete “\(some[0].name)”?") : tr("Delete \(some.count) contacts?", one: "Delete \(some.count) contact?", count: some.count), message: Books.shared[some[0].book]?.info.account != nil ? tr("They go away on the server and on your other devices, too.") : "", style: .warning)
            .button(tr("Delete"), role: .destructive) { [unowned self] in
                let rows = shown.indices.filter { selection.contains(shown[$0].key) }, gone = Set(some.map(\.key))
                let next = rows.last.flatMap { i in shown[i...].first { !gone.contains($0.key) } ?? shown[..<i].last { !gone.contains($0.key) } }
                selection = next.map { [$0.key] } ?? []
                people.delete(some)
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func showMap(_ place: Person.Address) {
        Alert(tr("Show this address on a map?"), message: tr("It is sent to openstreetmap.org, which opens in your browser.")).button(tr("Show")) {
            var url = URLComponents(string: "https://www.openstreetmap.org/search")!
            url.queryItems = [URLQueryItem(name: "query", value: place.lines.joined(separator: ", "))]
            _ = Launcher.run(["xdg-open", url.string!])
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }

    // MARK: Menus

    func menu(of some: [Contact]) -> Menu? {
        let can = some.contains { !people.isFixed($0.book) }, book = some.first?.book ?? "", teams = people.teams.filter { $0.book == book && !people.isFixed($0.book) }
        var items = [MenuItem(tr("Edit"), isEnabled: can && some.count == 1) { [unowned self] in edit() }, .separator]
        items.append(MenuItem(tr("Groups"), submenu: Menu(teams.map { team in
            let isIn = some.allSatisfy { team.members.contains($0.person.uid) }
            return MenuItem(team.name, state: isIn ? .on : .off) { [unowned self] in people.set(some, in: team, !isIn) }
        } + (teams.isEmpty ? [] : [.separator]) + [MenuItem(tr("New Group…"), isEnabled: can) { [unowned self] in newTeam(with: some) }])))
        if people.books.count > 1 {
            items.append(MenuItem(tr("Move to"), submenu: Menu(people.books.filter { !people.isFixed($0.id) }.map { one in
                MenuItem(one.info.name, isEnabled: can, state: some.allSatisfy { $0.book == one.id } ? .on : .off) { [unowned self] in people.move(some, to: one.id) }
            })))
        }
        items += [.separator, MenuItem(tr("Make This My Card"), isEnabled: some.count == 1 && ContactsSettings.now.me != some[0].person.uid) { [unowned self] in makeMine(some[0]) },
                  MenuItem(tr("Merge Selected Cards"), isEnabled: canMerge(some)) { [unowned self] in merge(some) }, .separator,
                  MenuItem(tr("Copy")) { [unowned self] in copy(some) }, MenuItem(tr("Share"), submenu: Menu(shareItems(some))), MenuItem(tr("Export…")) { [unowned self] in Sheets.export(some, self) }, .separator, MenuItem(tr("Delete…"), isEnabled: can) { [unowned self] in delete() }]
        return Menu(items)
    }
    func copy(_ some: [Contact]) {
        Clipboard.shared.copy(some.map { one in
            let p = one.person
            return ([p.name] + (p.isCompany ? [] : [p.company]).filter { !$0.isEmpty && $0 != p.name } + (p.phones + p.emails + p.pages).map(\.value) + p.addresses.map { $0.value.lines.joined(separator: "\n") }).joined(separator: "\n")
        }.joined(separator: "\n\n"))
    }
    private func menu(of place: Place) -> Menu? {
        switch place {
        case .all: return Menu([MenuItem(tr("New Address Book…")) { [unowned self] in newBook() }, MenuItem(tr("New Group…"), isEnabled: people.bookForNew != nil) { [unowned self] in newTeam() },
                                MenuItem(tr("New Smart Group…")) { [unowned self] in newSmartGroup() }])
        case .smart(let id):
            guard let group = ContactsSettings.now.smart.first(where: { $0.id == id }) else { return nil }
            return Menu([MenuItem(tr("Edit Smart Group…")) { [unowned self] in editSmartGroup(group) }, MenuItem(tr("Export…")) { [unowned self] in Sheets.export(people.find(place, ""), self, name: group.name) }, .separator,
                         MenuItem(tr("Delete Smart Group")) { ContactsSettings.store.change { $0.smart.removeAll { $0.id == id } } }])
        case .book(let id):
            guard let info = Books.shared[id]?.info else { return nil }
            return Menu([MenuItem(tr("Change Name…")) { [unowned self] in BookSheet.show(.people, info, on: window) }, MenuItem(tr("Export…")) { [unowned self] in Sheets.export(people.find(place, ""), self, name: info.name) }, .separator,
                         MenuItem(tr("New Group…"), isEnabled: !info.isReadOnly) { [unowned self] in newTeam(in: id) }, .separator,
                         MenuItem(tr("Delete…"), isEnabled: !info.isReadOnly) { [unowned self] in BookSheet.delete(info, .people, on: window) }])
        case .team(let key):
            guard let team = people.teams.first(where: { $0.key == key }) else { return nil }
            let can = !people.isFixed(team.book)
            return Menu([MenuItem(tr("Rename…"), isEnabled: can) { [unowned self] in ask(tr("Rename “\(team.name)”"), team.name, tr("Rename")) { People.shared.rename(team, $0) } },
                         MenuItem(tr("Export…")) { [unowned self] in Sheets.export(people.find(place, ""), self, name: team.name) }, .separator,
                         MenuItem(tr("Delete Group"), isEnabled: can) { [unowned self] in people.delete(team) }])
        }
    }
    // MARK: My Card, smart groups, duplicates and sharing

    func makeMine(_ one: Contact) { ContactsSettings.store.change { $0.me = one.person.uid }; pane.forget(); refresh() }
    var mine: Contact? { ContactsSettings.now.me.flatMap { me in people.all.first { $0.person.uid == me } } }
    func goToMine() { guard let mine else { return }; reveal(book: mine.book, item: mine.item) }
    func newSmartGroup() {
        SmartGroupSheet.show(nil, on: window) { [weak self] group in
            ContactsSettings.store.change { $0.smart.append(group) }
            self?.show(.smart(group.id))
        }
    }
    func editSmartGroup(_ old: SmartGroup) {
        SmartGroupSheet.show(old, on: window) { [weak self] group in
            ContactsSettings.store.change { s in if let i = s.smart.firstIndex(where: { $0.id == group.id }) { s.smart[i] = group } }
            self?.refresh()
        }
    }
    /// Two or more cards in one address book that can be changed.
    func canMerge(_ some: [Contact]) -> Bool { some.count > 1 && Set(some.map(\.book)).count == 1 && !people.isFixed(some[0].book) }
    func merge(_ some: [Contact]) {
        guard canMerge(some) else { return }
        let keep = some[0]
        Duplicates.merge([some], title: tr("Merge Cards", context: "undo"))
        people.reload()
        pick(keep.key)
    }
    func lookForDuplicates() {
        let groups = Duplicates.find(people.all).filter { !people.isFixed($0[0].book) }
        guard !groups.isEmpty else { Alert(tr("No duplicates were found.")).show(on: window); return }
        let cards = groups.reduce(0) { $0 + $1.count - 1 }
        let names = groups.prefix(5).map { $0[0].name }.joined(separator: ", ") + (groups.count > 5 ? ", …" : "")
        Alert(tr("\(cards) cards are duplicates of others. Merge them?", one: "\(cards) card is a duplicate of another. Merge it?", count: cards), message: names)
            .button(tr("Merge")) { [unowned self] in Duplicates.merge(groups, title: tr("Merge Cards", context: "undo")); reload() }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func shareItems(_ some: [Contact]) -> [MenuItem] {
        [MenuItem(tr("Mail")) { [unowned self] in Sharing.mail(some, on: window) }, MenuItem(tr("Save as vCard…")) { [unowned self] in Sheets.export(some, self) }]
    }
    func share(_ some: [Contact], from view: View) { Menu(shareItems(some)).open(below: view) }

    func newBook() { BookSheet.show(.people, on: window) { [weak self] in self?.show(.book($0.id)) } }
    func newTeam(with some: [Contact] = [], in book: String? = nil) {
        var book = book ?? some.first?.book
        if book == nil, case .book(let id) = place, !people.isFixed(id) { book = id }
        guard let book = book ?? people.bookForNew else { return }
        ask(tr("New Group"), "", tr("Create")) { [weak self] name in
            guard let self else { return }
            let key = people.newTeam(name, in: book, with: some)
            people.reload()
            show(.team(key))
        }
    }
    private func ask(_ title: String, _ text: String, _ button: String, _ done: @escaping (String) -> Void) {
        let field = TextField(text, placeholder: tr("Name")), alert = Alert(title)
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        alert.button(button) { let name = field.text.trimmingCharacters(in: .whitespaces); if !name.isEmpty { done(String(name.prefix(200))) } }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        alert.setReady(!text.isEmpty)
    }
}

/// Has what the Edit menu does wherever no text is.
private final class Commands: View {
    weak var controller: ContactsWindow?
    private let inner: View
    init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    override func layout() { inner.frame = bounds }
    override func canPerform(_ command: EditCommand) -> Bool {
        guard let controller, !controller.isEditing else { return false }
        switch command {
        case .undo: return Books.shared.undoTitle != nil
        case .redo: return Books.shared.redoTitle != nil
        case .copy: return !controller.selected.isEmpty
        case .delete: return controller.selected.contains { !People.shared.isFixed($0.book) }
        default: return false
        }
    }
    override func perform(_ command: EditCommand) {
        switch command {
        case .undo: Books.shared.undo()
        case .redo: Books.shared.redo()
        case .copy: if let controller { controller.copy(controller.selected) }
        case .delete: controller?.delete()
        default: break
        }
    }
    override func title(of command: EditCommand) -> String? {
        switch command { case .undo: Books.shared.undoTitle.map { tr("Undo \($0)") }; case .redo: Books.shared.redoTitle.map { tr("Redo \($0)") }; default: nil }
    }
}

/// Holds the card, and its buttons below it.
final class CardPane: View {
    weak var controller: ContactsWindow?
    private var scroller: ScrollView?, key = ""
    private let words = Label("", font: Font(size: 17), isSecondary: true)
    private let edit = Button(tr("Edit")) {}, done = Button(tr("Done"), style: .prominent) {}, cancel = Button(tr("Cancel")) {}
    private let shareButton = ToolbarButton(.share, tr("Share")) {}
    private(set) var isEmpty = true
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        words.alignment = .center
        for view in [words, edit, done, cancel, shareButton] as [View] { addSubview(view); view.isHidden = true }
        shareButton.action = { [unowned self] in if let controller, let last { controller.share([last], from: shareButton) } }
        edit.action = { [unowned self] in controller?.edit() }
        done.action = { [unowned self] in controller?.finish() }
        cancel.action = { [unowned self] in controller?.finish(keeps: false) }
    }
    private func fill(_ view: View?) {
        scroller?.removeFromSuperview()
        scroller = view.map { let s = ScrollView(Narrow($0)); s.background = { $0.fieldBackground }; return s }
        if let scroller { addSubview(scroller) }
        setNeedsLayout()
        setNeedsDisplay()
        accessibilityChanged()
    }
    private var last: Contact?, about = ""
    func show(_ one: Contact, _ c: ContactsWindow) {
        // Read again only if something in it is another one, so that it stays where it was scrolled to.
        let about = "\(Books.shared[one.book]?.info.name ?? "")|\(People.shared.teams.filter { $0.members.contains(one.person.uid) }.map(\.name))|\(People.shared.isFixed(one.book))|\(ContactsSettings.now.me == one.person.uid)"
        guard one != last || about != self.about || scroller == nil else { return }
        (last, self.about, isEmpty) = (one, about, false)
        words.isHidden = true
        (edit.isHidden, done.isHidden, cancel.isHidden, shareButton.isHidden) = (People.shared.isFixed(one.book), true, true, false)
        fill(CardView.make(one, c))
    }
    func show(words text: String) {
        (last, isEmpty) = (nil, true)
        (words.text, words.isHidden) = (text, text.isEmpty)
        (edit.isHidden, done.isHidden, cancel.isHidden, shareButton.isHidden) = (true, true, true, true)
        fill(nil)
    }
    func show(_ editor: CardEditor) {
        (last, isEmpty) = (nil, false)
        words.isHidden = true
        (edit.isHidden, done.isHidden, cancel.isHidden, shareButton.isHidden) = (true, false, false, true)
        fill(editor)
    }
    func resized() { setNeedsLayout(); scroller?.setNeedsLayout() }
    /// What is shown is made again next time, such as after My Card changed.
    func forget() { last = nil }
    func redraw() { if let scroller { Self.faces(in: scroller.document).forEach { $0.setNeedsDisplay() } } }
    private static func faces(in view: View) -> [View] { view is FaceView ? [view] : view.subviews.flatMap(faces) }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft, bar = 48.0
        scroller?.frame = Rect(0, 0, w, max(0, bounds.height - bar))
        words.frame = Rect(20, max(0, bounds.height / 2 - 24), w - 40, 24)
        shareButton.frame = Rect(rtl ? w - 24 - 28 : 20, bounds.height - bar + 10, 28, 28)
        var x = w - 24
        for button in [done.isHidden ? edit : done, cancel] {
            let size = button.naturalSize()
            x -= size.width
            button.frame = Rect(rtl ? w - x - size.width : x, bounds.height - bar + ((bar - size.height) / 2).rounded(), size.width, size.height)
            x -= 8
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.fieldBackground)
        if scroller != nil { canvas.fill(Rect(0, bounds.height - 48, bounds.width, 1), theme.separator) }
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard let controller, controller.isEditing, !event.isRepeat else { return false }
        switch event.key {
        case .escape: controller.finish(keeps: false)
        case .returnKey where event.modifiers.isEmpty: controller.finish()
        default: return false
        }
        return true
    }
}
/// The list, and below it how many cards it has.
private final class ListWithCount: View {
    private let list: View, count: Label
    init(_ list: View, _ count: Label) { (self.list, self.count) = (list, count); super.init(); addSubview(list); addSubview(count) }
    override func layout() {
        list.frame = Rect(0, 0, bounds.width, max(0, bounds.height - 28))
        count.frame = Rect(8, bounds.height - 24, bounds.width - 16, 18)
    }
}
extension Symbol {
    static let smartGroup = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M7.5 10.2 L9.2 11.8 M10.8 11.8 L12.5 10.2 M10 9 V9.1")
}

/// Lines that are too long are hard to read.
private final class Narrow: View {
    private let inner: View
    private static let most = 620.0
    init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let w = width ?? 500; return Size(w, inner.naturalSize(forWidth: min(w, Self.most)).height) }
    override func layout() { let w = min(bounds.width, Self.most); inner.frame = Rect(((bounds.width - w) / 2).rounded(), 0, w, inner.naturalSize(forWidth: w).height) }
}
