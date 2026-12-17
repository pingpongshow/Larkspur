import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

/// Where a message is written.
final class ComposeWindow {
    private static var all: [ComposeWindow] = []
    static var front: ComposeWindow? { all.first { $0.window.isKey } }

    // MARK: Beginning

    static func write(to: [Address]) { var d = Draft(); d.to = to; begin(d) }
    static func begin(_ d: Draft, _ a: MailAccount? = nil, files: [String] = []) {
        guard let a = a ?? Post.shared.main else { MailWindow.show(); return AccountSheet.add() }
        var d = d
        if d.from.email.isEmpty { d.from = a.address }
        d.text = sign(d.text, a.signature)
        let w = ComposeWindow(d, a, kept: nil)
        if !files.isEmpty { w.attach(files) }
    }
    /// The signature stands above what is quoted.
    private static func sign(_ text: String, _ signature: String) -> String {
        guard !signature.isEmpty else { return text }
        if text.isEmpty { return "\n\n" + signature }
        return text.hasPrefix("\n\n") ? "\n\n" + signature + text : text + "\n\n" + signature
    }
    private static func withMessage(_ l: Letter, _ f: @escaping (Message) -> Void) {
        if let m = Post.shared.message(of: l) { return f(m) }
        MailWindow.current?.say("This message is not on this computer yet.", "It can be answered once it has been fetched from the server.")
    }
    static func answer(_ l: Letter, toAll: Bool) {
        withMessage(l) { m in
            guard let a = Post.shared.account(of: l) ?? Post.shared.main else { return }
            var d = Draft.answer(m, toAll: toAll, mine: a.mine, intro: tr("On \(When.long(l.date)), \(m.from.text) wrote:"))
            // It is answered from the address that it came to.
            let mine = a.others.first { o in (m.to + m.cc).contains { $0.email.lowercased() == o.lowercased() } && !(m.to + m.cc).contains { $0.email.lowercased() == a.email.lowercased() } }
            d.from = mine.map { Address(name: a.name, email: $0) } ?? a.address
            begin(d, a)
        }
    }
    static func forward(_ l: Letter) { withMessage(l) { m in begin(.forward(m, dateText: When.long(l.date)), Post.shared.account(of: l)) } }
    /// Goes on with a draft.
    static func resume(_ l: Letter) {
        if let w = all.first(where: { $0.kept == l.id }) { return w.window.activate() }
        withMessage(l) { m in
            guard let a = Post.shared.account(of: l) else { return }
            _ = ComposeWindow(Draft(m), a, kept: l.id)
        }
    }
    static func takeBack(_ l: Letter) {
        guard let a = Post.shared.account(of: l) else { return }
        guard let d = Post.shared.takeBack(l) else { MailWindow.current?.say("It is too late for that.", "The message is on its way already."); return }
        let w = ComposeWindow(d, a, kept: nil)
        w.touched()
    }

    // MARK: The window

    let window: Window
    private let pane: ComposePane
    private var account: MailAccount, draft: Draft, kept: Int?, isChanged = false, isDone = false, timer: EventLoop.Timer?, sendButton: ToolbarButton, laterButton: ToolbarButton, hiddenButton: ToolbarButton

