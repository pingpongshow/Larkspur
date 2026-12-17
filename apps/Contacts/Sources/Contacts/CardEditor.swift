import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Somebody's card while it is changed. Behind the last number or address is
/// always room for one more.
final class CardEditor: View {
    private(set) var draft: Draft
    let old: Draft
    private let stack: Stack, face: FaceView, first: TextField
    private unowned let controller: ContactsWindow
    private let names = LineCard(), ways = LineCard(), places = LineCard(), birthday: Card, days = LineCard()
    private var dayLines: [DateLine] = []
    private var parts: [WayLines] = [], addresses: [AddressLines] = []
    private let notes: (view: ScrollView, text: TextView)

    init(_ person: Person?, _ c: ContactsWindow) {
        let start = person.map(Draft.init) ?? Draft()
        (draft, old, controller) = (start, start, c)
        face = FaceView(Face(start))
        first = TextField(start.given, placeholder: tr("First name"))
        notes = TextView.scrolling(start.note)
        // A day whose year nobody knows is shown in this one.
        let calendar = Calendar(identifier: .gregorian), this = calendar.component(.year, from: Date())
        let date = start.birthday.flatMap { calendar.date(from: DateComponents(year: $0.year ?? this, month: $0.month, day: $0.day)) } ?? calendar.date(from: DateComponents(year: this - 30, month: 1, day: 1))!
        let day = DateField(date), hasDay = Switch(isOn: start.birthday != nil), hasYear = Switch(isOn: start.birthday == nil || start.birthday!.year != nil)
        (day.accessibilityLabel, hasDay.accessibilityLabel, hasYear.accessibilityLabel) = (tr("Day of birth"), tr("Birthday"), tr("With its year"))
        let dayRow = Row(tr("Birthday"), day, hasDay), yearRow = Row(tr("With its year"), hasYear)
        birthday = Card([])
        stack = Stack(.vertical, spacing: 14, insets: Insets(top: 16, left: 24, bottom: 24, right: 24), alignment: .fill)
        super.init()
        addSubview(stack)

        func field(_ text: String, _ hint: String, _ path: WritableKeyPath<Draft, String>, _ own: TextField? = nil) -> TextField {
            let field = own ?? TextField(text, placeholder: hint)
            field.accessibilityLabel = hint
            field.onChange = { [unowned self] in self.draft[keyPath: path] = $0.trimmingCharacters(in: .whitespaces); self.face.face = Face(self.draft) }
            return field
        }
        let known: [TextField] = [field(start.given, tr("First name"), \.given, first), field(start.family, tr("Last name"), \.family), field(start.company, tr("Company"), \.company), field(start.title, tr("Job title"), \.title)]
        let rare: [(String, WritableKeyPath<Draft, String>)] = [(tr("Prefix"), \.prefix), (tr("Middle name"), \.middle), (tr("Suffix"), \.suffix), (tr("Nickname"), \.nickname), (tr("Pronouns"), \.pronouns)]
        var shown = known + rare.filter { !start[keyPath: $0.1].isEmpty }.map { field(start[keyPath: $0.1], $0.0, $0.1) }, missing = rare.filter { start[keyPath: $0.1].isEmpty }
        let more = PlainButton(tr("Add Field")), company = Checkbox(tr("This is a company"), state: start.isCompany ? .on : .off)
        company.onChange = { [unowned self] in self.draft.isCompany = $0; self.face.face = Face(self.draft) }
        more.menu = { [unowned self] in
            Menu(missing.map { one in MenuItem(one.0) {
                let new = field("", one.0, one.1)
                shown.append(new)
                missing.removeAll { $0.0 == one.0 }
                self.names.show(shown)
                self.resized()
                self.window?.focus(new)
            } } + [.separator] + extraFields())
        }
        names.show(shown)
        let side = Stack(.vertical, spacing: 8, alignment: .fill, [names, Stack(.horizontal, [company, Spacer(), more])])
        stack.addSubview(Stack(.horizontal, spacing: 18, alignment: .leading, [face, side]).stretching(side))

        parts = [
            WayLines(.phone, start.phones) { [unowned self] in self.draft.phones = $0 },
            WayLines(.email, start.emails) { [unowned self] in self.draft.emails = $0 },
            WayLines(.page, start.pages) { [unowned self] in self.draft.pages = $0 },
        ]
        // The rarer kinds only once there is one, or one is asked for.
        if !start.related.isEmpty { parts.append(WayLines(.related, start.related) { [unowned self] in self.draft.related = $0 }) }
        if !start.profiles.isEmpty { parts.append(WayLines(.profile, start.profiles) { [unowned self] in self.draft.profiles = $0 }) }
        if !start.chats.isEmpty { parts.append(WayLines(.chat, start.chats) { [unowned self] in self.draft.chats = $0 }) }
        for part in parts { part.onLines = { [unowned self] in self.showWays() }; part.controller = c }
        showWays()
        stack.addSubview(ways)
        addresses = start.addresses.map { AddressLines($0) }
        showPlaces()
        stack.addSubview(places)

        func showDay() { birthday.show([dayRow] + (hasDay.isOn ? [yearRow] : [])); day.isHidden = !hasDay.isOn }
        let changed = { [unowned self] in
            let parts = calendar.dateComponents([.year, .month, .day], from: day.date)
            self.draft.birthday = hasDay.isOn ? Person.Day(year: hasYear.isOn ? parts.year : nil, month: parts.month!, day: parts.day!) : nil
        }
        hasDay.onChange = { [unowned self] _ in showDay(); changed(); self.resized() }
        hasYear.onChange = { _ in changed() }
        day.onChange = { _ in changed() }
        showDay()
        stack.addSubview(birthday)
        for way in start.dates { addDate(way) }
        days.isHidden = dayLines.isEmpty
        stack.addSubview(days)

        (notes.text.tabMovesOn, notes.text.placeholder, notes.text.textInset, notes.text.accessibilityLabel) = (true, tr("Note"), Size(8, 8), tr("Note"))
        notes.text.onChange = { [unowned self] in self.draft.note = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        stack.addSubview(Boxed(notes.view, height: 90))
        face.menuOfPicture = { [unowned self] in self.pictureMenu() }
    }
    func start() { window?.focus(first); first.selectAll() }
    /// What the card can have besides names: a kind of line, or a day.
    private func extraFields() -> [MenuItem] {
        func lines(_ kind: WayLines.Kind, _ title: String, _ path: WritableKeyPath<Draft, [Person.Way]>) -> MenuItem {
            MenuItem(title) { [unowned self] in
                if let there = parts.first(where: { $0.kind == kind }) { window?.focus(there.lines.last!.field); return }
                let new = WayLines(kind, []) { [unowned self] in self.draft[keyPath: path] = $0 }
                new.onLines = { [unowned self] in self.showWays() }
                new.controller = controller
                parts.append(new)
                showWays()
                window?.focus(new.lines.last!.field)
            }
        }
        return [lines(.related, tr("Related Name"), \.related), MenuItem(tr("Date")) { [unowned self] in addDate(nil); window?.focus(dayLines.last!.label) },
                lines(.profile, tr("Social Profile"), \.profiles), lines(.chat, tr("Instant Message"), \.chats)]
    }
    private func addDate(_ way: Person.Way?) {
        let line = DateLine(way ?? Person.Way(dayLines.contains { $0.way.label == "anniversary" } ? "other" : "anniversary", Person.Day(month: Calendar.current.component(.month, from: Date()), day: Calendar.current.component(.day, from: Date())).text))
        line.label.controller = controller
        line.onChange = { [unowned self] in draft.dates = dayLines.map(\.way) }
        line.onRemove = { [unowned self, unowned line] in
            dayLines.removeAll { $0 === line }
            draft.dates = dayLines.map(\.way)
            days.show(dayLines)
            days.isHidden = dayLines.isEmpty
            resized()
        }
        dayLines.append(line)
        draft.dates = dayLines.map(\.way)
        days.show(dayLines)
        days.isHidden = false
        resized()
    }
    private func resized() { setNeedsLayout(); controller.cardResized() }
    private func showWays() { ways.show(parts.flatMap(\.lines)); resized() }
    private func showPlaces() {
        // One empty address waits at the end.
        if addresses.last.map({ !$0.place.value.isEmpty }) ?? true { addresses.append(AddressLines(.init(label: addresses.isEmpty ? "home" : "work", value: .init()))) }
        for one in addresses {
            one.controller = controller
            one.onChange = { [unowned self] in
                self.draft.addresses = self.addresses.map(\.place).filter { !$0.value.isEmpty }
                if !self.addresses.last!.place.value.isEmpty { self.showPlaces() }
            }
            one.onRemove = { [unowned self, unowned one] in
                self.addresses.removeAll { $0 === one }
                self.draft.addresses = self.addresses.map(\.place).filter { !$0.value.isEmpty }
                self.showPlaces()
            }
        }
        places.show(addresses)
        resized()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
    override func layout() { stack.frame = bounds }

    // MARK: The picture

    private func pictureMenu() -> Menu {
        Menu([
            MenuItem(tr("Choose Picture…")) { [unowned self] in FileDialog.open(tr("Choose a Picture"), kinds: tr("Pictures"), endings: PictureFile.endings.sorted(), several: false, on: controller.window) { [weak self] in if let path = $0.first { self?.take { Faces.read(path) } } } },
            MenuItem(tr("Paste Picture"), isEnabled: Clipboard.shared.hasPicture) { [unowned self] in Clipboard.shared.readPicture { [weak self] data in if let data { self?.take { Faces.read(data) } } } },
            .separator, MenuItem(tr("Remove Picture"), isEnabled: draft.photo != nil) { [unowned self] in draft.photo = nil; face.face = Face(draft) },
        ])
    }
    private func take(_ read: @escaping @Sendable () -> Raster?) {
        Application.shared.loop.inBackground({ read().flatMap(Faces.packed) }) { [weak self] data in
            guard let self else { return }
            guard let data else { Alert(tr("This picture can’t be used."), message: tr("It may be damaged, or of a kind that can’t be read."), style: .warning).show(on: controller.window); return }
            draft.photo = data
            face.face = Face(draft)
        }
    }
}

/// Lines in one box, with thin lines between them.
private final class LineCard: View {
    private var lines: [View] = []
    func show(_ new: [View]) {
        for view in lines where !new.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in new where view.superview == nil { addSubview(view) }
        lines = new
        arrangeSubviews(new)
        setNeedsLayout()
        setNeedsDisplay()
        accessibilityChanged()
    }
    private static let inset = 8.0
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = width ?? 400
        return Size(w, lines.reduce(Self.inset) { $0 + $1.naturalSize(forWidth: w - 2 * Self.inset).height + Self.inset })
    }
    override func layout() {
        var y = Self.inset
        for line in lines { let h = line.naturalSize(forWidth: bounds.width - 2 * Self.inset).height; line.frame = Rect(Self.inset, y, bounds.width - 2 * Self.inset, h); y += h + Self.inset }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.text.opacity(Theme.appearance == .dark ? 0.06 : 0.035))
        canvas.stroke(bounds, radius: 10, width: 1, theme.separator)
    }
}

