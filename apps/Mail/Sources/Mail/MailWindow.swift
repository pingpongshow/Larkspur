import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurPages
import LarkspurSystem

/// One conversation in the list.
final class LetterTile: GridTile {
    /// Why one stands on top of the list.
    enum Badge { case reminder, followUp }
    struct Look { var isSent = false, showsPhoto = true, badge: Badge?, isVIP = false, isMuted = false }
    private var c: Conversation, look: Look
    private let find: (Int) -> (Conversation, Look)?
    private var name = CachedText(), date = CachedText(), subject = CachedText(), count = CachedText(), initials = CachedText(), badgeText = CachedText(), words: (String, Double, TextLayout, Bool)?
    private var isSent: Bool { look.isSent }
    init(_ c: Conversation, _ look: Look, _ find: @escaping (Int) -> (Conversation, Look)?) { (self.c, self.look, self.find) = (c, look, find); super.init() }
    override func refresh() { if let new = find(index) { (c, look) = new }; setNeedsDisplay() }
    static let colors: [UInt32] = [0x8E8E93, 0x5E81AC, 0xBF616A, 0xD08770, 0x88A35E, 0xB48EAD, 0x5FA3A3, 0xC9A227]
    private var who: String {
        if isSent { return c.letter.to.isEmpty ? tr("No Recipient") : c.letter.to }
        return c.count > 1 && c.names.count > 1 ? c.names.prefix(3).map { String($0.split(separator: " ").first ?? "") }.joined(separator: ", ") : People.name(c.letter.from)
    }
    override var label: String { who + ", " + (c.letter.subject.isEmpty ? tr("No Subject") : c.letter.subject) }
    override var note: String {
        [look.badge == .reminder ? tr("Remind Me") : look.badge == .followUp ? tr("Follow Up") : nil, look.isVIP ? tr("VIP") : nil, look.isMuted ? tr("muted") : nil, c.unread > 0 ? tr("unread") : nil, c.isFlagged ? tr("flagged") : nil, c.count > 1 ? tr("\(c.count) messages", one: "\(c.count) message", count: c.count) : nil, When.short(c.letter.date)].compactMap { $0 }.joined(separator: ", ")
    }
    override func themeChanged() { words = nil }
    override func draw(_ canvas: Canvas) {
        let w = bounds.width, isKey = window?.isKey == true && hasRing || isSelected && window?.isKey == true
        if isSelected { canvas.fill(Rect(0, 1, w, bounds.height - 2), radius: 8, isKey ? theme.accent : theme.text.opacity(0.1)) }
        let onAccent = isSelected && isKey, main = onAccent ? theme.onAccent : theme.text, quiet = onAccent ? theme.onAccent.opacity(0.82) : theme.secondaryText
        if c.unread > 0 { canvas.fill(Rect(7, 14, 8, 8), radius: 4, onAccent ? theme.onAccent : theme.accent) }
        var left = 22.0
        let dateText = When.short(c.letter.date), dw = 92.0
        if look.showsPhoto {
            // The face of who wrote it, or the first letters of their name.
            let person = isSent ? (Address.list(c.letter.to).first ?? c.letter.from) : c.letter.from, r = Rect(left, 10, 34, 34)
            if let face = People.face(person) { canvas.draw(face, in: r, radius: 17) } else {
                let hue = Self.colors[Int(person.email.lowercased().unicodeScalars.reduce(5) { ($0 &* 33 &+ Int($1.value)) & 0xffff }) % Self.colors.count]
                canvas.fill(r, radius: 17, from: Color(hex: hue).mixed(with: Color(1, 1, 1), 0.25), to: Color(hex: hue))
                initials.draw(People.initials(person), in: r, font: Font(size: 13, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas)
            }
            left += 44
        }
        var nameRight = w - dw - 6
        if look.isVIP { canvas.draw(.star, in: Rect(left - 1, 9, 16, 16), size: 12, onAccent ? theme.onAccent : Color(hex: 0xFFB300)); left += 16 }
        if look.isMuted { nameRight -= 18; canvas.draw(.bellSlash, in: Rect(w - dw - 26, 9, 16, 16), size: 12, quiet) }
        name.draw(who, in: Rect(left, 8, nameRight - left, 18), font: Font(size: 13, weight: c.unread > 0 ? 700 : 600), color: main, on: canvas)
        if look.isVIP { left -= 16 }
        date.draw(dateText, in: Rect(w - dw - 10, 8, dw, 18), font: Font(size: 11.5), color: quiet, alignment: .trailing, on: canvas)
        var right = w - 10
        if c.count > 1 {
            let t = String(c.count), bw = Double(t.count) * 7 + 12
            right -= bw
            canvas.fill(Rect(right, 28, bw, 16), radius: 8, (onAccent ? theme.onAccent : theme.text).opacity(onAccent ? 0.25 : 0.1))
            count.draw(t, in: Rect(right, 28, bw, 16), font: Font(size: 11, weight: 600), color: quiet, alignment: .center, on: canvas)
            right -= 4
        }
        if c.hasFiles { right -= 16; canvas.draw(.clip, in: Rect(right, 28, 16, 16), size: 13, quiet) }
        if c.isFlagged { right -= 16; canvas.draw(.flag, in: Rect(right, 28, 16, 16), size: 13, onAccent ? theme.onAccent : Color(hex: 0xFF9500)) }
        var at = left
        if let badge = look.badge {
            // Remind Me and Follow Up are said before the subject, as a coloured word.
            let text = badge == .reminder ? tr("Remind Me") : tr("Follow Up"), font = Font(size: 11, weight: 650), color = onAccent ? theme.onAccent : badge == .reminder ? Color(hex: 0xAF52DE) : theme.accent
            let width = min(120, TextLayout(text, font: font, color: color).width + 4)
            badgeText.draw(text, in: Rect(at, 27, width, 16), font: font, color: color, on: canvas)
            at += width + 4
        }
        subject.draw(c.letter.subject.isEmpty ? tr("No Subject") : c.letter.subject, in: Rect(at, 26, right - at - 6, 18), font: Font(size: 12.5), color: main, on: canvas)
        let text = c.letter.preview
        if words?.0 != text || words?.1 != w - left || words?.3 != onAccent { words = (text, w - left, TextLayout(text, font: Font(size: 12), color: quiet, maxLines: 2, maxWidth: w - left - 12), onAccent) }
        canvas.draw(words!.2, at: Point(left, 45))
        if !isSelected { canvas.fill(Rect(left, bounds.height - 1, w - left - 8, 1), theme.separator) }
    }
}

final class MailWindow {
    private(set) static var current: MailWindow?
    static func show(token: String? = nil) {
        if current == nil { current = MailWindow() }
        current!.window.activate(token: token)
    }
    let window: Window
    private(set) var place: Place, conversations: [Conversation] = []
    /// Why some stand on top: a reminder that came, or a message that got no answer.
    private var badges: [Int: LetterTile.Badge] = [:], vips = Set<String>(), muted = Set<Int>()
    private let pane: ListPane
    private let side = MailSide(), search = SearchField(tr("Search Mail")), grid = GridView(tileWidth: 100_000), reader = Reader(), outer: SplitView, inner: SplitView
    private var bars: [ToolbarButton] = [], filterButton: ToolbarButton
    private var observations: [Observation] = [], filter = Store.Filter.all, reading: EventLoop.Timer?, typing: EventLoop.Timer?, shownThread: Int?
    private var post: Post { .shared }