    private init(_ d: Draft, _ a: MailAccount, kept: Int?) {
        (draft, account, self.kept) = (d, a, kept)
        pane = ComposePane(d, showsFrom: Post.shared.active.count > 1 || !a.others.isEmpty)
        sendButton = ToolbarButton(.send, tr("Send")) {}
        laterButton = ToolbarButton(.chevronDown, tr("Send Later")) {}
        hiddenButton = ToolbarButton(.people, tr("Bcc")) {}
        let clip = ToolbarButton(.clip, tr("Attach Files")) {}
        window = Window(title: d.subject.isEmpty ? tr("New Message") : d.subject, size: Size(680, 560), minimumSize: Size(440, 340), toolbar: Toolbar(leading: [ToolbarCapsule([sendButton, laterButton])], trailing: [ToolbarCapsule([hiddenButton, clip])]), isFullHeight: true)
        window.content.addSubview(Filling(BelowToolbar(pane)))
        window.content.addSubview(pane.suggestions)
        sendButton.action = { [unowned self] in send() }
        laterButton.menuOnPress = { [unowned self] in laterMenu() }
        clip.action = { [unowned self] in chooseFiles() }
        hiddenButton.action = { [unowned self] in toggleHidden() }
        hiddenButton.isOn = pane.showsHidden
        pane.onChange = { [unowned self] in touched() }
        pane.onFiles = { [unowned self] in attach($0) }
        pane.onRemove = { [unowned self] i in draft.files.remove(at: i); pane.show(draft.files); touched() }
        fillFrom()
        window.shouldClose = { [unowned self] in mayClose() }
        window.onClose = { [unowned self] in timer?.cancel(); Self.all.removeAll { $0 === self } }
        Self.all.append(self)
        update()
        window.activate()
        pane.start()
    }
    private var senders: [(MailAccount, Address)] { Post.shared.active.flatMap { a in [(a, a.address)] + a.others.map { (a, Address(name: a.name, email: $0)) } } }
    private func fillFrom() {
        let some = senders
        pane.from.choices = some.map(\.1.text)
        pane.from.selected = some.firstIndex { $0.1.email.lowercased() == draft.from.email.lowercased() && $0.0.id == account.id } ?? some.firstIndex { $0.0.id == account.id } ?? 0
        if some.indices.contains(pane.from.selected) { draft.from = some[pane.from.selected].1 }
        pane.from.onChange = { [unowned self] i in
            let some = senders
            guard some.indices.contains(i) else { return }
            let old = account
            (account, draft.from) = some[i]
            // A draft lies with the account that it is written from.
            if old.id != account.id {
                if let k = kept, let l = Post.shared.store.letter(k) { Post.shared.erase([l]); kept = nil }
                if !old.signature.isEmpty, let r = pane.text.text.range(of: old.signature) { pane.text.text.replaceSubrange(r, with: account.signature) } else if old.signature.isEmpty, !account.signature.isEmpty { pane.text.text = Self.sign(pane.text.text, account.signature) }
            }
            touched()
        }
    }
    /// What stands there now.
    private var now: Draft {
        var d = draft
        (d.to, d.cc, d.bcc) = (pane.to.all, pane.cc.all, pane.bcc.all)
        (d.subject, d.text) = (pane.subject.text.trimmingCharacters(in: .whitespacesAndNewlines), pane.text.text)
        return d
    }
    private var isEmpty: Bool {
        let d = now, words = account.signature.isEmpty ? d.text : d.text.replacingOccurrences(of: account.signature, with: "")
        return d.recipients.isEmpty && d.subject.isEmpty && d.files.isEmpty && words.allSatisfy(\.isWhitespace)
    }
    private func touched() {
        isChanged = true
        update()
        timer?.cancel()
        timer = Application.shared.loop.schedule(after: 8) { [unowned self] in save() }
    }
    private func update() {
        let s = pane.subject.text.trimmingCharacters(in: .whitespaces)
        window.title = s.isEmpty ? tr("New Message") : s
        sendButton.isEnabled = canSend
        laterButton.isEnabled = canSend
        window.document = (nil, isChanged)
        MainMenu.refresh()
    }
    var canSend: Bool { !(pane.to.all + pane.cc.all + pane.bcc.all).isEmpty || [pane.to, pane.cc, pane.bcc].contains { !$0.field.text.allSatisfy(\.isWhitespace) } }
    func save() {
        timer?.cancel()
        guard !isDone, isChanged, !isEmpty else { return }
        kept = Post.shared.keep(now, account, replacing: kept)
        isChanged = false
        update()
    }
    private func mayClose() -> Bool {
        if isDone { return true }
        if isEmpty { if let k = kept, let l = Post.shared.store.letter(k) { Post.shared.erase([l]) }; return true }
        guard isChanged || kept != nil && wasKeptHere else { return true }
        Alert(tr("Keep this message as a draft?"), message: tr("You can go on writing it later. It is in Drafts then."))
            .button(tr("Keep")) { [unowned self] in save(); close() }
            .button(tr("Delete"), role: .destructive) { [unowned self] in if let k = kept, let l = Post.shared.store.letter(k) { Post.shared.erase([l]) }; close() }
            .button(tr("Cancel"), role: .cancel).show(on: window)
        return false
    }
    /// It was kept by itself, and nobody was asked yet.
    private var wasKeptHere: Bool { timer != nil }
    private func close() { isDone = true; window.close() }

    // MARK: Doing things