/// What a number is for. One can write a label of one's own.
private final class LabelButton: View {
    private let usual: [String], button = PopUpButton([])
    private(set) var label: String
    var onChange: () -> Void = {}
    weak var controller: ContactsWindow?
    init(_ label: String, _ usual: [String], _ name: String) {
        (self.label, self.usual) = (label, usual)
        super.init()
        addSubview(button)
        button.accessibilityLabel = name
        button.onChange = { [unowned self] i in if i < choices.count { self.label = choices[i]; onChange() } else { ask() } }
        update()
    }
    private var choices: [String] { usual + (usual.contains(label) ? [] : [label]) }
    private func update() { button.choices = choices.map(Labels.text) + [tr("Custom…")]; button.selected = choices.firstIndex(of: label)! }
    private func ask() {
        update()
        guard let controller else { return }
        let field = TextField(usual.contains(label) ? "" : label, placeholder: tr("Label")), alert = Alert(tr("Custom Label"))
        field.accessibilityLabel = tr("Label")
        alert.extra = field
        alert.button(tr("OK")) { [weak self] in
            let text = field.text.trimmingCharacters(in: .whitespaces)
            guard let self, !text.isEmpty else { return }
            label = text
            update()
            onChange()
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: controller.window)
        alert.setReady(!field.text.isEmpty)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(112, button.naturalSize().height) }
    override func layout() { button.frame = bounds }
}