    private init() {
        let s = MailSettings.store.settings
        place = Place(s.place)
        pane = ListPane(grid)
        inner = SplitView(side: BelowToolbar(pane), main: BelowToolbar(reader), length: s.list, limits: 230...600, canCollapse: false)
        inner.minimumMain = 320
        outer = SplitView(side: SidebarBackground(side), main: inner, length: s.side, limits: 150...400)
        outer.minimumMain = 560
        filterButton = ToolbarButton(.funnel, tr("Filter")) {}
        let toggle = ToolbarButton(.sidebar, tr("Sidebar")) {}, compose = ToolbarButton(.compose, tr("New Message")) { ComposeWindow.write(to: []) }
        func b(_ s: Symbol, _ t: String, _ f: @escaping (MailWindow) -> Void) -> ToolbarButton { ToolbarButton(s, t) { if let w = MailWindow.current { f(w) } } }
        bars = [b(.reply, tr("Reply")) { $0.answer(toAll: false) }, b(.replyAll, tr("Reply All")) { $0.answer(toAll: true) }, b(.forwardMail, tr("Forward")) { $0.forward() }, b(.archive, tr("Archive")) { $0.archive() }, b(.trash, tr("Delete")) { $0.delete() }, b(.junk, tr("Junk")) { MailWindow.junk($0.selectedLetters) }, b(.flag, tr("Flag")) { $0.flag() }]
        // In groups on plates, as on the Mac: writing, putting away, answering, flagging.
        let trailing: [View] = [ToolbarCapsule([compose]), ToolbarCapsule([bars[3], bars[4], bars[5]]), ToolbarCapsule([bars[0], bars[1], bars[2]]), ToolbarCapsule([bars[6]])]
        window = Window(title: tr("Mail"), size: Size(1180, 740), minimumSize: Size(860, 460), toolbar: Toolbar(leading: [toggle, filterButton], trailing: trailing, search: search), isFullHeight: true)
        window.content.addSubview(Filling(Commands(outer, self)))
        outer.setCollapsed(!s.showsSidebar, animated: false)
        toggle.action = { [unowned self] in toggleSidebar() }
        outer.onChange = { [unowned self] in MailSettings.store.change { $0.side = outer.length } }
        inner.onChange = { [unowned self] in MailSettings.store.change { $0.list = inner.length } }
        filterButton.menuOnPress = { [unowned self] in Menu([(Store.Filter.all, tr("All Messages")), (.unread, tr("Unread Only")), (.flagged, tr("Flagged Only")), (.files, tr("With Attachments Only"))].map { f, t in MenuItem(t, state: filter == f ? .on : .off) { [unowned self] in set(f) } }) }
        grid.accessibilityLabel = tr("Messages")
        (grid.gap, grid.margin) = (0, 8)
        grid.tileHeight = { _ in 84 }
        grid.allowsMultipleSelection = true
        grid.makeTile = { [unowned self] i in LetterTile(conversations[i], look(conversations[i])) { [unowned self] in conversations.indices.contains($0) ? (conversations[$0], look(conversations[$0])) : nil } }
        pane.bar.onChoose = { [unowned self] c in MailSettings.store.change { $0.category = c.rawValue }; conversations = []; grid.selected = []; refresh(); grid.scrollToStart() }
        People.onFace = { MailWindow.current?.grid.refresh() }
        grid.onSelect = { [unowned self] _ in selectionChanged() }
        grid.onOpen = { [unowned self] i in if conversations.indices.contains(i) { open(conversations[i]) } }
        grid.onSpace = { [unowned self] in if !reader.scrollPage(1) { step(1) } }
        grid.tileMenu = { [unowned self] rows in rows.isEmpty ? nil : Self.menu(letters(rows), inReader: false) }
        // Messages are dragged as files, so that other programs take them too.
        grid.files = { [unowned self] rows in letters(rows).filter { $0.body == 2 }.map { post.store.file($0.id) } }
        side.list.onSelect = { [unowned self] in show($0) }
        side.list.menuOf = { [unowned self] in boxMenu($0) }
        side.list.takesFiles = { if case .box = $0 { true } else { false } }
        side.list.onFiles = { [unowned self] p, files in if case .box(let i) = p, let b = post.boxes.first(where: { $0.id == i }) { drop(files, on: b) } }
        side.onStatus = { [unowned self] in statusPressed() }
        search.onChange = { [unowned self] _ in typing?.cancel(); typing = Application.shared.loop.schedule(after: 0.2) { [unowned self] in refresh(); grid.scrollToStart() } }
        search.onClear = { [unowned self] in typing?.cancel(); refresh() }
        search.onEnter = { [unowned self] in grid.focus(); if grid.selected.isEmpty, !conversations.isEmpty { grid.selected = [0] } }
        search.onLeave = { [unowned self] in grid.focus() }
        observations = [post.observe { [unowned self] in refresh() }, post.observeBodies { [unowned self] in reader.bodyCame(post.lastBody) }]
        window.onClose = { [unowned self] in reading?.cancel(); typing?.cancel(); Self.current = nil }
        refresh()
        grid.focus()
        Application.shared.loop.schedule(after: 0.1) { if Post.shared.accounts.isEmpty { AccountSheet.add() } }
    }

    // MARK: The list