    func toggleHidden() { pane.showsHidden.toggle(); hiddenButton.isOn = pane.showsHidden; if pane.showsHidden { window.focus(pane.bcc.field) } }
    var showsHidden: Bool { pane.showsHidden }
    func chooseFiles() { FileDialog.open(tr("Attach Files"), [], on: window) { [weak self] in if let files = $0?.files { self?.attach(files) } } }
    func attach(_ paths: [String]) {
        Application.shared.loop.inBackground({ () -> ([Draft.File], [String]) in
            var out: [Draft.File] = [], bad: [String] = []
            for p in paths {
                var isFolder: ObjCBool = false
                let name = (p as NSString).lastPathComponent
                guard FileManager.default.fileExists(atPath: p, isDirectory: &isFolder), !isFolder.boolValue, ((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? Int ?? .max) < 100 << 20, let d = FileManager.default.contents(atPath: p) else { bad.append(name); continue }
                out.append(.init(name: name, type: FileApps.kind(of: p), data: d))
            }
            return (out, bad)
        }) { [weak self] some, bad in
            guard let self, !isDone else { return }
            draft.files += some
            pane.show(draft.files)
            if !some.isEmpty { touched() }
            if !bad.isEmpty { Alert(bad.count == 1 ? tr("“\(bad[0])” can’t be attached.") : tr("\(bad.count) things can’t be attached."), message: tr("Folders have to be compressed first, and files must not be larger than 100 MB."), style: .warning).show(on: window) }
        }
    }
    /// Send Later: tonight, tomorrow morning, or at a time to choose.
    func laterMenu() -> Menu {
        Menu([MenuItem(tr("Send Now")) { [unowned self] in send() }, .separator]
             + When.choices(Date(), sending: true).map { c in MenuItem(c.title) { [unowned self] in send(at: c.date) } }
             + [.separator, MenuItem(tr("Send Later…")) { [unowned self] in WhenSheet.ask(tr("Send Later"), tr("Schedule"), on: window) { [weak self] in self?.send(at: $0) } }])
    }
    func send(at: Date? = nil) {
        for f in [pane.to, pane.cc, pane.bcc] { f.finish() }
        let d = now
        guard !d.recipients.isEmpty else { return }
        if let bad = d.recipients.first(where: { !AddressField.isValid($0) }) {
            Alert(tr("“\(bad.email)” is not a complete address."), message: tr("It should look like name@example.org."), style: .warning).show(on: window)
            return
        }
        let size = d.files.reduce(0) { $0 + $1.data.count } * 4 / 3
        func ask(_ t: String, _ m: String, _ next: @escaping () -> Void) { Alert(t, message: m).button(tr("Send Anyway")) { next() }.button(tr("Cancel"), role: .cancel).show(on: window) }
        func withSubject() { if d.subject.isEmpty { Application.shared.loop.schedule(after: 0) { [weak self] in guard let self else { return }; ask(tr("Send this message without a subject?"), tr("Those who get it can’t see what it is about.")) { self.go(d, at: at) } } } else { go(d, at: at) } }
        if size > 25_000_000 { ask(tr("The attachments are large."), tr("Together they are \(Files.size(size)) on their way. Many servers refuse more than 25 MB.")) { withSubject() } } else { withSubject() }
    }
    private func go(_ d: Draft, at: Date?) {
        timer?.cancel()
        guard Post.shared.send(d, account, replacing: kept, at: at) else {
            Alert(tr("The message could not be kept."), message: tr("Perhaps the disk is full. It has not been sent."), style: .warning).show(on: window)
            return
        }
        close()
    }
    /// Before the app ends.
    static func saveAll() { all.forEach { $0.save() } }
}

private final class ComposePane: View {
    let to = AddressField(tr("To")), cc = AddressField(tr("Cc")), bcc = AddressField(tr("Bcc")), subject = TextField("", isPlain: true), from = PopUpButton([]), text: TextView, suggestions = Suggestions()
    var onChange: () -> Void = {}, onRemove: (Int) -> Void = { _ in }
    var onFiles: ([String]) -> Void = { _ in }
    private let scroller: ScrollView, showsFrom: Bool
    private var chips: [FileChip] = [], lines: [Double] = []
    var showsHidden: Bool { didSet { bcc.isHidden = !showsHidden; setNeedsLayout() } }