/// A label, a field, and a button that takes the line away.
private final class WayLine: View {
    let label: LabelButton, field: TextField, source: Person.Way?
    private let remove = RemoveButton()
    var onRemove: () -> Void = {}
    init(_ way: Person.Way?, _ label: String, _ usual: [String], _ hint: String, _ names: (label: String, remove: String)) {
        source = way
        self.label = LabelButton(way?.label ?? label, usual, names.label)
        field = TextField(way?.value ?? "", placeholder: hint)
        field.accessibilityLabel = hint
        super.init()
        for view in [self.label, field, remove] as [View] { addSubview(view) }
        remove.name = names.remove
        remove.action = { [unowned self] in onRemove() }
        update()
    }
    func update() { remove.isHidden = field.text.isEmpty }
    var way: Person.Way { var out = source ?? Person.Way("", ""); (out.label, out.value) = (label.label, field.text.trimmingCharacters(in: .whitespaces)); return out }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 26) }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft
        func place(_ view: View, _ x: Double, _ width: Double) { view.frame = Rect(rtl ? w - x - width : x, 0, width, bounds.height) }
        place(label, 0, 112)
        place(field, 120, w - 120 - 28)
        place(remove, w - 22, 22)
    }
}
/// A day such as an anniversary: its label, the day, with or without its year.
private final class DateLine: View {
    let label: LabelButton
    private let day: DateField, hasYear: Checkbox, remove = RemoveButton()
    var onChange: () -> Void = {}, onRemove: () -> Void = {}
    private(set) var way: Person.Way
    init(_ way: Person.Way) {
        self.way = way
        let known = Person.Day(way.value) ?? Person.Day(month: 1, day: 1), calendar = Calendar(identifier: .gregorian), this = calendar.component(.year, from: Date())
        label = LabelButton(way.label, ["anniversary", "other"], tr("Label of date"))
        day = DateField(calendar.date(from: DateComponents(year: known.year ?? this, month: known.month, day: known.day, hour: 12)) ?? Date())
        day.accessibilityLabel = tr("Date")
        hasYear = Checkbox(tr("Year"), state: known.year == nil ? .off : .on)
        super.init()
        for view in [label, day, hasYear, remove] as [View] { addSubview(view) }
        remove.name = tr("Remove date")
        remove.action = { [unowned self] in onRemove() }
        let changed = { [unowned self] in
            let parts = calendar.dateComponents([.year, .month, .day], from: day.date)
            self.way = Person.Way(label.label, Person.Day(year: hasYear.state == .on ? parts.year : nil, month: parts.month!, day: parts.day!).text)
            onChange()
        }
        label.onChange = changed
        day.onChange = { _ in changed() }
        hasYear.onChange = { _ in changed() }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 26) }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft, size = day.naturalSize(), box = hasYear.naturalSize()
        func place(_ view: View, _ x: Double, _ width: Double, _ height: Double = 26) { view.frame = Rect(rtl ? w - x - width : x, ((26 - height) / 2).rounded(), width, height) }
        place(label, 0, 112)
        place(day, 120, size.width, size.height)
        place(hasYear, 128 + size.width, box.width, box.height)
        place(remove, w - 22, 22)
    }
}