    private var isSent: Bool { post.boxes(place).allSatisfy { [.sent, .drafts, .outbox].contains($0.role) } && !isSearching }
    private var isSearching: Bool { !search.text.allSatisfy(\.isWhitespace) }
    func refresh() {
        if case .box = place, post.boxes(place).isEmpty { place = .inboxes }
        side.fill(place)
        let keep = Set(selected.map(\.id)), lead = grid.lead.flatMap { conversations.indices.contains($0) ? $0 : nil }
        let wasSelected = !keep.isEmpty
        let s = MailSettings.store.settings, ids = post.boxes(place).map(\.id), sorts = s.showsCategories && post.isInbox(place) && !isSearching
        (vips, muted, badges) = (Set(post.vips), [], [:])
        pane.bar.isHidden = !sorts
        pane.setNeedsLayout()
        if isSearching {
            let all = post.boxes.filter { b in post.boxes(place).contains(b) || ![.trash, .junk, .outbox].contains(b.role) }.map(\.id)
            conversations = post.store.conversations(all, filter: filter, words: search.text, limit: 5000)
        } else {
            switch place {
            case .flagged: conversations = post.store.conversations(ids, filter: .flagged)
            case .vip: conversations = post.store.conversations(ids, filter: filter, onlyVIPs: true)
            case .reminders:
                let threads = post.threads(of: post.reminders)
                conversations = post.store.conversations(ids, filter: filter).filter { threads.contains($0.id) }
            case .later:
                let later = Set(post.later.map(\.letter))
                conversations = post.store.conversations(ids, filter: filter).filter { later.contains($0.letter.id) }
            case .smart(let id):
                let box = s.smart.first { $0.id == id }
                conversations = box.map { b in b.words.allSatisfy(\.isWhitespace) ? post.store.conversations(ids, filter: b.filter) : post.store.conversations(ids, filter: b.filter, words: b.words, limit: 5000) } ?? []
            default:
                let category = sorts ? Category(rawValue: s.category) : nil
                conversations = post.store.conversations(ids, filter: filter, category: category)
                if sorts { pane.bar.selected = category ?? .primary; pane.bar.unread = post.store.unread(byCategory: ids) }
                // On top: reminders whose time came, then messages that got no answer.
                if post.isInbox(place), category == nil || category == .primary, filter == .all || filter == .unread {
                    let due = post.threads(of: post.reminders.filter { $0.at <= Date() })
                    var top: [Conversation] = [], seen = Set<Int>()
                    for c in conversations where due.contains(c.id) { top.append(c); seen.insert(c.id); badges[c.id] = .reminder }
                    if filter == .all { for l in post.followUps where !seen.contains(l.thread) && (place == .inboxes || post.account(of: l)?.id == post.boxes(place).first?.account) {
                        let all = post.store.conversation(l.thread)
                        top.append(Conversation(letter: l, count: max(1, all.count), unread: 0, isFlagged: all.contains { $0.flags.contains(.flagged) }, hasFiles: l.hasFiles, names: [l.from.title]))
                        seen.insert(l.thread); badges[l.thread] = .followUp
                    } }
                    conversations = top + conversations.filter { !seen.contains($0.id) }
                }
            }
        }
        muted = Set(conversations.map(\.id).filter(post.store.isMuted))
        let busy = post.engines.values.contains { if case .busy = $0.status { true } else { $0.status == .connecting } }
        grid.emptyMessage = post.accounts.isEmpty ? tr("No Account Yet") : isSearching ? tr("Nothing Found") : filter != .all ? tr("Nothing With This Filter") : busy ? tr("Looking for Mail…") : tr("No Messages")
        var rows = IndexSet(conversations.indices.filter { keep.contains(conversations[$0].id) })
        // What was selected has gone: the next one takes its place.
        if wasSelected, rows.isEmpty, !isSearching, let l = lead, !conversations.isEmpty { rows = [min(l, conversations.count - 1)] }
        let shape = conversations.map(\.id)
        if shape == last { grid.refresh(); if rows != grid.selected { grid.show(shape.count, selected: rows) } } else { last = shape; grid.show(shape.count, selected: rows) }
        window.title = isSearching ? tr("Found") : post.title(place)
        filterButton.isOn = filter != .all
        selectionChanged()
    }
    private var last: [Int] = []
    private func look(_ c: Conversation) -> LetterTile.Look {
        LetterTile.Look(isSent: isSent || badges[c.id] == .followUp, showsPhoto: MailSettings.store.settings.showsPhotos, badge: badges[c.id], isVIP: vips.contains(c.letter.from.email.lowercased()), isMuted: muted.contains(c.id))
    }
    private func letters(_ rows: IndexSet) -> [Letter] {
        let here = Set(post.boxes(place).map(\.id))
        return rows.filter(conversations.indices.contains).flatMap { i -> [Letter] in
            let all = post.store.conversation(conversations[i].id, preferring: conversations[i].letter.box)
            // What is done to a conversation is done to what is seen of it here.
            let mine = isSearching ? all : all.filter { here.contains($0.box) }
            return mine.isEmpty ? [conversations[i].letter] : mine
        }
    }
    var selected: [Conversation] { grid.selected.filter(conversations.indices.contains).map { conversations[$0] } }
    var selectedLetters: [Letter] { letters(grid.selected) }
    /// The one that an answer is for: the last one that somebody else wrote.
    func printPages() -> PrintPages? { reader.printPages() }
    var main: Letter? {
        guard selected.count == 1, let c = selected.first else { return nil }
        let all = reader.cards.map(\.letter).filter { ![.drafts, .outbox].contains(post.role(of: $0)) }
        return all.last { l in !(post.account(of: l)?.mine.contains(l.from.email.lowercased()) ?? false) } ?? all.last ?? c.letter
    }
    private func selectionChanged() {
        let some = selected
        if some.count == 1 {
            let c = some[0], all = post.store.conversation(c.id, preferring: c.letter.box), isNew = shownThread != c.id
            shownThread = c.id
            reader.message = ""
            reader.show(all.isEmpty ? [c.letter] : all, subject: c.letter.subject)
            if isNew {
                Application.shared.loop.schedule(after: 0) { [weak self] in self?.reader.start() }
                reading?.cancel()
                if all.contains(where: { !$0.isRead }) || badges[c.id] == .reminder { reading = Application.shared.loop.schedule(after: 0.6) { [weak self] in
                    guard let self, shownThread == c.id else { return }
                    let letters = post.store.conversation(c.id, preferring: c.letter.box)
                    // A reminder is done once it was read.
                    post.readReminded(letters)
                    post.mark(letters, .seen, true, quietly: true)
                    if badges[c.id] == .reminder { post.reload() }
                } }
            }
        } else {
            reading?.cancel()
            (shownThread, reader.message) = (nil, some.isEmpty ? (conversations.isEmpty ? " " : tr("No Message Selected")) : tr("\(some.count) Conversations Selected"))
            reader.show([], subject: " ")
        }
        let isWaiting = some.contains { post.role(of: $0.letter) == .outbox }
        for (i, b) in bars.enumerated() { b.isEnabled = i < 3 ? main != nil && !isWaiting : !some.isEmpty && (!isWaiting || i == 4) }
        bars[6].isOn = some.contains { $0.isFlagged }
        MainMenu.refresh()
    }
    func show(_ p: Place) {
        (place, search.text, shownThread) = (p, "", nil)
        MailSettings.store.change { $0.place = p.word }
        if case .box(let i) = p, let b = post.boxes.first(where: { $0.id == i }) { post.engines[b.account]?.open(i) }
        conversations = []
        grid.selected = []
        refresh()
        grid.scrollToStart()
    }
    static func toggleCategories() { MailSettings.store.change { $0.showsCategories.toggle() }; MailWindow.current?.refresh() }
    func set(_ f: Store.Filter) { filter = f; refresh(); grid.scrollToStart() }
    var filterNow: Store.Filter { filter }
    func step(_ by: Int) {
        guard !conversations.isEmpty else { return }
        let i = min(max(0, (grid.lead ?? -1) + by), conversations.count - 1)
        grid.selected = [i]
        grid.scroll(to: i)
    }
    func reveal(_ l: Letter) {
        if !post.boxes(place).contains(where: { $0.id == l.box }) || isSearching || filter != .all { filter = .all; show(post.role(of: l) == .inbox ? .inboxes : .box(l.box)) }
        guard let i = conversations.firstIndex(where: { $0.id == l.thread }) else { return }
        grid.selected = [i]
        grid.scroll(to: i, animated: false)
    }
    func find(_ words: String) { search.text = words; refresh(); grid.scrollToStart() }
    func reloadPages() { reader.reloadPages() }
    func editSearch() { search.edit() }
    func toggleSidebar() { outer.setCollapsed(!outer.isCollapsed); MailSettings.store.change { $0.showsSidebar = !outer.isCollapsed } }
    func say(_ title: String, _ text: String) { Alert(title, message: text, style: .warning).show(on: window) }
    private func open(_ c: Conversation) {
        let role = post.role(of: c.letter)
        if role == .drafts { ComposeWindow.resume(c.letter) } else if role == .outbox { takeBack(c.letter) } else { MessageWindow.show(post.store.conversation(c.id, preferring: c.letter.box), subject: c.letter.subject, thread: c.id) }
    }

