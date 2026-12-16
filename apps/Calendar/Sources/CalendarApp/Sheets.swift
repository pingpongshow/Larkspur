import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is asked in dialogs of their own: new calendars, files, a date to go to.
enum Sheets {
    static func newCalendar(_ c: CalendarWindow) { BookSheet.show(.events, on: c.window) }

    static func subscribe(_ c: CalendarWindow, _ address: String = "") {
        let field = TextField(address, placeholder: "webcal://example.org/holidays.ics"), name = TextField("", placeholder: tr("Name (optional)"))
        (field.accessibilityLabel, name.accessibilityLabel) = (tr("Address"), tr("Name"))
        let alert = Alert(tr("Subscribe to a Calendar"), message: tr("It is read again every 15 minutes, and can’t be changed here."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [field, name])
        alert.button(tr("Subscribe")) {
            guard let url = self.address(field.text) else { return }
            let host = URL(string: url)?.host ?? tr("Calendar"), words = name.text.trimmingCharacters(in: .whitespaces)
            var info = BookInfo(words.isEmpty ? host : words, [.events], color: BookInfo.colors[Books.shared.books(.events).count % BookInfo.colors.count].color)
            (info.subscription, info.isReadOnly, info.order) = (url, true, 1000)
            Books.shared.save(info)
            Books.shared.refresh()
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(self.address($0) != nil) }
        alert.show(on: c.window)
        alert.setReady(self.address(address) != nil)
    }
    static func address(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for old in ["webcals://", "webcal://"] where text.lowercased().hasPrefix(old) { text = "https://" + text.dropFirst(old.count) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        return text
    }

    static func goToDate(_ c: CalendarWindow) {
        let field = DateField(Days.date(c.day))
        let alert = Alert(tr("Go to Date"))
        alert.extra = Stack(.horizontal, [Spacer(), field, Spacer()])
        alert.button(tr("Go")) { c.go(to: Days.index(field.date)) }.button(tr("Cancel"), role: .cancel).show(on: c.window)
        field.edit()
    }

    // MARK: Files

    static func export(_ info: BookInfo, _ c: CalendarWindow) {
        FileDialog.save(tr("Export Calendar"), name: info.name.replacingOccurrences(of: "/", with: "-") + ".ics", [.init(tr("Calendars"), ["ics"])], on: c.window) { answer in
            guard let path = answer?.files.first, let book = Books.shared[info.id] else { return }
            var file = Component("VCALENDAR", [Property("VERSION", "2.0"), Property("PRODID", "-//Larkspur//Larkspur//EN")])
            file.setText("X-WR-CALNAME", info.name)
            var zones = Set<String>()
            for item in book.items.values.sorted(by: { $0.name < $1.name }) {
                for child in item.entry?.file.withZones().children ?? [] where child.name != "VTIMEZONE" || zones.insert(child.text("TZID")).inserted { file.children.append(child) }
            }
            do { try Data(file.written.utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
                Alert(tr("“\(info.name)” can’t be exported."), message: error.localizedDescription, style: .warning).show(on: c.window)
            }
        }
    }
    static func importFiles(_ c: CalendarWindow) { FileDialog.open(tr("Import Events"), kinds: tr("Calendars"), endings: ["ics", "ical", "ifb"], on: c.window) { add($0, c) } }

    /// Events of files, such as of one that came with an invitation.
    static func add(_ paths: [String], _ c: CalendarWindow) {
        Application.shared.loop.inBackground({ () -> (entries: [Entry], bad: [String]) in
            var out: [Entry] = [], bad: [String] = []
            for path in paths {
                guard let data = FileManager.default.contents(atPath: path), data.count < 64 << 20 else { bad.append(path); continue }
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                let all = Component.parse(text).filter { $0.name == "VCALENDAR" }.flatMap(Entry.split).filter { $0.kind == .event }
                if all.isEmpty { bad.append(path) } else { out += all }
            }
            return (out, bad)
        }) { [weak c] entries, bad in
            guard let c else { return }
            if entries.isEmpty {
                let name = bad.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                Alert(tr("There are no events in “\(name)”."), message: tr("It may be damaged, or not be a calendar file."), style: .warning).show(on: c.window)
                return
            }
            ask(entries, c)
        }
    }
    private static func ask(_ entries: [Entry], _ c: CalendarWindow) {
        let books = Books.shared.books(.events).filter { !Agenda.shared.isFixed($0.id) }
        guard let usual = CalendarSettings.bookForNew else { return Sheets.newCalendar(c) }
        let first = entries[0].occurrences(from: .distantPast, to: .distantFuture, most: 1).first.map { Shown("", "", $0) }
        // Those that are here already get what the file says now.
        var known: [String: (book: String, item: String)] = [:]
        for book in books { for item in book.items.values { if let uid = item.entry?.uid { known[uid] = (book.id, item.name) } } }
        let old = entries.filter { known[$0.uid] != nil }.count
        let place = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == usual.id } ?? 0)
        place.accessibilityLabel = tr("Calendar")
        let earliest = entries.compactMap { $0.occurrences(from: .distantPast, to: .distantFuture, most: 1).first?.start }.min().map { DateWords.day($0) } ?? ""
        var words = entries.count == 1 ? first?.when ?? "" : tr("From \(earliest) on.")
        if old > 0 { words += "\n" + (entries.count == 1 ? tr("It is in your calendar already and will be brought up to date.") : tr("\(old) of them are in your calendars already and will be brought up to date.", one: "\(old) of them is in your calendars already and will be brought up to date.", count: old)) }
        let name = first?.name ?? tr("New Event")
        let alert = Alert(entries.count == 1 ? tr("Add “\(name)”?") : tr("Add \(entries.count) events?", one: "Add \(entries.count) event?", count: entries.count), message: words)
        alert.extra = place
        alert.button(tr("Add")) {
            let to = books[place.selected].id
            Books.shared.step(entries.count == 1 ? tr("Add Event", context: "undo") : tr("Add Events", context: "undo")) {
                Books.shared.together { for entry in entries { if let at = known[entry.uid] { Books.shared.save(entry, as: at.item, in: at.book) } else { Books.shared.save(entry, in: to) } } }
            }
            if let first { c.go(to: first.days.lowerBound) }
        }.button(tr("Cancel"), role: .cancel).show(on: c.window)
    }
}

/// What is chosen once, and holds for all calendars.
enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let books = Books.shared.books(.events).filter { !Agenda.shared.isFixed($0.id) }, now = CalendarSettings.now
        let book = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == CalendarSettings.bookForNew?.id } ?? 0) { i in CalendarSettings.store.change { $0.book = books[i].id } }
        let choices = Component.Alert.choices(isDay: false), times: [Int?] = [nil] + choices.map { if case .before(let s) = $0 { -(s.days * 86400 + s.seconds) } else { nil } }
        let alert = PopUpButton([tr("None")] + choices.map { $0.words(isDay: false) }, selected: times.firstIndex(of: now.alert) ?? 0) { i in CalendarSettings.store.change { $0.alert = times[i] } }
        let weeks = Switch(isOn: now.showsWeekNumbers) { on in CalendarSettings.store.change { $0.showsWeekNumbers = on } }
        let birthdays = Switch(isOn: now.showsBirthdays) { on in CalendarSettings.store.change { $0.showsBirthdays = on } }
        let accounts = LinkRow(tr("Accounts"), value: "\(AccountSettings.store.settings.accounts.count)") { SettingsApp.open(.accounts) }, region = LinkRow(tr("First day of the week and 24-hour time")) { SettingsApp.open(.language) }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Card([Row(tr("Calendar for new events"), book), Row(tr("Alert of new events"), alert)]),
            Card([Row(tr("Week numbers"), weeks), Row(tr("Birthdays"), note: tr("From your contacts."), birthdays)]), Card([accounts, region]),
        ])
        let size = Size(460, stack.naturalSize(forWidth: 460).height.rounded(.up)), new = Window(title: tr("Calendar Settings"), size: size, minimumSize: Size(460, 240), kind: .settings)
        new.content.addSubview(Filling(ScrollView(stack)))
        new.onClose = { window = nil }
        window = new
    }
}