/// All numbers, or all mail addresses.
private final class WayLines {
    enum Kind { case phone, email, page, related, profile, chat }
    let kind: Kind
    private(set) var lines: [WayLine] = []
    var onLines: () -> Void = {}
    weak var controller: ContactsWindow? { didSet { lines.forEach { $0.label.controller = controller } } }
    private let usual: [String], hint: String, names: (label: String, remove: String), onChange: ([Person.Way]) -> Void
    init(_ kind: Kind, _ ways: [Person.Way], _ onChange: @escaping ([Person.Way]) -> Void) {
        self.kind = kind
        switch kind {
        case .phone: (usual, hint, names) = (["mobile", "home", "work", "main", "home fax", "work fax", "pager", "other"], tr("Phone"), (tr("Label of phone"), tr("Remove phone")))
        case .email: (usual, hint, names) = (["home", "work", "school", "other"], tr("Email"), (tr("Label of email"), tr("Remove email")))
        case .page: (usual, hint, names) = (["home", "work", "other"], tr("Web page"), (tr("Label of web page"), tr("Remove web page")))
        case .related: (usual, hint, names) = (["mother", "father", "parent", "brother", "sister", "child", "friend", "spouse", "partner", "assistant", "manager", "other"], tr("Name"), (tr("Label of related name"), tr("Remove related name")))
        case .profile: (usual, hint, names) = (["mastodon", "bluesky", "x", "linkedin", "facebook", "instagram", "github", "other"], tr("User name or address"), (tr("Service of profile"), tr("Remove profile")))
        case .chat: (usual, hint, names) = (["xmpp", "matrix", "signal", "telegram", "skype", "other"], tr("Address"), (tr("Service of instant message"), tr("Remove instant message")))
        }
        self.onChange = onChange
        ways.forEach { add($0) }
        add(nil)
    }
    private func add(_ way: Person.Way?) {
        // The next one is for something else than those there are.
        let used = lines.map(\.label.label), line = WayLine(way, usual.first { !used.contains($0) } ?? "other", usual, hint, names)
        line.label.controller = controller
        line.label.onChange = { [unowned self] in changed() }
        line.field.onChange = { [unowned self, unowned line] _ in
            line.update()
            if lines.last === line, !line.field.text.isEmpty { add(nil); onLines() }
            changed()
        }
        line.onRemove = { [unowned self, unowned line] in
            lines.removeAll { $0 === line }
            if lines.last?.field.text.isEmpty != true { add(nil) }
            onLines()
            changed()
        }
        lines.append(line)
    }
    private func changed() { onChange(lines.map(\.way).filter { !$0.value.isEmpty }) }
}