    init(_ d: Draft, showsFrom: Bool) {
        (scroller, text) = TextView.scrolling(d.text)
        (self.showsFrom, showsHidden) = (showsFrom, !d.bcc.isEmpty)
        super.init()
        text.font = Font(size: 14)
        text.textInset = Size(16, 12)
        text.accessibilityLabel = tr("Message")
        (subject.text, subject.accessibilityLabel, from.accessibilityLabel) = (d.subject, tr("Subject"), tr("From"))
        for (f, a) in [(to, d.to), (cc, d.cc), (bcc, d.bcc)] { f.set(a); f.suggestions = suggestions; addSubview(f); f.onChange = { [unowned self] in setNeedsLayout(); onChange() } }
        addSubview(subject)
        if showsFrom { addSubview(from) }
        addSubview(scroller)
        bcc.isHidden = !showsHidden
        show(d.files)
        subject.onChange = { [unowned self] _ in onChange() }
        text.onChange = { [unowned self] _ in onChange() }
        subject.onSubmit = { [unowned self] _ in window?.focus(text); return true }
    }
    func start() {
        if to.all.isEmpty { window?.focus(to.field) } else if subject.text.isEmpty { window?.focus(subject) } else { window?.focus(text); text.select(0..<0) }
    }
    func show(_ files: [Draft.File]) {
        chips.forEach { $0.removeFromSuperview() }
        chips = files.enumerated().map { i, f in
            FileChip(f.name, f.type, f.data.count, menu: { [unowned self] in Menu([MenuItem(tr("Remove")) { [unowned self] in onRemove(i) }]) }) { [unowned self] in onRemove(i) }
        }
        chips.forEach { $0.isRemovable = true; addSubview($0) }
        setNeedsLayout()
    }
    override func layout() {
        let w = bounds.width
        var y = 2.0
        lines = []
        for f in [to, cc, bcc] where !f.isHidden { let h = f.height(w); f.frame = Rect(0, y, w, h); y += h + 1; lines.append(y - 1) }
        subject.frame = Rect(AddressField.left, y + 4, w - AddressField.left - 12, AddressField.line)
        subjectY = y + 4
        y += 37; lines.append(y - 1)
        if showsFrom { from.frame = Rect(AddressField.left - 4, y + 5, min(380, w - AddressField.left - 8), 26); fromY = y + 4; y += 37; lines.append(y - 1) }
        var bottom = bounds.height
        if !chips.isEmpty {
            var places: [Rect] = [], x = 14.0, cy = 0.0
            for c in chips { let cw = min(c.naturalSize().width, w - 28); if x > 14, x + cw > w - 14 { x = 14; cy += 52 }; places.append(Rect(x, cy, cw, 44)); x += cw + 8 }
            let h = min(cy + 44 + 22, max(66, (bottom - y) * 0.6))
            bottom -= h
            for (c, r) in zip(chips, places) { c.frame = r.offsetBy(0, bottom + 11); c.isHidden = r.y + 44 + 11 > h }
        }
        chipsY = bottom
        scroller.frame = Rect(0, y, w, max(0, bottom - y))
    }
    private var subjectY = 0.0, fromY = 0.0, chipsY = 0.0
    private var subjectName = CachedText()
    private var fromName = CachedText()
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.fieldBackground)
        subjectName.draw(tr("Subject:"), in: Rect(8, subjectY, AddressField.left - 14, AddressField.line), font: Font(size: 13), color: theme.secondaryText, alignment: .trailing, on: canvas)
        if showsFrom { fromName.draw(tr("From:"), in: Rect(8, fromY, AddressField.left - 14, AddressField.line), font: Font(size: 13), color: theme.secondaryText, alignment: .trailing, on: canvas) }
        for y in lines { canvas.fill(Rect(14, y, bounds.width - 14, 1), theme.separator) }
        if !chips.isEmpty { canvas.fill(Rect(0, chipsY, bounds.width, 1), theme.separator) }
    }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { onFiles(files) }
    override func canPerform(_ c: EditCommand) -> Bool { c == .paste && Clipboard.shared.hasFiles }
    override func perform(_ c: EditCommand) { if c == .paste { Clipboard.shared.readFiles { [weak self] in if let f = $0?.paths { self?.onFiles(f) } } } }
}

/// Messages in a window of their own: one from a file, or a conversation.
final class MessageWindow {
    private static var all: [MessageWindow] = []
    static var front: MessageWindow? { all.first { $0.window.isMain } }
    func printPages() -> PrintPages? { reader.printPages() }
    let window: Window
    private let reader = Reader(), thread: Int?
    private var watch: [Observation] = []
    static func show(_ letters: [Letter], subject: String, thread: Int?) {
        if let t = thread, let w = all.first(where: { $0.thread == t }) { return w.window.activate() }
        all.append(MessageWindow(letters, subject, thread))
    }
    /// A message that was saved as a file.
    static func open(_ path: String) {
        guard let d = FileManager.default.contents(atPath: path), d.count < 200 << 20 else { Alert(tr("“\((path as NSString).lastPathComponent)” can’t be opened."), style: .warning).show(); return }
        let m = Message(d), l = Post.shared.outside(m, size: d.count)
        show([l], subject: m.subject, thread: nil)
    }
    private init(_ letters: [Letter], _ subject: String, _ thread: Int?) {
        self.thread = thread
        window = Window(title: subject.isEmpty ? tr("No Subject") : subject, size: Size(720, 640), minimumSize: Size(420, 300))
        window.content.addSubview(Filling(reader))
        reader.show(letters, subject: subject)
        if let thread {
            watch = [Post.shared.observeBodies { [unowned self] in reader.bodyCame(Post.shared.lastBody) }, Post.shared.observe { [unowned self] in
                let now = Post.shared.store.conversation(thread, preferring: letters.last?.box)
                if now.isEmpty { window.close() } else { reader.show(now, subject: subject) }
            }]
        }
        window.onClose = { [unowned self] in Self.all.removeAll { $0 === self } }
        window.activate()
        reader.focusText()
    }
}
