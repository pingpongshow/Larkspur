import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class DateTimePage: Page {
    private let clock = SystemClock.shared, store = RegionSettings.store
    private let now = Label("", font: Font(size: 13), isSecondary: true)
    private lazy var automatic = Switch { [unowned self] on in clock.setAutomatic(on) { [weak self] in self?.report(tr("The clock cannot be changed."), $0) } }
    private lazy var set = Button(tr("Set…")) { [unowned self] in askForTime() }
    private lazy var nowRow = Row(tr("Date and time"), now, set)
    private lazy var hours = Switch { [unowned self] on in store.change { $0.uses24Hours = on == $0.regionUses24Hours ? nil : on } }
    private lazy var weekday = Switch { [unowned self] on in store.change { $0.showsWeekday = on } }
    private lazy var date = Switch { [unowned self] on in store.change { $0.showsDate = on } }
    private lazy var seconds = Switch { [unowned self] on in store.change { $0.showsSeconds = on } }

    override func build() {
        zoneRow = LinkRow(tr("Time zone")) { [unowned self] in askForZone() }
        add(nil, [Row(tr("Set by itself"), note: tr("From the network."), automatic), nowRow, zoneRow])
        add(tr("Clock in the Menu Bar"), [Row(tr("Day of the week"), weekday), Row(tr("Date"), date), Row(tr("Seconds"), seconds), Row(tr("24-hour time"), hours)],
            note: tr("24-hour time is for all of Larkspur."))
        watch(clock.observe { [unowned self] in refresh() })
        every(1) { [unowned self] in tick() }
    }
    private var zoneRow: LinkRow!
    override func refresh() {
        let settings = store.settings
        (automatic.isOn, automatic.isEnabled) = (clock.isAutomatic, clock.canBeAutomatic)
        if set.isHidden != clock.isAutomatic { set.isHidden = clock.isAutomatic; nowRow.setNeedsLayout() }
        zoneRow.value = SystemClock.title(clock.zone)
        (weekday.isOn, date.isOn, seconds.isOn) = (settings.showsWeekday, settings.showsDate, settings.showsSeconds)
        hours.isOn = settings.uses24Hours ?? settings.regionUses24Hours
        tick()
    }
    private func tick() {
        let format = RegionSettings.format("dMMMMyyyyjmmss")
        format.timeZone = TimeZone(identifier: clock.zone) ?? .current
        let text = format.string(from: Date())
        guard text != now.text else { return }
        now.text = text
        nowRow.setNeedsLayout()
    }
    private func askForZone() {
        clock.loadZones { [weak self] in
            guard let self, !clock.zones.isEmpty else { return }
            let zones = clock.zones.sorted { SystemClock.city($0) < SystemClock.city($1) }
            let choices = zones.map { zone in (SystemClock.title(zone) + " — " + (zone.split(separator: "/").first.map(String.init) ?? ""), zone.replacingOccurrences(of: "_", with: " ") + " " + (Self.country(zone))) }
            Chooser(tr("Time Zone"), list: tr("Cities"), choices: choices, chosen: zones.firstIndex(of: clock.zone), confirm: tr("Choose")) { [weak self] i in
                self?.clock.setZone(zones[i]) { [weak self] in self?.report(tr("The time zone cannot be changed."), $0) }
            }.show(on: owner.window)
        }
    }
    /// The countries that use it, so that "Germany" finds Berlin.
    private static func country(_ zone: String) -> String { countries[zone] ?? "" }
    private static let countries: [String: String] = {
        var out: [String: String] = [:]
        for line in ((try? String(contentsOfFile: "/usr/share/zoneinfo/zone1970.tab", encoding: .utf8)) ?? "").split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "\t")
            guard parts.count >= 3 else { continue }
            out[String(parts[2])] = parts[0].split(separator: ",").compactMap { Locale(identifier: "en").localizedString(forRegionCode: String($0)) }.joined(separator: " ")
        }
        return out
    }()

    private func askForTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: clock.zone) ?? .current
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: Date())
        let names = DateFormatter()
        names.locale = store.settings.locale
        let years = Array(2024...2099), uses24 = store.settings.uses24Hours ?? store.settings.regionUses24Hours
        func hour(_ h: Int) -> String { uses24 ? String(format: "%02d", h) : "\((h + 11) % 12 + 1) " + (h < 12 ? names.amSymbol : names.pmSymbol) }
        let day = PopUpButton((1...31).map(String.init), selected: parts.day! - 1) { parts.day = $0 + 1 }
        let month = PopUpButton(names.monthSymbols, selected: parts.month! - 1) { parts.month = $0 + 1 }
        let year = PopUpButton(years.map(String.init), selected: years.firstIndex(of: parts.year!) ?? 0) { parts.year = years[$0] }
        let hours = PopUpButton((0..<24).map(hour), selected: parts.hour!) { parts.hour = $0 }
        let minutes = PopUpButton((0..<60).map { String(format: "%02d", $0) }, selected: parts.minute!) { parts.minute = $0 }
        for (view, name) in [(day, tr("Day")), (month, tr("Month")), (year, tr("Year")), (hours, tr("Hour")), (minutes, tr("Minute"))] { view.accessibilityLabel = name }
        let alert = Alert(tr("Set the date and time."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .center, [Stack(.horizontal, spacing: 6, [day, month]), year, Stack(.horizontal, spacing: 6, [hours, Label(":"), minutes])])
        alert.button(tr("Set")) { [unowned self] in
            // Not the 31st of February.
            let first = calendar.date(from: DateComponents(year: parts.year, month: parts.month))!
            parts.day = min(parts.day!, calendar.range(of: .day, in: .month, for: first)!.count)
            guard let date = calendar.date(from: parts) else { return }
            clock.setTime(date) { [weak self] in self?.report(tr("The clock cannot be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
}

final class LanguagePage: Page {
    private let language = SystemLanguage.shared, store = RegionSettings.store
    private var languageRow: LinkRow!, regionRow: LinkRow!
    private static let days = [nil, 2, 1, 7] as [Int?]
    private lazy var firstDay = PopUpButton([]) { [unowned self] i in store.change { $0.firstWeekday = Self.days[i] } }
    private let example = Label("", font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 3)
    private lazy var exampleRow = Row(tr("Example"), example)

    override func build() {
        languageRow = LinkRow(tr("Language of apps")) { [unowned self] in askForLanguage() }
        regionRow = LinkRow(tr("Region")) { [unowned self] in askForRegion() }
        add(nil, [languageRow], note: tr("Larkspur speaks English, German, French and Spanish. It and other apps that speak the language start in it once the computer was restarted."))
        add(tr("Formats"), [regionRow, Row(tr("First day of the week"), firstDay), exampleRow], note: tr("For dates, times and numbers in Larkspur. 24-hour time is under Date & Time."))
        add(nil, [LinkRow(tr("Date & Time")) { [unowned self] in owner.go(to: .dateTime) }, LinkRow(tr("Keyboard layouts")) { [unowned self] in owner.go(to: .keyboard) }])
        watch(language.observe { [unowned self] in refresh() })
    }
    private static func region(_ code: String) -> String { Locale(identifier: "en").localizedString(forRegionCode: code) ?? code }
    private static let regions = Locale.Region.isoRegions.filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }.map { (code: $0.identifier, title: region($0.identifier)) }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

    override func refresh() {
        let settings = store.settings, locale = settings.locale
        languageRow.value = SystemLanguage.title(language.current)
        let code = settings.region ?? Language.locale.region?.identifier
        regionRow.value = code.flatMap { $0 == "001" ? nil : Self.region($0) } ?? tr("International")
        let names = DateFormatter()
        names.locale = locale
        var usual = settings
        usual.firstWeekday = nil
        let titles = Self.days.map { $0.map { names.weekdaySymbols[$0 - 1] } ?? tr("As usual (\(names.weekdaySymbols[usual.calendar.firstWeekday - 1]))") }
        if firstDay.choices != titles { firstDay.choices = titles }
        firstDay.selected = Self.days.firstIndex { $0 == settings.firstWeekday } ?? 0
        let number = NumberFormatter()
        (number.locale, number.numberStyle, number.maximumFractionDigits) = (locale, .decimal, 2)
        let now = Date()
        example.text = RegionSettings.format("EEEEdMMMMyyyy").string(from: now) + "\n" + RegionSettings.format("jmm").string(from: now) + "\n" + (number.string(from: 1234567.89) ?? "")
        exampleRow.setNeedsLayout()
    }
    private func askForLanguage() {
        let all = SystemLanguage.all
        guard !all.isEmpty else { return report(tr("There is no list of languages on this computer."), tr("The package “locales” is missing.")) }
        Chooser(tr("Language"), list: tr("Languages"), choices: all.map { (SystemLanguage.title($0), SystemLanguage.englishTitle($0)) }, chosen: all.firstIndex(of: language.current), confirm: tr("Choose")) { [weak self] i in
            self?.language.set(all[i]) { [weak self] problem in
                self?.report(tr("The language cannot be changed."), problem)
            }
        }.show(on: owner.window)
    }
    private func askForRegion() {
        let code = store.settings.region ?? Language.locale.region?.identifier
        Chooser(tr("Region"), list: tr("Regions"), choices: Self.regions.map { ($0.title, $0.code) }, chosen: Self.regions.firstIndex { $0.code == code }, confirm: tr("Choose")) { [weak self] i in
            self?.store.change { $0.region = Self.regions[i].code }
        }.show(on: owner.window)
    }
}

final class SearchPage: Page {
    private let store = SearchSettings.store
    private lazy var contents = Switch { [unowned self] on in store.change { $0.contents = on } }
    private var card: Card!, shown: [String]?
    private lazy var addRow: View = {
        let button = Button(tr("Add Folder…")) { [unowned self] in
            FileDialog.openFolder(tr("Leave Out a Folder")) { [weak self] folder in
                self?.store.change { if !$0.excluded.contains(folder) { $0.excluded.append(folder) } }
            }
        }
        return Inset(Stack(.horizontal, [Spacer(), button]), Insets(top: 8, left: 12, bottom: 8, right: 12))
    }()
    override func build() {
        add(nil, [Row(tr("Find words in documents"), note: tr("Otherwise only names are searched."), contents)])
        card = add(tr("Left Out"), [addRow], note: tr("The search never looks into these folders. What it knows of them is removed at once. It never leaves this computer."))
        add(nil, [LinkRow(tr("Shortcut for the search")) { [unowned self] in owner.go(to: .keyboard) }])
    }
    override func refresh() {
        contents.isOn = store.settings.contents
        guard store.settings.excluded != shown else { return }
        shown = store.settings.excluded
        card.show(store.settings.excluded.map { folder in
            let button = Button(tr("Remove")) { [unowned self] in store.change { $0.excluded.removeAll { $0 == folder } } }
            let name = URL(fileURLWithPath: folder).lastPathComponent, home = NSHomeDirectory()
            button.accessibilityLabel = tr("Remove \(name)")
            return Row(name, note: folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder, icon: Mark(.folder), button)
        } + [addRow])
    }
}