    // MARK: Doing things

    func answer(toAll: Bool, _ l: Letter? = nil) { if let l = l ?? main { ComposeWindow.answer(l, toAll: toAll) } }
    func forward(_ l: Letter? = nil) { if let l = l ?? main { ComposeWindow.forward(l) } }
    func archive() { Self.archive(selectedLetters) }
    func delete() { Self.delete(selectedLetters, window) }
    func flag() { let some = selectedLetters, isOn = some.contains { $0.flags.contains(.flagged) }; post.mark(isOn ? some : Array(some.suffix(1)), .flagged, !isOn) }
    func markRead() { let some = selectedLetters, hasNew = some.contains { !$0.isRead }; if !hasNew { reading?.cancel() }; post.mark(some, .seen, hasNew) }
    static func archive(_ some: [Letter]) { Post.shared.move(some, toRole: .archive, tr("Archive")) }
    static func junk(_ some: [Letter]) {
        let isJunk = some.allSatisfy { Post.shared.role(of: $0) == .junk }
        Post.shared.move(some, toRole: isJunk ? .inbox : .junk, isJunk ? tr("Not Junk") : tr("Mark as Junk"))
    }
    static func delete(_ some: [Letter], _ window: Window?) {
        let gone = some.filter { [.trash, .outbox].contains(Post.shared.role(of: $0)) }
        Post.shared.move(some.filter { l in !gone.contains { $0.id == l.id } }, toRole: .trash, tr("Delete"))
        guard !gone.isEmpty else { return }
        let isWaiting = gone.contains { Post.shared.role(of: $0) == .outbox }
        Alert(isWaiting ? tr("Delete this message without sending it?") : tr("Delete \(gone.count) messages for good?", one: "Delete this message for good?", count: gone.count), message: tr("This can’t be undone."), style: .warning)
            .button(tr("Delete"), role: .destructive) {
                // One that is on its way right now can't be stopped.
                for l in gone { if let s = Post.shared.sending(of: l) { _ = Post.shared.account(of: l).flatMap { Post.shared.engines[$0.id]?.takeBack(s.id) } } }
                Post.shared.erase(gone)
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func takeBack(_ l: Letter) {
        if let s = post.sending(of: l), !s.problem.isEmpty {
            Alert(tr("This message could not be sent."), message: s.problem, style: .warning)
                .button(tr("Edit")) { ComposeWindow.takeBack(l) }.button(tr("Try Again")) { [unowned self] in post.tryAgain(l) }.button(tr("Cancel"), role: .cancel).show(on: window)
        } else { ComposeWindow.takeBack(l) }
    }
    private func drop(_ files: [String], on b: Box) {
        let ids = files.compactMap { f -> Int? in f.hasPrefix(post.store.folder + "/") ? Int(((f as NSString).lastPathComponent as NSString).deletingPathExtension) : nil }
        let letters = ids.compactMap(post.store.letter), mine = letters.filter { post.account(of: $0)?.id == b.account }
        guard b.role != .outbox else { return }
        if !letters.isEmpty, mine.isEmpty { return say("Messages can’t be moved to another account yet.", "Forward them instead.") }
        post.move(mine, to: b)
    }
    func leave(_ l: Letter, _ m: Message) {
        let u = m.unsubscribe, name = People.name(m.from)
        Alert(tr("Get no more messages from this list?"), message: u.web != nil && u.isOneClick ? tr("“\(name)” is told that you do not want them.") : u.mail != nil ? tr("A message is sent to “\(name)” that says so.") : tr("A page of “\(name)” is opened for it."))
            .button(tr("Unsubscribe")) { [unowned self] in
                if let w = u.web, u.isOneClick {
                    Application.shared.loop.inBackground({ Web.get(w, most: 1_000_000, post: "List-Unsubscribe=One-Click") != nil }) { [weak self] ok in if !ok { self?.say("“\(name)” did not answer.", "Try it again later.") } }
                } else if let mail = u.mail, let a = post.account(of: l), var d = Mailto.draft(mail) {
                    d.from = a.address
                    if d.subject.isEmpty { d.subject = "unsubscribe" }
                    _ = post.send(d, a, replacing: nil)
                } else if let w = u.web { _ = Launcher.run(["xdg-open", w]) }
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// Follows a link in a message, unless it lies about where it leads.
    static func follow(_ href: String, _ text: String, _ window: Window?) {
        let low = href.lowercased()
        if low.hasPrefix("mailto:") { if let d = Mailto.draft(href) { ComposeWindow.begin(d) }; return }
        guard low.hasPrefix("http://") || low.hasPrefix("https://") else { return }
        func go() { _ = Launcher.run(["xdg-open", href]) }
        guard let lie = Links.lie(href, text) else { return go() }
        Alert(tr("This link leads somewhere else than it says."), message: tr("It says “\(lie.said)”, but leads to “\(lie.leads)”. False links are often used to get at passwords."), style: .warning)
            .button(tr("Cancel"), role: .cancel).button(tr("Open Anyway")) { go() }.show(on: window)
    }
    static func menu(_ some: [Letter], inReader: Bool) -> Menu {
        let p = Post.shared, one = some.count == 1 || inReader ? some.last : MailWindow.current?.main, hasNew = some.contains { !$0.isRead }, isFlagged = some.contains { $0.flags.contains(.flagged) }, isJunk = some.allSatisfy { p.role(of: $0) == .junk }
        let role = some.last.map(p.role) ?? .none
        // One from a file is in no folder.
        if let one, one.id < 0 { return Menu([MenuItem(tr("Reply"), symbol: .reply) { ComposeWindow.answer(one, toAll: false) }, MenuItem(tr("Reply All"), symbol: .replyAll) { ComposeWindow.answer(one, toAll: true) }, MenuItem(tr("Forward"), symbol: .forwardMail) { ComposeWindow.forward(one) }]) }
        if role == .outbox {
            let isLater = p.sending(of: some[0])?.isLater ?? false
            return Menu([MenuItem(tr("Edit"), symbol: .compose) { MailWindow.current?.takeBack(some[0]) }, MenuItem(tr("Send Now"), symbol: .send) { if isLater { p.sendNow(some[0]) } else { p.tryAgain(some[0]) } }, .separator, MenuItem(tr("Delete…"), symbol: .trash) { delete(some, MailWindow.current?.window) }])
        }
        var items: [MenuItem] = role == .drafts ? [MenuItem(tr("Edit"), symbol: .compose) { ComposeWindow.resume(some[some.count - 1]) }, .separator] : []
        if let one, role != .drafts { items += [MenuItem(tr("Reply"), symbol: .reply) { MailWindow.current?.answer(toAll: false, one) }, MenuItem(tr("Reply All"), symbol: .replyAll) { MailWindow.current?.answer(toAll: true, one) }, MenuItem(tr("Forward"), symbol: .forwardMail) { MailWindow.current?.forward(one) }, .separator] }
        items += [MenuItem(hasNew ? tr("Mark as Read") : tr("Mark as Unread"), symbol: .mail) { p.mark(some, .seen, hasNew) }, MenuItem(isFlagged ? tr("Remove Flag") : tr("Flag"), symbol: .flag) { p.mark(some, .flagged, !isFlagged) }, MenuItem(isJunk ? tr("Not Junk") : tr("Mark as Junk"), symbol: .junk) { junk(some) }, .separator]
        if role != .drafts, role != .sent { items += laterItems(some) + [.separator] + senderItems(some) + [.separator] }
        items += [MenuItem(tr("Archive"), symbol: .archive) { archive(some) }, MenuItem(tr("Move to"), symbol: .folder, submenu: moves(some)), MenuItem(tr("Delete"), symbol: .trash) { delete(some, MailWindow.current?.window) }]
        if inReader, let l = some.first, l.body == 2 {
            items += [.separator, MenuItem(tr("Save As…"), symbol: .save) { FileDialog.save(tr("Save Message"), name: Part.safe(l.subject.isEmpty ? tr("Message") : l.subject) + ".eml", on: MailWindow.current?.window) { if let path = $0?.files.first, let d = p.store.data(l.id) { try? SafeFile.write(d, to: path) } } },
                      MenuItem(tr("Show Source"), symbol: .document) { SourceWindow.show(l) }]
        }
        return Menu(items)
    }
    /// Remind Me, Follow Up and muting: things of time.
    static func laterItems(_ some: [Letter]) -> [MenuItem] {
        let p = Post.shared, reminder = some.lazy.compactMap(p.reminder).first, thread = some.first?.thread, isMuted = thread.map(p.store.isMuted) ?? false
        var remind = When.choices(Date()).map { c in MenuItem(c.title) { p.remind(some, at: c.date) } } + [.separator, MenuItem(tr("Remind Me Later…")) { WhenSheet.ask(tr("Remind Me"), tr("Remind Me"), on: MailWindow.current?.window) { p.remind(some, at: $0) } }]
        if let reminder { remind += [.separator, MenuItem(tr("Remove Reminder (\(When.long(reminder.at)))")) { p.remind(some, at: nil) }] }
        var items = [MenuItem(tr("Remind Me"), symbol: .clock, submenu: Menu(remind))]
        if let one = some.last, MailWindow.current?.badge(of: one) == .followUp { items.append(MenuItem(tr("Remove Follow Up")) { p.dismissFollowUp(one) }) }
        if let thread { items.append(MenuItem(isMuted ? tr("Unmute") : tr("Mute"), symbol: isMuted ? .bell : .bellSlash) { p.store.mute(thread, !isMuted); p.reload() }) }
        return items
    }
    /// What is known of who wrote: important, sorted elsewhere, or blocked.
    static func senderItems(_ some: [Letter]) -> [MenuItem] {
        let p = Post.shared, senders = some.map(p.sender), isVIP = !senders.isEmpty && senders.allSatisfy(\.isVIP), isBlocked = !senders.isEmpty && senders.allSatisfy(\.isBlocked)
        let now = some.last.map { p.store.category(of: $0) }
        let categories = Category.allCases.map { c in MenuItem(CategoryBar.title(c), symbol: CategoryBar.symbol(c), state: now == c ? .on : .off) { p.editSender(some, tr("Categorize Sender")) { $0.category = c } } }
        return [MenuItem(isVIP ? tr("Remove from VIPs") : tr("Add to VIPs"), symbol: .star) { p.editSender(some, isVIP ? tr("Remove from VIPs") : tr("Add to VIPs")) { $0.isVIP = !isVIP } },
                MenuItem(tr("Categorize Sender"), submenu: Menu(categories)),
                MenuItem(isBlocked ? tr("Unblock Sender") : tr("Block Sender"), symbol: .blocked) {
                    if isBlocked { p.editSender(some, tr("Unblock Sender")) { $0.isBlocked = false } } else { blockAsking(some) }
                }]
    }
    private static func blockAsking(_ some: [Letter]) {
        let names = Set(some.map { People.name($0.from) }).sorted()
        Alert(names.count == 1 ? tr("Block “\(names[0])”?") : tr("Block \(names.count) senders?"), message: tr("Their messages go to the Trash as they come. Settings › Senders lists them."))
            .button(tr("Block")) { Post.shared.editSender(some, tr("Block Sender")) { $0.isBlocked = true }; Post.shared.move(some.filter { Post.shared.role(of: $0) == .inbox }, toRole: .trash, tr("Block Sender")) }
            .button(tr("Cancel"), role: .cancel).show(on: MailWindow.current?.window)
    }
    func badge(of l: Letter) -> LetterTile.Badge? { badges[l.thread] }
    static func moves(_ some: [Letter]) -> Menu {
        let p = Post.shared, accounts = Set(some.compactMap { p.account(of: $0)?.id })
        guard accounts.count == 1 else { return Menu([MenuItem(tr("Select messages of one account"), isEnabled: false) {}]) }
        return Menu(p.boxes.filter { $0.account == accounts.first && $0.isSelectable && $0.role != .outbox && $0.role != .all }.map { b in MenuItem(String(repeating: "    ", count: b.depth) + p.title(b)) { p.move(some, to: b) } })
    }

    // MARK: Folders

    private func boxMenu(_ place: Place) -> Menu? {
        if case .smart(let id) = place { return Menu([MenuItem(tr("Edit Smart Mailbox…")) { SmartSheet.edit(id) }, MenuItem(tr("Delete Smart Mailbox")) { [unowned self] in
            MailSettings.store.change { $0.smart.removeAll { $0.id == id } }
            if self.place == place { show(.inboxes) } else { refresh() }
        }, .separator, MenuItem(tr("New Smart Mailbox…")) { SmartSheet.edit(nil) }]) }
        if place == .inboxes { return Menu([MenuItem(MailSettings.store.settings.showsCategories ? tr("Show as List") : tr("Show Mail Categories")) { MailWindow.toggleCategories() }]) }
        guard case .box(let i) = place, let b = post.boxes.first(where: { $0.id == i }) else { return nil }
        var items = [MenuItem(tr("New Folder…")) { [unowned self] in newFolder(b.account, in: b.role == .none ? b : nil) }]
        if b.role == .none { items += [MenuItem(tr("Rename…")) { [unowned self] in rename(b) }, MenuItem(tr("Delete Folder…")) { [unowned self] in remove(b) }] }
        if b.role == .trash || b.role == .junk { items += [.separator, MenuItem(b.role == .trash ? tr("Empty Trash…") : tr("Delete All Junk…")) { [unowned self] in empty(b) }] }
        items += [.separator, MenuItem(tr("Mark All as Read")) { [unowned self] in post.mark(post.store.conversations([b.id], filter: .unread).flatMap { self.post.store.conversation($0.id, preferring: b.id) }.filter { $0.box == b.id }, .seen, true) }]
        return Menu(items)
    }
    private func empty(_ b: Box) {
        Alert(tr("Delete everything in “\(post.title(b))” for good?"), message: tr("This can’t be undone."), style: .warning).button(tr("Delete All"), role: .destructive) { [unowned self] in
            post.erase(post.store.conversations([b.id]).flatMap { self.post.store.conversation($0.id, preferring: b.id) }.filter { $0.box == b.id })
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func newFolder(_ account: String? = nil, in parent: Box? = nil) {
        guard let id = account ?? post.main?.id else { return }
        ask(tr("New Folder"), "", tr("Create")) { [unowned self] name in
            let inbox = post.boxes.first { $0.account == id && $0.role == .inbox }, d = parent?.delimiter ?? inbox?.delimiter ?? "/", plain = UTF7.encode(name.replacingOccurrences(of: d.isEmpty ? "/" : d, with: "-"))
            change(id, tr("The folder can’t be made.")) { try $0.create((parent.map { $0.path + d } ?? "") + plain) }
        }
    }
    private func rename(_ b: Box) {
        ask(tr("Rename Folder"), b.name, tr("Rename")) { [unowned self] name in
            let parts = b.path.components(separatedBy: b.delimiter.isEmpty ? "\u{0}" : b.delimiter)
            change(b.account, tr("The folder can’t be renamed.")) { try $0.rename(b.path, to: (parts.dropLast() + [UTF7.encode(name.replacingOccurrences(of: b.delimiter.isEmpty ? "/" : b.delimiter, with: "-"))]).joined(separator: b.delimiter)) }
        }
    }
    private func remove(_ b: Box) {
        Alert(tr("Delete the folder “\(b.name)”?"), message: b.total == 0 ? tr("It is empty.") : tr("Its \(b.total) messages are deleted for good, also on the server.", one: "Its one message is deleted for good, also on the server.", count: b.total), style: .warning).button(tr("Delete"), role: .destructive) { [unowned self] in
            change(b.account, tr("The folder can’t be deleted.")) { try $0.remove(b.path) }
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func change(_ account: String, _ trouble: String, _ work: @escaping (Imap) throws -> Void) {
        let store = post.store
        guard let e = post.engines[account] else { return }
        e.ask({ i in try work(i); store.setBoxes(try i.boxes(), account) }) { p in Application.shared.loop.post { Post.shared.reload(); if let p { MailWindow.current?.say(trouble, p.message) } } }
    }
    private func ask(_ title: String, _ text: String, _ word: String, _ done: @escaping (String) -> Void) {
        let field = TextField(text, placeholder: tr("Name")), alert = Alert(title)
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        alert.button(word) { done(field.text.trimmingCharacters(in: .whitespacesAndNewlines)) }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] t in alert?.setReady(!t.allSatisfy(\.isWhitespace)) }
        alert.show(on: window).focus(field)
        alert.setReady(!text.isEmpty)
    }
    private func statusPressed() {
        for a in post.active {
            guard case .problem(let p)? = post.engines[a.id]?.status else { continue }
            if p.kind == .password { return AccountSheet.askForPassword(a, p.message) }
            Alert(tr("“\(a.title)” can’t be reached."), message: p.message, style: .warning).button(tr("Try Again")) { [unowned self] in post.refresh() }.button(tr("OK"), role: .cancel).show(on: window)
            return
        }
    }
}

/// Whether a link says something else than where it leads.
enum Links {
    static func host(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = t.range(of: "://") { t = String(t[r.upperBound...]) }
        t = String(t.prefix { !"/?#".contains($0) })
        if let at = t.lastIndex(of: "@") { t = String(t[t.index(after: at)...]) }
        t = String(t.prefix { $0 != ":" })
        return t.hasPrefix("www.") ? String(t.dropFirst(4)) : t
    }
    static func lie(_ href: String, _ text: String) -> (said: String, leads: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), t.contains("://") || t.lowercased().hasPrefix("www.") || looksLikeHost(t), let a = host(t), a.contains("."), let b = host(href), !b.isEmpty else { return nil }
        // Another machine of the same owner is fine.
        func owner(_ h: String) -> String { let p = h.split(separator: "."); return p.suffix(p.count > 2 && p[p.count - 2].count <= 3 && p.last!.count == 2 ? 3 : 2).joined(separator: ".") }
        return owner(a) == owner(b) ? nil : (a, b)
    }
    private static func looksLikeHost(_ t: String) -> Bool {
        guard !t.contains("@"), let h = host(t), let end = h.split(separator: ".").last, h.split(separator: ".").count >= 2 else { return false }
        return ["com", "org", "net", "de", "uk", "fr", "eu", "io", "gov", "edu", "info", "biz", "ch", "at", "nl", "it", "es", "ca", "au", "us", "co", "app", "dev", "bank"].contains(String(end)) && h.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
    }
}

/// `mailto:jane@example.org?subject=Hello`
enum Mailto {
    static func draft(_ link: String) -> Draft? {
        guard link.lowercased().hasPrefix("mailto:") else { return nil }
        var d = Draft()
        let parts = link.dropFirst(7).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        func plain(_ s: some StringProtocol) -> String { String(s).removingPercentEncoding ?? String(s) }
        func list(_ s: some StringProtocol) -> [Address] { s.split(separator: ",").flatMap { Address.list(plain($0)) } }
        d.to = list(parts.first ?? "")
        for p in parts.count > 1 ? parts[1].replacingOccurrences(of: "&amp;", with: "&").split(separator: "&") : [] {
            let kv = p.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            // A file that a page asks for is never added.
            switch kv[0].lowercased() { case "to": d.to += list(kv[1]); case "cc": d.cc += list(kv[1]); case "bcc": d.bcc += list(kv[1]); case "subject": d.subject = plain(kv[1]).split(whereSeparator: \.isNewline).joined(separator: " "); case "body": d.text = plain(kv[1]).replacingOccurrences(of: "\r\n", with: "\n"); default: break }
        }
        return d
    }
}

/// The folders, and how things are with the servers.
final class MailSide: View {
    let list = SourceList<Place>()
    private let status = Label("", font: Font(size: 11.5), isSecondary: true)
    var onStatus: () -> Void = {}
    /// Takes back what was just sent.
    private var back: Button!, timer: EventLoop.Timer?
    init() {
        super.init()
        back = Button(tr("Take Back")) { if let l = Post.shared.waiting { ComposeWindow.takeBack(l) } }
        (list.accessibilityLabel, status.maxLines, back.isHidden) = (tr("Folders"), 2, true)
        for v in [list, status, back] as [View] { addSubview(v) }
    }
    override func layout() {
        let h = status.text.isEmpty ? 0.0 : 44, b = back.isHidden ? 0.0 : 40
        back.frame = Rect(14, bounds.height - h - b + 6, bounds.width - 28, 28)
        list.frame = Rect(0, 0, bounds.width, max(0, bounds.height - h - b))
        status.frame = Rect(16, bounds.height - h + 4, bounds.width - 28, h == 0 ? 0 : 34)
    }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ e: MouseEvent) { if e.location.y > bounds.height - 44 { onStatus() } }
    func fill(_ place: Place) {
        let p = Post.shared
        func n(_ i: Int) -> String { i > 0 ? DateWords.number(i) : "" }
        func sum(_ r: Role, _ k: KeyPath<Box, Int>) -> String { n(p.boxes.filter { $0.role == r }.reduce(0) { $0 + $1[keyPath: k] }) }
        var favorites: [SourceList<Place>.Entry] = [.init(.inboxes, p.accounts.count > 1 ? tr("All Inboxes") : tr("Inbox"), .inboxes, note: sum(.inbox, \.unread))]
        if !p.vips.isEmpty { favorites.append(.init(.vip, tr("VIPs"), .star)) }
        favorites.append(.init(.flagged, tr("Flagged"), .flag))
        let reminders = p.reminders
        if !reminders.isEmpty || place == .reminders { favorites.append(.init(.reminders, tr("Remind Me"), .clock, note: n(reminders.count))) }
        favorites += [.init(.drafts, tr("Drafts"), .drafts, note: sum(.drafts, \.total)), .init(.sent, tr("Sent"), .send)]
        let later = p.later
        if !later.isEmpty || place == .later { favorites.append(.init(.later, tr("Send Later"), .calendar, note: n(later.count))) }
        var groups: [SourceList<Place>.Group] = [(tr("Favorites"), favorites)]
        let smart = MailSettings.store.settings.smart
        if !smart.isEmpty { groups.append((tr("Smart Mailboxes"), smart.map { .init(.smart($0.id), $0.name, .smart) })) }
        let order: [Role] = [.inbox, .drafts, .sent, .archive, .junk, .trash, .all, .outbox, .none]
        for a in p.accounts {
            let mine = p.boxes.filter { $0.account == a.id && ($0.role != .outbox || $0.total > 0) && ($0.isSelectable || $0.role == .none || $0.role == .outbox) }
            let main = mine.filter { $0.role != .none }.sorted { order.firstIndex(of: $0.role)! < order.firstIndex(of: $1.role)! }, rest = mine.filter { $0.role == .none }
            groups.append((a.title, (main + rest).map { b in .init(.box(b.id), p.title(b), .of(b.role), note: [.drafts, .outbox].contains(b.role) ? n(b.total) : [.trash, .sent, .all].contains(b.role) ? "" : n(b.unread), level: b.role == .none ? b.depth : 0) }))
        }
        list.groups = groups
        list.selected = place
        var text = ""
        for a in p.active { switch p.engines[a.id]?.status { case .problem(let x)?: text = (p.active.count > 1 ? a.title + ": " : "") + x.message; case .busy(let t)? where text.isEmpty: text = t; case .connecting? where text.isEmpty: text = tr("Connecting…"); default: break } }
        let waiting = p.waiting
        if let after = waiting.flatMap(p.sending)?.after { timer?.cancel(); timer = Application.shared.loop.schedule(after: max(0.1, after.timeIntervalSinceNow + 0.1)) { [weak self] in self?.fill(place) } }
        if back.isHidden != (waiting == nil) { back.isHidden = waiting == nil; setNeedsLayout() }
        if text != status.text { status.text = text; setNeedsLayout() }
    }
}

/// The list, with the categories of an inbox above it.
private final class ListPane: View {
    private let inner: View
    let bar = CategoryBar()
    init(_ v: View) { inner = v; super.init(); addSubview(v); addSubview(bar) }
    override func layout() {
        let h = bar.isHidden ? 0.0 : 46
        bar.frame = Rect(0, 0, bounds.width, h)
        inner.frame = Rect(0, h, bounds.width, max(0, bounds.height - h))
    }
}

/// Primary, Transactions, Updates and Promotions: the chosen one with its
/// name, the others as symbols with a dot when something new is in them.
final class CategoryBar: View {
    var selected = Category.primary { didSet { if selected != oldValue { setNeedsLayout(); chips.forEach { $0.setNeedsDisplay() }; window?.accessibilityNeedsUpdate() } } }
    var unread: [Category: Int] = [:] { didSet { if unread != oldValue { chips.forEach { $0.setNeedsDisplay() } } } }
    var onChoose: (Category) -> Void = { _ in }
    private var chips: [Chip] = []
    static func title(_ c: Category) -> String { switch c { case .primary: tr("Primary"); case .transactions: tr("Transactions"); case .updates: tr("Updates"); case .promotions: tr("Promotions") } }
    static func symbol(_ c: Category) -> Symbol { switch c { case .primary: .person; case .transactions: .cart; case .updates: .megaphone; case .promotions: .tag } }
    static func color(_ c: Category) -> Color { switch c { case .primary: Color(hex: 0x0A84FF); case .transactions: Color(hex: 0x34C759); case .updates: Color(hex: 0x8E6CEF); case .promotions: Color(hex: 0xFF375F) } }
    init() {
        super.init()
        chips = Category.allCases.map { Chip($0, self) }
        chips.forEach(addSubview)
    }
    override var accessibility: Accessibility? { Accessibility(.tabList, label: tr("Categories")) }
    /// The chosen one is wide, the others narrow.
    override func layout() {
        let inset = 10.0, gap = 6.0, narrow = 44.0, wide = max(narrow, bounds.width - 2 * inset - Double(chips.count - 1) * (narrow + gap))
        var x = inset
        for c in chips { let w = c.category == selected ? wide : narrow; c.frame = Rect(x, 7, w, 32); x += w + gap }
    }

    final class Chip: Control {
        let category: Category
        private unowned let bar: CategoryBar
        private var title = CachedText(), isPressed = false
        init(_ c: Category, _ bar: CategoryBar) { (category, self.bar) = (c, bar); super.init() }
        override var acceptsMouse: Bool { true }
        override var acceptsFocus: Bool { true }
        private var isOn: Bool { bar.selected == category }
        override func mouseDown(_ e: MouseEvent) { isPressed = true; setNeedsDisplay() }
        override func mouseUp(_ e: MouseEvent) { if isPressed, bounds.contains(e.location) { bar.onChoose(category) }; isPressed = false; setNeedsDisplay() }
        override func keyDown(_ e: KeyEvent) -> Bool { if e.key == .space || e.key == .returnKey { bar.onChoose(category); return true }; return false }
        override func draw(_ canvas: Canvas) {
            let tint = CategoryBar.color(category), r = bounds
            canvas.fill(r, radius: r.height / 2, isOn ? tint : theme.text.opacity(isPressed ? 0.14 : 0.07))
            let ink = isOn ? Color(1, 1, 1) : theme.secondaryText
            if isOn {
                let font = Font(size: 13, weight: 600), text = CategoryBar.title(category), tw = TextLayout(text, font: font, color: ink).width, start = max(10, (r.width - tw - 24) / 2)
                canvas.draw(CategoryBar.symbol(category), in: Rect(start, 7, 18, 18), size: 15, ink)
                title.draw(text, in: Rect(start + 22, 0, max(0, r.width - start - 26), r.height), font: font, color: ink, on: canvas)
            } else {
                canvas.draw(CategoryBar.symbol(category), in: Rect((r.width - 18) / 2, 7, 18, 18), size: 15, ink)
                if (bar.unread[category] ?? 0) > 0 { canvas.fill(Rect(r.width - 13, 5, 7, 7), radius: 3.5, tint) }
            }
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var a = Accessibility(.tab, label: CategoryBar.title(category))
            a.isSelected = isOn
            if let n = bar.unread[category], n > 0 { a.description = tr("\(n) unread", one: "\(n) unread", count: n) }
            a.actions = [.press]
            return a
        }
        override func accessibilityPress() { bar.onChoose(category) }
    }
}

/// Takes the commands of the Edit menu that are for messages.
private final class Commands: View {
    private unowned let owner: MailWindow
    private let inner: View
    init(_ inner: View, _ owner: MailWindow) { (self.inner, self.owner) = (inner, owner); super.init(); addSubview(inner) }
    override func layout() { inner.frame = bounds }
    override func canPerform(_ c: EditCommand) -> Bool { c == .undo ? Post.shared.undoTitle != nil : c == .redo ? Post.shared.redoTitle != nil : c == .delete && !owner.selected.isEmpty }
    override func perform(_ c: EditCommand) { switch c { case .undo: Post.shared.undo(); case .redo: Post.shared.redo(); case .delete: owner.delete(); default: break } }
}

/// A message as it really came.
enum SourceWindow {
    private static var all: [Window] = []
    static func show(_ l: Letter) {
        guard let d = Post.shared.store.data(l.id) else { return }
        let (scroller, text) = TextView.scrolling(Charset.decode(d.prefix(2_000_000)).replacingOccurrences(of: "\r\n", with: "\n"))
        text.allowsEditing = false
        text.font = Font(size: 12, family: "JetBrains Mono")
        text.accessibilityLabel = tr("Source")
        let w = Window(title: tr("Source of “\(l.subject)”"), size: Size(760, 560), minimumSize: Size(400, 240))
        w.content.addSubview(Filling(scroller))
        w.onClose = { all.removeAll { $0 === w } }
        all.append(w)
        w.activate()
    }
}
