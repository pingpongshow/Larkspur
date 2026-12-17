import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The window of Notes: folders and tags at the side, the notes of one in a list or a gallery,
/// and the note that is open.
final class NotesWindow {
    private(set) static var current: NotesWindow?
    static func show(token: String? = nil) {
        if current == nil { current = NotesWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    let editor = Editor()
    private let side = NotesSide()
    private let search = SearchField(tr("Search"))
    private let list = GridView(tileWidth: 100_000), gallery = GridView(tileWidth: 176)
    private let listPane: ListPane, galleryPane: ListPane
    private let inner: SplitView, outer: SplitView
    private let content: Content
    private var lookButtons: [ToolbarButton] = [], deleteButton: ToolbarButton!, back: ToolbarButton!
    private var formatButtons: [ToolbarButton] = []
    private var observation: Observation?, typing: EventLoop.Timer?
    private(set) var place: Place
    /// The notes shown, with the sections they are in.
    private(set) var notes: [Note] = []
    private var sections: [GridView.Section] = []
    /// In the gallery, a note that was opened fills the window.
    private var isGalleryOpen = false

    private init() {
        let s = NotesSettings.now
        place = s.place
        listPane = ListPane(list)
        galleryPane = ListPane(gallery)
        inner = SplitView(side: BelowToolbar(listPane), main: BelowToolbar(editor), length: s.list, limits: 220...480, canCollapse: true)
        inner.minimumMain = 320
        content = Content(inner, BelowToolbar(galleryPane))
        outer = SplitView(side: SidebarBackground(side), main: content, length: s.side, limits: 170...360)
        outer.minimumMain = 560
        let toggle = ToolbarButton(.sidebar, tr("Sidebar")) {}
        func b(_ s: Symbol, _ t: String, _ f: @escaping (NotesWindow) -> Void) -> ToolbarButton { ToolbarButton(s, t) { if let w = NotesWindow.current { f(w) } } }
        let listButton = b(.list, tr("List")) { $0.setLook(.list) }, galleryButton = b(.gallery, tr("Gallery")) { $0.setLook(.gallery) }
        lookButtons = [listButton, galleryButton]
        deleteButton = b(.trash, tr("Delete")) { $0.deleteSelected() }
        back = b(.chevronLeft, tr("Back")) { $0.closeGalleryNote() }
        let compose = b(.compose, tr("New Note")) { $0.newNote() }
        let format = b(.textFormat, tr("Format")) { _ in }
        format.menuOnPress = { Menu(MainMenu.formatItems()) }
        format.hasMenuIndicator = true
        let checklist = b(.checklist, tr("Checklist")) { $0.editor.text.setKind($0.editor.text.currentParagraph.kind == .checklist ? .body : .checklist) }
        let table = b(.table, tr("Table")) { $0.editor.textToTable() }
        let attach = b(.clip, tr("Attachments")) { $0.editor.chooseFiles() }
        let lock = b(.lock, tr("Lock")) { _ in }
        lock.menuOnPress = { Menu(NotesWindow.current?.lockItems() ?? []) }
        lock.hasMenuIndicator = true
        let share = b(.share, tr("Share")) { _ in }
        share.menuOnPress = { Menu(NotesWindow.current?.shareItems() ?? []) }
        formatButtons = [format, checklist, table, attach, lock, share]
        // In groups on plates, as in Notes on the Mac: the view, writing, what is in a note, giving it away.
        let leading: [View] = [toggle, back, ToolbarCapsule(lookButtons), ToolbarCapsule([deleteButton])]
        let trailing: [View] = [ToolbarCapsule([compose]), ToolbarCapsule([format, checklist, table, attach]), ToolbarCapsule([lock, share])]
        window = Window(title: tr("Notes"), size: Size(1120, 720), minimumSize: Size(760, 440), toolbar: Toolbar(leading: leading, trailing: trailing, search: search), isFullHeight: true)
        window.content.addSubview(Filling(Commands(outer, self)))
        outer.setCollapsed(!s.showsSidebar, animated: false)
        toggle.action = { [unowned self] in toggleSidebar() }
        outer.onChange = { [unowned self] in NotesSettings.store.change { $0.side = outer.length } }
        inner.onChange = { [unowned self] in if !inner.isCollapsed { NotesSettings.store.change { $0.list = inner.length } } }

        for (grid, isGallery) in [(list, false), (gallery, true)] {
            grid.accessibilityLabel = tr("Notes")
            grid.allowsMultipleSelection = true
            grid.makeTile = { [unowned self] i in NoteTile(isGallery: isGallery) { [unowned self] in notes.indices.contains($0) ? (notes[$0], showsFolder) : nil } }
            grid.onSelect = { [unowned self] _ in selectionChanged() }
            grid.onOpen = { [unowned self] i in if isGallery { openInGallery(i) } else { editor.focusText() } }
            grid.tileMenu = { [unowned self] rows in rows.isEmpty ? nil : Menu(noteItems(rows.compactMap { notes.indices.contains($0) ? notes[$0] : nil })) }
        }
        (list.gap, list.margin) = (0, 8)
        list.tileHeight = { [unowned self] _ in showsFolder ? 70 : 56 }
        (gallery.gap, gallery.margin) = (18, 20)
        gallery.tileHeight = { _ in 214 }
        gallery.onSpace = { [unowned self] in if let i = gallery.lead { openInGallery(i) } }
        side.list.onSelect = { [unowned self] in show($0) }
        side.list.menuOf = { [unowned self] in sideMenu($0) }
        side.onNewFolder = { [unowned self] in newFolder() }
        search.onChange = { [unowned self] _ in typing?.cancel(); typing = Application.shared.loop.schedule(after: 0.15) { [unowned self] in refresh(); scrollToStart() } }
        search.onClear = { [unowned self] in typing?.cancel(); refresh() }
        search.onEnter = { [unowned self] in grid.focus(); if grid.selected.isEmpty, !notes.isEmpty { grid.selected = [0] } }
        search.onLeave = { [unowned self] in grid.focus() }
        editor.onChange = { [unowned self] in grid.refresh() }
        observation = Library.shared.observe { [unowned self] in refresh() }
        window.onClose = { [unowned self] in editor.saveNow(); typing?.cancel(); Self.current = nil }
        content.showsGallery = s.look == .gallery
        refresh()
        // The note that was open last.
        if let id = s.note, let i = notes.firstIndex(where: { $0.id == id }) { grid.selected = [i]; grid.scroll(to: i, animated: false) }
        else if !notes.isEmpty, s.look == .list { list.selected = [0] }
        selectionChanged()
        grid.focus()
    }

    private var grid: GridView { NotesSettings.now.look == .gallery && !isGalleryOpen ? gallery : list }
    private var isSearching: Bool { !search.text.allSatisfy(\.isWhitespace) }
    private var showsFolder: Bool {
        if isSearching { return true }
        switch place { case .folder(let id): return Library.shared.folder(id)?.isSmart == true; default: return !place.isDeleted }
    }

    // MARK: The list

    func refresh() {
        let lib = Library.shared
        if case .folder(let id) = place, lib.folder(id) == nil { place = .folder(lib.home(of: nil)) }
        if case .tag(let t) = place, !lib.tags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { place = .tags }
        side.fill(place)
        let keep = Set(selected.map(\.id))
        var found: [Note]
        if isSearching {
            found = lib.search(search.text)
        } else {
            found = lib.notes(in: place)
        }
        let s = NotesSettings.now
        func earlier(_ a: Note, _ b: Note) -> Bool {
            switch s.sort {
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .created: return s.newestFirst ? a.created > b.created : a.created < b.created
            case .edited: return s.newestFirst ? a.modified > b.modified : a.modified < b.modified
            }
        }
        found.sort(by: earlier)
        var groups: [(String, [Note])] = []
        if isSearching {
            let words = search.text.lowercased()
            let top = found.filter { $0.title.lowercased().contains(words) }.prefix(3)
            if !top.isEmpty, found.count > 4 { groups.append((tr("Top Hits"), Array(top))) }
            groups.append((tr("Notes"), found.filter { n in !groups.contains { $0.1.contains(n) } }))
        } else {
            let pinned = place.isDeleted ? [] : found.filter(\.isPinned), rest = place.isDeleted ? found : found.filter { !$0.isPinned }
            if !pinned.isEmpty { groups.append((tr("Pinned"), pinned)) }
            if s.groupsByDate, s.sort != .title {
                for (title, some) in Self.byDate(rest, created: s.sort == .created) { groups.append((title, some)) }
            } else if !rest.isEmpty { groups.append((pinned.isEmpty ? "" : tr("Notes"), rest)) }
        }
        groups = groups.filter { !$0.1.isEmpty }
        notes = groups.flatMap(\.1)
        sections = groups.map { GridView.Section($0.0, count: $0.1.count) }
        let selection = IndexSet(notes.indices.filter { keep.contains(notes[$0].id) })
        for g in [list, gallery] { g.show(sections, selected: selection) }
        let empty = isSearching ? tr("No Results") : place.isDeleted ? tr("No Notes") : tr("No Notes")
        (list.emptyMessage, gallery.emptyMessage) = (empty, empty)
        window.subtitle = notes.isEmpty ? "" : tr("\(notes.count) notes", one: "\(notes.count) note", count: notes.count)
        window.title = isSearching ? tr("Search Results") : place.title
        deleteButton.isEnabled = !selected.isEmpty
        lookButtons[0].isOn = s.look == .list
        lookButtons[1].isOn = s.look == .gallery
        back.isHidden = !isGalleryOpen
        editor.searchWords = isSearching ? search.text.split(separator: " ").map(String.init) : []
        editor.refreshFromLibrary()
        if selection.isEmpty, editor.note != nil, !isGalleryOpen { editor.show(nil, emptyText: notes.isEmpty ? "" : tr("No Note Selected")) }
        updateButtons()
        MainMenu.refresh()
    }
    /// Today, Yesterday, the last week and month, the months of this year, and years before.
    static func byDate(_ notes: [Note], created: Bool, now: Date = Date(), month: (Date) -> String = { DateWords.text($0, "LLLL") }) -> [(String, [Note])] {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        var out: [(String, [Note])] = []
        func add(_ title: String, _ n: Note) { if out.last?.0 == title { out[out.count - 1].1.append(n) } else if let i = out.firstIndex(where: { $0.0 == title }) { out[i].1.append(n) } else { out.append((title, [n])) } }
        for n in notes {
            let d = created ? n.created : n.modified
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: today).day ?? 0
            if days <= 0 { add(tr("Today"), n) }
            else if days == 1 { add(tr("Yesterday"), n) }
            else if days < 7 { add(tr("Previous 7 Days"), n) }
            else if days < 30 { add(tr("Previous 30 Days"), n) }
            else if cal.component(.year, from: d) == cal.component(.year, from: now) { add(month(d), n) }
            else { add(String(cal.component(.year, from: d)), n) }
        }
        return out
    }
    var selected: [Note] { grid.selected.compactMap { notes.indices.contains($0) ? notes[$0] : nil } }
    private func selectionChanged() {
        let some = selected
        deleteButton.isEnabled = !some.isEmpty
        if NotesSettings.now.look == .list || isGalleryOpen {
            let one = some.count == 1 ? some[0] : nil
            if one?.id != editor.note?.id { editor.show(one, emptyText: some.count > 1 ? tr("\(some.count) notes selected", one: "\(some.count) note selected", count: some.count) : notes.isEmpty ? "" : tr("No Note Selected")) }
        }
        if let one = some.first, some.count == 1 { NotesSettings.store.change { $0.note = one.id } }
        updateButtons()
        MainMenu.refresh()
    }
    private func updateButtons() {
        let can = editor.isOpen && editor.note?.deleted == nil
        for b in formatButtons.prefix(4) { b.isEnabled = can }
        formatButtons[4].isEnabled = editor.note != nil
        formatButtons[5].isEnabled = editor.isOpen
    }
    private func scrollToStart() { list.scrollToStart(); gallery.scrollToStart() }

    // MARK: Places

    func show(_ p: Place) {
        if isSearching { search.text = "" }
        closeGalleryNote(refreshes: false)
        place = p
        NotesSettings.store.change { $0.place = p }
        for g in [list, gallery] { g.selected = [] }
        refresh()
        scrollToStart()
        if NotesSettings.now.look == .list, !notes.isEmpty { list.selected = [0] }
        selectionChanged()
    }
    /// Opens a note wherever it is.
    func reveal(_ id: String) {
        guard let n = Library.shared.notes[id] else { return }
        if !notes.contains(where: { $0.id == id }) { show(n.deleted != nil ? .deleted(Library.shared.account(of: n)) : .folder(n.folder)) }
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        if NotesSettings.now.look == .gallery { openInGallery(i) } else { list.selected = [i]; list.scroll(to: i) }
        selectionChanged()
    }
    func setLook(_ look: NotesSettings.Look) {
        let keep = selected
        NotesSettings.store.change { $0.look = look }
        isGalleryOpen = false
        content.showsGallery = look == .gallery
        inner.setCollapsed(false, animated: false)
        refresh()
        let rows = IndexSet(notes.indices.filter { i in keep.contains { $0.id == notes[i].id } })
        grid.selected = rows
        if let first = rows.first { grid.scroll(to: first, animated: false) }
        if look == .gallery { editor.show(nil) } else { selectionChanged() }
        grid.focus()
    }
    private func openInGallery(_ i: Int) {
        guard notes.indices.contains(i) else { return }
        isGalleryOpen = true
        content.showsGallery = false
        inner.setCollapsed(true, animated: false)
        list.selected = [i]
        editor.show(notes[i])
        back.isHidden = false
        updateButtons()
        editor.focusText()
    }
    func closeGalleryNote(refreshes: Bool = true) {
        guard isGalleryOpen else { return }
        let id = editor.note?.id
        editor.show(nil)
        isGalleryOpen = false
        content.showsGallery = true
        back.isHidden = true
        if refreshes { refresh() }
        if let id, let i = notes.firstIndex(where: { $0.id == id }) { gallery.selected = [i]; gallery.scroll(to: i) }
        gallery.focus()
    }
    func toggleSidebar() {
        outer.setCollapsed(!outer.isCollapsed)
        NotesSettings.store.change { $0.showsSidebar = !outer.isCollapsed }
    }
    func editSearch() { search.edit() }
    func nextFound(_ by: Int) { editor.nextMark(by) }

    // MARK: Notes

    func newNote() {
        editor.saveNow()
        if isSearching { search.text = "" }
        if place.isDeleted { show(.folder(Library.shared.home(of: place.account))) }
        let s = NotesSettings.now
        var body = NoteBody()
        body.text = RichText("", paragraph: RichText.Paragraph(s.startsWith.kind))
        if s.paper != .none { body.paper = s.paper }
        var target = place.target
        if case .folder(let id) = place, Library.shared.folder(id)?.isSmart == true { target = Library.shared.home(of: s.defaultAccount.flatMap { a in Sync.shared.accounts.contains { $0.id == a } ? a : nil }) }
        if case .all(nil) = place, let a = s.defaultAccount, Sync.shared.accounts.contains(where: { $0.id == a }) { target = Library.shared.home(of: a) }
        // In a tag, a new note has it.
        if case .tag(let t) = place {
            body.text = RichText.joined([RichText("", paragraph: RichText.Paragraph(s.startsWith.kind)), RichText("#" + t + " ")])
        }
        let n = Library.shared.new(in: target, body: body)
        refresh()
        if let i = notes.firstIndex(where: { $0.id == n.id }) {
            if s.look == .gallery { openInGallery(i) } else { list.selected = [i]; list.scroll(to: i); selectionChanged() }
        }
        editor.focusStart()
    }
    func deleteSelected() {
        let some = selected
        guard !some.isEmpty else { return }
        editor.saveNow()
        if some.allSatisfy({ $0.deleted != nil }) {
            let alert = Alert(some.count == 1 ? tr("Delete this note immediately?") : tr("Delete \(some.count) notes immediately?", one: "Delete \(some.count) note immediately?", count: some.count), message: tr("You can’t undo this action."), style: .warning)
            alert.button(tr("Delete"), role: .destructive) { [weak self] in for n in some { Library.shared.erase(n.id) }; self?.afterRemoving() }
                .button(tr("Cancel"), role: .cancel).show(on: window)
            return
        }
        let first = grid.selected.first ?? 0
        for n in some { Library.shared.delete(n.id) }
        afterRemoving(near: first)
    }
    private func afterRemoving(near i: Int = 0) {
        refresh()
        if !notes.isEmpty, NotesSettings.now.look == .list || isGalleryOpen {
            if isGalleryOpen { closeGalleryNote() } else { list.selected = [min(i, notes.count - 1)]; selectionChanged() }
        } else { editor.show(nil, emptyText: notes.isEmpty ? "" : tr("No Note Selected")) }
    }
    func togglePin(_ some: [Note]) {
        let on = !some.allSatisfy(\.isPinned)
        for n in some { Library.shared.set(n.id) { $0.isPinned = on } }
    }
    func duplicate(_ n: Note) {
        editor.saveNow()
        guard var body = n.isLocked ? Lock.body(n.id) : Library.shared.body(n.id) else { return }
        // Pictures and files are copied, so that each keeps its own.
        var renamed: [String: String] = [:]
        for (id, a) in body.attachments {
            let new = a.kind == .table ? UUID().uuidString : (Lock.data(id, in: body).map { Library.shared.keep($0) } ?? UUID().uuidString)
            renamed[id] = new
            var copy = a; copy.data = nil
            body.attachments[new] = copy
            body.attachments[id] = nil
        }
        for r in body.text.runs { if let id = r.style.attachment, let new = renamed[id] { body.text.setStyle(r.range) { $0.attachment = new } } }
        var copy = Library.shared.new(in: n.folder, body: body)
        copy.isPinned = n.isPinned
        Library.shared.save(copy, touches: false)
        if n.isLocked { Lock.lock(copy.id) }
    }
    func move(_ some: [Note], to folder: String) {
        editor.saveNow()
        let lib = Library.shared, account = lib.folder(folder)?.account
        for n in some {
            // Locked notes stay on this computer.
            if n.isLocked, account != nil { continue }
            if n.deleted != nil { lib.restore(n.id) }
            lib.set(n.id) { $0.folder = folder }
            // To another account, it is a new note there.
            if lib.account(of: n) != account, let remote = n.remote, let old = lib.account(of: n) { Erased.add(remote, account: old); lib.set(n.id) { $0.remote = nil } }
            else if n.remote != nil { lib.set(n.id) { $0.isDirty = true } }
        }
        Sync.shared.changed()
    }
    func recover(_ some: [Note]) { for n in some { Library.shared.restore(n.id) } }

    // MARK: Menus

    func noteItems(_ some: [Note]) -> [MenuItem] {
        guard !some.isEmpty else { return [] }
        let lib = Library.shared
        if some.allSatisfy({ $0.deleted != nil }) {
            return [MenuItem(tr("Recover"), symbol: .putBack) { [weak self] in self?.recover(some) },
                    MenuItem(tr("Move To"), symbol: .folderArrow, submenu: Menu(moveItems(some))), .separator,
                    MenuItem(tr("Delete Immediately…"), symbol: .trash) { [weak self] in self?.deleteSelected() }]
        }
        var items: [MenuItem] = [MenuItem(some.allSatisfy(\.isPinned) ? tr("Unpin Note") : tr("Pin Note"), symbol: .pin) { [weak self] in self?.togglePin(some) }]
        if some.count == 1, lib.account(of: some[0]) == nil {
            items.append(MenuItem(some[0].isLocked ? tr("Remove Lock") : tr("Lock Note"), symbol: some[0].isLocked ? .unlocked : .lock) { [weak self] in self?.toggleLock(some[0]) })
        }
        items += [.separator, MenuItem(tr("Move To"), symbol: .folderArrow, submenu: Menu(moveItems(some)))]
        if some.count == 1 { items.append(MenuItem(tr("Duplicate"), symbol: .duplicate) { [weak self] in self?.duplicate(some[0]) }) }
        if some.count == 1, !some[0].isLocked {
            items += [.separator, MenuItem(tr("Copy Link"), symbol: .link) { Clipboard.shared.copy("larkspur-note:" + some[0].id) }]
        }
        items += [.separator, MenuItem(tr("Delete"), symbol: .trash) { [weak self] in self?.deleteSelected() }]
        return items
    }
    func moveItems(_ some: [Note]) -> [MenuItem] {
        let lib = Library.shared
        var out: [MenuItem] = []
        let groups: [(String?, String)] = [(nil, tr("On My Computer"))] + Sync.shared.accounts.map { ($0.id, $0.title) }
        for (account, title) in groups {
            let folders = lib.folders(of: account)
            guard !folders.isEmpty else { continue }
            if groups.count > 1 { out.append(.heading(title)) }
            for (f, depth) in folders {
                let here = some.allSatisfy { $0.folder == f.id && $0.deleted == nil }
                let item = MenuItem(String(repeating: "    ", count: depth) + f.name, symbol: .folder, isEnabled: !here) { [weak self] in self?.move(some, to: f.id) }
                if account != nil, some.contains(where: \.isLocked) { item.isEnabled = false }
                out.append(item)
            }
        }
        return out
    }
    func toggleLock(_ n: Note) {
        if n.isLocked {
            LockSheets.ask(on: window) { [weak self] in
                self?.editor.saveNow()
                Lock.unlock(n.id)
                self?.editor.reload()
            }
        } else {
            guard Library.shared.account(of: n) == nil else {
                Alert(tr("Notes in mail accounts can’t be locked."), message: tr("Move the note to a folder on this computer to lock it.")).show(on: window)
                return
            }
            LockSheets.ask(on: window) { [weak self] in
                self?.editor.saveNow()
                Lock.lock(n.id)
                self?.editor.reload()
            }
        }
    }
    func lockItems() -> [MenuItem] {
        guard let n = editor.note else { return [] }
        var out: [MenuItem] = []
        if Library.shared.account(of: n) == nil { out.append(MenuItem(n.isLocked ? tr("Remove Lock") : tr("Lock Note")) { [weak self] in self?.toggleLock(n) }) }
        out.append(MenuItem(tr("Close All Locked Notes"), isEnabled: Lock.isOpen) { [weak self] in self?.editor.saveNow(); Lock.close(); self?.editor.reload() })
        return out
    }
    func shareItems() -> [MenuItem] {
        guard editor.isOpen else { return [] }
        return [
            MenuItem(tr("Copy"), symbol: .copy) { [weak self] in self?.copyNote() },
            MenuItem(tr("Export as PDF…"), symbol: .document) { [weak self] in self?.exportPDF() },
            MenuItem(tr("Export as Markdown…"), symbol: .export) { [weak self] in self?.exportMarkdown() },
            MenuItem(tr("Send by Mail"), symbol: .share) { [weak self] in self?.mail() },
        ]
    }
    private func sideMenu(_ p: Place) -> Menu? {
        let lib = Library.shared
        switch p {
        case .folder(let id):
            guard let f = lib.folder(id) else { return nil }
            var items: [MenuItem] = []
            if f.isSmart {
                items += [MenuItem(tr("Edit Smart Folder…")) { [weak self] in self?.editSmart(f) }, MenuItem(tr("Rename Folder…")) { [weak self] in self?.rename(f) }, .separator,
                          MenuItem(tr("Delete Folder")) { lib.remove(f.id) }]
            } else {
                items += [MenuItem(tr("New Folder")) { [weak self] in self?.newFolder(in: f) }, .separator, MenuItem(tr("Rename Folder…"), isEnabled: f.parent != nil || f.account == nil) { [weak self] in self?.rename(f) },
                          MenuItem(tr("Delete Folder…"), isEnabled: f.id != Library.notesFolder && !(f.account != nil && f.parent == nil)) { [weak self] in self?.deleteFolder(f) }]
            }
            return Menu(items)
        case .deleted:
            let all = lib.notes(in: p)
            return Menu([MenuItem(tr("Delete All Notes…"), isEnabled: !all.isEmpty) { [weak self] in
                guard let self else { return }
                Alert(tr("Delete all notes in Recently Deleted?"), message: tr("You can’t undo this action."), style: .warning)
                    .button(tr("Delete All"), role: .destructive) { for n in all { lib.erase(n.id) } }.button(tr("Cancel"), role: .cancel).show(on: window)
            }])
        case .tag(let t):
            return Menu([MenuItem(tr("Rename Tag…")) { [weak self] in self?.renameTag(t) }, MenuItem(tr("Delete Tag…")) { [weak self] in self?.deleteTag(t) }])
        default: return nil
        }
    }

    // MARK: Folders and tags

    func newFolder(in parent: Folder? = nil) {
        let account = parent?.account ?? place.account
        ask(tr("New Folder"), tr("Name"), tr("New Folder"), button: tr("OK")) { name in
            var f = Folder(name: name, account: account)
            f.parent = parent?.id ?? (account != nil ? Sync.shared.root(of: account!).id : nil)
            Library.shared.put(f)
            NotesWindow.current?.show(.folder(f.id))
        }
    }
    func newSmartFolder() { SmartFolderSheet.show(nil, on: window) { [weak self] f in self?.show(.folder(f.id)) } }
    private func editSmart(_ f: Folder) { SmartFolderSheet.show(f, on: window) { _ in } }
    private func rename(_ f: Folder) {
        ask(tr("Rename Folder"), tr("Name"), f.name, button: tr("Rename")) { name in
            var f = f
            f.name = name
            // A folder of a server is made again there under the new name.
            if f.remote != nil { f.remote = nil; for n in Library.shared.notes.values where n.folder == f.id && n.remote != nil { Library.shared.set(n.id) { $0.isDirty = true } } }
            Library.shared.put(f)
        }
    }
    private func deleteFolder(_ f: Folder) {
        let lib = Library.shared, inside = Set(lib.descendants(of: f.id) + [f.id]), count = lib.notes.values.filter { inside.contains($0.folder) && $0.deleted == nil }.count
        let message = count == 0 ? "" : tr("Its \(count) notes will be moved to Recently Deleted.", one: "Its note will be moved to Recently Deleted.", count: count)
        Alert(tr("Delete the folder “\(f.name)”?"), message: message, style: .warning)
            .button(tr("Delete Folder"), role: .destructive) { lib.remove(f.id) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func renameTag(_ t: String) {
        ask(tr("Rename Tag"), tr("Name"), t, button: tr("Rename")) { [weak self] name in
            let clean = name.replacingOccurrences(of: "#", with: "").replacingOccurrences(of: " ", with: "-")
            guard !clean.isEmpty else { return }
            self?.rewriteTag(t, to: clean)
            self?.show(.tag(clean))
        }
    }
    private func deleteTag(_ t: String) {
        let count = Library.shared.notes(in: .tag(t)).count
        Alert(tr("Delete the tag “#\(t)”?"), message: tr("It will be removed from \(count) notes. The notes stay.", one: "It will be removed from one note. The note stays.", count: count), style: .warning)
            .button(tr("Delete Tag"), role: .destructive) { [weak self] in self?.rewriteTag(t, to: nil); self?.show(.tags) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// A tag written anew, or taken out, in every note that has it.
    private func rewriteTag(_ t: String, to new: String?) {
        editor.saveNow()
        let lib = Library.shared
        for n in lib.notes(in: .tag(t)) where !n.isLocked {
            guard var body = lib.body(n.id) else { continue }
            let ranges = Tags.ranges(body.text.string).filter { r in
                let units = Array(body.text.string.utf16)[(r.lowerBound + 1)..<r.upperBound]
                return String(utf16CodeUnits: Array(units), count: units.count).caseInsensitiveCompare(t) == .orderedSame
            }
            for r in ranges.reversed() { body.text.replace(r, with: RichText(new.map { "#" + $0 } ?? "", style: body.text.style(at: r.lowerBound))) }
            lib.save(n, body: body)
        }
        editor.reload()
    }
    /// Asks for a name.
    func ask(_ title: String, _ label: String, _ start: String, button: String, _ done: @escaping (String) -> Void) {
        let field = TextField(start, placeholder: label)
        field.accessibilityLabel = label
        let alert = Alert(title)
        alert.extra = field
        var sheet: Window?
        alert.button(button, staysOpen: true) {
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return }
            sheet?.close()
            done(name)
        }.button(tr("Cancel"), role: .cancel)
        sheet = alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { sheet?.focus(field); field.selectAll() }
    }

    // MARK: Out

    func copyNote() {
        guard editor.isOpen else { return }
        editor.text.selectAll()
        editor.text.perform(.copy)
    }
    func exportPDF() {
        guard let pages = editor.printPages(), let n = editor.note else { return }
        FileDialog.save(tr("Export as PDF"), name: Self.fileName(n) + ".pdf", [.init(tr("PDF Document"), ["pdf"])], in: NSHomeDirectory() + "/Documents", on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            if pages.pdf().map({ FileManager.default.createFile(atPath: path, contents: $0) }) != true { self?.couldNotSave(path) }
        }
    }
    func exportMarkdown() {
        guard editor.isOpen, let n = editor.note else { return }
        editor.saveNow()
        let body = editor.body
        FileDialog.save(tr("Export as Markdown"), name: Self.fileName(n) + ".md", [.init(tr("Markdown Document"), ["md"])], in: NSHomeDirectory() + "/Documents", on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            // Pictures and files go into a folder beside it.
            let folder = (path as NSString).deletingPathExtension + " " + tr("Attachments")
            var written: [String: String] = [:]
            let text = Formats.markdown(body) { id, a in
                if let done = written[id] { return done }
                guard let data = Lock.data(id, in: body) else { return nil }
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                var name = a.name.isEmpty ? "Picture.png" : a.name.replacingOccurrences(of: "/", with: "-"), k = 2
                while FileManager.default.fileExists(atPath: folder + "/" + name) { name = (a.name as NSString).deletingPathExtension + " \(k)." + (a.name as NSString).pathExtension; k += 1 }
                guard FileManager.default.createFile(atPath: folder + "/" + name, contents: data) else { return nil }
                let relative = (folder as NSString).lastPathComponent + "/" + name
                written[id] = relative
                return relative
            }
            if !FileManager.default.createFile(atPath: path, contents: Data(text.utf8)) { self?.couldNotSave(path) }
        }
    }
    func importFiles() {
        FileDialog.open(tr("Import to Notes"), [.init(tr("Text, Markdown and HTML"), ["md", "markdown", "txt", "text", "html", "htm"]), .init(tr("All Files"))], several: true, in: NSHomeDirectory(), on: window) { [weak self] answer in
            guard let self, let files = answer?.files, !files.isEmpty else { return }
            Application.shared.loop.schedule(after: 0.05) { self.importNow(files) }
        }
    }
    /// Each file a note, in a new folder when there are several.
    func importNow(_ files: [String]) {
        let lib = Library.shared
        var target = place.target
        if files.count > 1 {
            var f = Folder(name: tr("Imported Notes"), account: nil)
            f.parent = nil
            lib.put(f)
            target = f.id
        }
        var last: Note?
        for path in files {
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            let text = String(decoding: data, as: UTF8.self), ending = (path as NSString).pathExtension.lowercased(), folder = (path as NSString).deletingLastPathComponent
            func beside(_ name: String) -> Data? {
                let clean = name.removingPercentEncoding ?? name
                guard !clean.contains("://") else { return nil }
                let full = clean.hasPrefix("/") ? clean : folder + "/" + clean
                return FileManager.default.contents(atPath: full)
            }
            let body: NoteBody
            switch ending {
            case "md", "markdown": body = Formats.read(markdown: text, file: beside)
            case "html", "htm": body = Formats.read(html: text) { src in beside(src).map { ($0, (src as NSString).lastPathComponent) } }
            default: body = Formats.read(plain: text)
            }
            var n = lib.new(in: target, body: body)
            if let a = try? FileManager.default.attributesOfItem(atPath: path) {
                n.created = a[.creationDate] as? Date ?? n.created
                n.modified = a[.modificationDate] as? Date ?? n.modified
                lib.save(n, touches: false)
            }
            last = n
        }
        if files.count > 1 { show(.folder(target)) }
        if let last { reveal(last.id) }
    }
    private func couldNotSave(_ path: String) {
        Alert(tr("The note couldn’t be exported."), message: tr("“\((path as NSString).lastPathComponent)” couldn’t be written there. Choose another folder."), style: .warning).show(on: window)
    }
    static func fileName(_ n: Note) -> String {
        let t = n.title.isEmpty ? tr("New Note") : n.title
        return String(t.replacingOccurrences(of: "/", with: "-").prefix(80))
    }
    /// A message in Mail with the note in it.
    private func mail() {
        guard editor.isOpen, let n = editor.note else { return }
        let subject = n.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let text = Formats.plain(editor.body).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        _ = Launcher.run(["xdg-open", "mailto:?subject=\(subject)&body=\(text)"])  // never shown
    }
    func printNote() {
        guard let pages = editor.printPages() else { return }
        PrintDialog.show(pages, on: window)
    }
}

/// The title of what is shown, over the list.
private final class ListPane: View {
    let grid: GridView
    init(_ grid: GridView) {
        self.grid = grid
        super.init()
        addSubview(grid)
    }
    override func layout() { grid.frame = bounds }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
}

/// The list and the open note, or the gallery.
private final class Content: View {
    let panes: View, gallery: View
    var showsGallery = false { didSet { panes.isHidden = showsGallery; gallery.isHidden = !showsGallery } }
    init(_ panes: View, _ gallery: View) {
        (self.panes, self.gallery) = (panes, gallery)
        super.init()
        addSubview(panes)
        addSubview(gallery)
        gallery.isHidden = true
    }
    override func layout() { panes.frame = bounds; gallery.frame = bounds }
}

/// What the Edit menu does where no text has the keyboard.
private final class Commands: View {
    private unowned let owner: NotesWindow
    private let inner: View
    init(_ inner: View, _ owner: NotesWindow) { (self.inner, self.owner) = (inner, owner); super.init(); addSubview(inner) }
    override func layout() { inner.frame = bounds }
    override func canPerform(_ c: EditCommand) -> Bool { c == .delete && !owner.selected.isEmpty }
    override func perform(_ c: EditCommand) { if c == .delete { owner.deleteSelected() } }
}

/// Folders and tags of every account, and a button for a new folder.
final class NotesSide: View {
    let list = SourceList<Place>()
    private let add = Button(tr("New Folder"), symbol: .plus, style: .standard) {}
    var onNewFolder: () -> Void = {}
    init() {
        super.init()
        list.accessibilityLabel = tr("Folders")
        add.action = { [unowned self] in onNewFolder() }
        addSubview(list)
        addSubview(add)
    }
    override func layout() {
        list.frame = Rect(0, 0, bounds.width, max(0, bounds.height - 40))
        add.frame = Rect(12, bounds.height - 36, min(160, bounds.width - 24), 28)
    }
    func fill(_ place: Place) {
        let lib = Library.shared, counts = NotesSettings.now.showsFolderCounts
        func n(_ p: Place) -> String { counts ? DateWords.number(lib.notes(in: p).count) : "" }
        var groups: [SourceList<Place>.Group] = []
        let accounts: [(String?, String)] = [(nil, tr("On My Computer"))] + Sync.shared.accounts.map { ($0.id, $0.title) }
        for (account, title) in accounts {
            var entries: [SourceList<Place>.Entry] = []
            let folders = lib.folders(of: account)
            if folders.count > 1 || accounts.count > 1 { entries.append(.init(.all(account), account == nil ? tr("All on My Computer") : tr("All in \(title)"), .tray, note: n(.all(account)))) }
            for (f, depth) in folders { entries.append(.init(.folder(f.id), f.name, .folder, note: n(.folder(f.id)), level: depth)) }
            if account == nil { for f in lib.smartFolders { entries.append(.init(.folder(f.id), f.name, .smartFolder, note: n(.folder(f.id)))) } }
            if !lib.notes(in: .deleted(account)).isEmpty || place == .deleted(account) { entries.append(.init(.deleted(account), tr("Recently Deleted"), .trash, note: n(.deleted(account)))) }
            groups.append((title, entries))
        }
        let tags = lib.tags
        if !tags.isEmpty { groups.append((tr("Tags"), [.init(.tags, tr("All Tags"), .tag)] + tags.map { .init(.tag($0), "#" + $0, .tag) })) }
        list.groups = groups
        list.selected = place
    }
}

/// A note in the list or the gallery.
final class NoteTile: GridTile {
    /// Today's by the time, the last week's by the day, and others by the date.
    static func when(_ d: Date) -> String {
        let c = Calendar.current, now = Date()
        if c.isDateInToday(d) { return DateWords.text(d, "jmm") }
        if c.isDateInYesterday(d) { return tr("Yesterday") }
        if d < now, now.timeIntervalSince(d) < 6 * 86400 { return DateWords.text(d, "EEEE") }
        return DateWords.text(d, "yMd")
    }
    private let isGallery: Bool
    private let find: (Int) -> (Note, Bool)?
    private var n: Note?, showsFolder = false
    private var title = CachedText(), date = CachedText(), snippet = CachedText(), folder = CachedText()
    private var previewLayout: (TextLayout, TextLayout)?, previewKey = ""
    /// The lines of the note as it is written, as the gallery shows them.
    private static func lines(_ n: Note) -> String {
        guard let body = Library.shared.body(n.id) else { return n.snippet }
        let t = body.text, ranges = t.paragraphRanges, units = Array(t.string.utf16)
        var out: [String] = []
        for (i, r) in ranges.enumerated().dropFirst().prefix(40) {
            let p = t.paragraphs[i]
            let words = String(decoding: units[r].filter { $0 != 0xFFFC }, as: UTF16.self)
            let mark = switch p.kind { case .checklist: p.isChecked ? "● " : "○ "; case .bullet: "• "; case .dash: "– "; case .number: "· "; default: "" }
            out.append(String(repeating: "   ", count: p.indent) + mark + words)
        }
        return out.joined(separator: "\n")
    }
    private var picture: (String, Image)?
    init(isGallery: Bool, _ find: @escaping (Int) -> (Note, Bool)?) { (self.isGallery, self.find) = (isGallery, find); super.init() }
    override func refresh() { if let (new, f) = find(index) { (n, showsFolder) = (new, f) }; setNeedsDisplay() }
    override var label: String { n.map { $0.title.isEmpty ? tr("New Note") : $0.title } ?? "" }
    override var note: String {
        guard let n else { return "" }
        return [n.isPinned ? tr("pinned") : nil, n.isLocked ? tr("locked") : nil, Self.when(n.modified), n.snippet.isEmpty ? nil : n.snippet].compactMap { $0 }.joined(separator: ", ")
    }
    private func image(_ n: Note) -> Image? {
        guard let id = n.picture else { return nil }
        if let picture, picture.0 == id { return picture.1 }
        guard let data = Library.shared.data(id), let image = Image(data: data, fitting: isGallery ? 420 : 120, isGallery ? 420 : 120) else { return nil }
        picture = (id, image)
        return image
    }
    override func draw(_ canvas: Canvas) {
        if n == nil { refresh() }
        guard let n else { return }
        let isKey = window?.isKey == true && (hasRing || isSelected)
        let name = n.title.isEmpty ? tr("New Note") : n.title, when = Self.when(n.modified)
        if isGallery {
            // A card with a glimpse of the note, and its name and date under it.
            let card = Rect(4, 4, bounds.width - 8, bounds.height - 58)
            canvas.fill(card, radius: 12, theme.fieldBackground)
            canvas.stroke(card.insetBy(0.5, 0.5), radius: 12, width: isSelected ? 3 : 1, isSelected ? theme.accent : theme.separator)
            if n.isLocked {
                canvas.draw(.lock, in: Rect(card.midX - 18, card.midY - 18, 36, 36), size: 30, theme.secondaryText)
            } else if let image = image(n) {
                let inner = card.insetBy(isSelected ? 3 : 1, isSelected ? 3 : 1)
                let s = max(inner.width / Double(image.width), inner.height / Double(image.height)), w = Double(image.width) * s, h = Double(image.height) * s
                canvas.clipped(to: inner, radius: 11) { canvas.draw(image, in: Rect(inner.midX - w / 2, inner.midY - h / 2, w, h)) }
            } else {
                // A small copy of the page: its title, and then its lines.
                let inner = card.insetBy(12, 12), key = "\(n.id)\(n.modified.timeIntervalSince1970)\(inner.width)\(Theme.appearance)"
                if previewKey != key {
                    previewKey = key
                    let head = TextLayout(name, font: Font(size: 10.5, weight: 700), color: theme.text, maxLines: 2, maxWidth: inner.width)
                    let rest = TextLayout(Self.lines(n), font: Font(size: 8.5), color: theme.text.opacity(0.8), maxLines: max(1, Int((inner.height - head.height - 4) / 11.5)), maxWidth: inner.width)
                    previewLayout = (head, rest)
                }
                if let (head, rest) = previewLayout {
                    canvas.draw(head, at: Point(inner.x, inner.y))
                    canvas.draw(rest, at: Point(inner.x, inner.y + head.height + 4))
                }
            }
            if n.isPinned { canvas.draw(.pin, in: Rect(card.x + card.width - 26, card.y + 6, 20, 20), size: 14, Color(hex: 0xFF9F0A)) }
            let main = theme.text
            title.draw(name, in: Rect(4, bounds.height - 50, bounds.width - 8, 18), font: Font(size: 12.5, weight: 650), color: main, alignment: .center, on: canvas)
            date.draw(when, in: Rect(4, bounds.height - 31, bounds.width - 8, 16), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas)
            return
        }
        let w = bounds.width
        if isSelected { canvas.fill(Rect(0, 1, w, bounds.height - 2), radius: 8, isKey ? theme.accent.opacity(Theme.appearance == .dark ? 0.55 : 0.22) : theme.text.opacity(0.1)) }
        let main = theme.text, quiet = theme.secondaryText
        var right = w - 12
        if !n.isLocked, let image = image(n) {
            let r = Rect(w - 56, (bounds.height - 44) / 2, 44, 44), s = max(44 / Double(image.width), 44 / Double(image.height))
            canvas.clipped(to: r, radius: 6) { canvas.draw(image, in: Rect(r.midX - Double(image.width) * s / 2, r.midY - Double(image.height) * s / 2, Double(image.width) * s, Double(image.height) * s)) }
            right = r.x - 8
        }
        var left = 16.0
        if n.isLocked { canvas.draw(.lock, in: Rect(left - 2, 9, 16, 16), size: 12, quiet); left += 16 }
        title.draw(name, in: Rect(left, 8, right - left, 18), font: Font(size: 13, weight: 700), color: main, on: canvas)
        let dateWidth = min(110, TextLayout(when, font: Font(size: 12), color: main).width + 2)
        date.draw(when, in: Rect(16, 28, dateWidth, 17), font: Font(size: 12), color: main, on: canvas)
        let words = n.isLocked ? tr("Locked") : n.snippet.isEmpty ? tr("No additional text") : n.snippet
        snippet.draw(words, in: Rect(16 + dateWidth + 8, 28, right - dateWidth - 24, 17), font: Font(size: 12), color: quiet, on: canvas)
        if showsFolder, let f = Library.shared.folder(n.folder) {
            canvas.draw(.folder, in: Rect(15, 48, 14, 14), size: 11, quiet)
            folder.draw(f.name, in: Rect(32, 47, right - 32, 16), font: Font(size: 11.5), color: quiet, on: canvas)
        }
        canvas.fill(Rect(16, bounds.height - 0.5, w - 32, 0.5), theme.separator)
    }
}