private final class AddressLines: View {
    private(set) var place: Draft.Place
    var onChange: () -> Void = {}, onRemove: () -> Void = {}
    weak var controller: ContactsWindow? { didSet { label.controller = controller } }
    private let label: LabelButton, remove = RemoveButton(), fields: [TextField]
    init(_ place: Draft.Place) {
        self.place = place
        label = LabelButton(place.label, ["home", "work", "school", "other"], tr("Label of address"))
        let v = place.value
        fields = [(tr("Street"), v.street.replacingOccurrences(of: "\n", with: ", ")), (tr("Postal code"), v.code), (tr("City"), v.city), (tr("State"), v.region), (tr("Country"), v.country)].map { let f = TextField($0.1, placeholder: $0.0); f.accessibilityLabel = $0.0; return f }
        super.init()
        addSubview(label)
        fields.forEach(addSubview)
        addSubview(remove)
        remove.name = tr("Remove address")
        remove.action = { [unowned self] in onRemove() }
        let street = fields[0].text
        for field in fields {
            field.onChange = { [unowned self] _ in
                let texts = fields.map { $0.text.trimmingCharacters(in: .whitespaces) }
                // A street with several lines stays so while it is not changed.
                self.place.value = Person.Address(street: fields[0].text == street ? v.street : texts[0], city: texts[2], region: texts[3], code: texts[1], country: texts[4])
                remove.isHidden = self.place.value.isEmpty
                onChange()
            }
        }
        label.onChange = { [unowned self] in self.place.label = label.label; onChange() }
        remove.isHidden = v.isEmpty
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 3 * 26 + 2 * 6) }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft, x = 120.0, room = w - x - 28
        func place(_ view: View, _ x: Double, _ line: Int, _ width: Double) { view.frame = Rect(rtl ? w - x - width : x, Double(line) * 32, width, 26) }
        place(label, 0, 0, 112)
        place(fields[0], x, 0, room)
        place(fields[1], x, 1, (room * 0.36).rounded())
        place(fields[2], x + (room * 0.36).rounded() + 6, 1, room - (room * 0.36).rounded() - 6)
        place(fields[3], x, 2, (room * 0.5).rounded() - 3)
        place(fields[4], x + (room * 0.5).rounded() + 3, 2, room - (room * 0.5).rounded() - 3)
        place(remove, w - 22, 0, 22)
    }
}

private final class RemoveButton: PressControl {
    var action: () -> Void = {}, name = ""
    override func press() { action() }
    override var ringRect: Rect { Rect((bounds.width - 18) / 2, (bounds.height - 18) / 2, 18, 18) }
    override var ringRadius: Double { 9 }
    override func draw(_ canvas: Canvas) {
        canvas.fill(ringRect, radius: 9, pressed(Color(hex: 0xEF4444)))
        canvas.draw(.minus, in: ringRect, size: 13, weight: 2.2, Color(1, 1, 1))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: name); out.actions = [.press]; return out }
}
/// Words that open a menu.
private final class PlainButton: PressControl {
    private let title: String
    private var text = CachedText()
    var menu: () -> Menu = { Menu([]) }
    init(_ title: String) { self.title = title; super.init() }
    override func press() { menu().open(below: self) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Font(size: 12, weight: 500), color: theme.accent).width.rounded(.up) + 8, 22) }
    override func draw(_ canvas: Canvas) { text.draw(title, in: bounds, font: Font(size: 12, weight: 500), color: pressed(theme.accent), alignment: .center, on: canvas); drawFocusRing(canvas) }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); out.actions = [.press]; return out }
}
