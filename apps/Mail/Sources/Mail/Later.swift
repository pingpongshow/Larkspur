import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

/// Asks for a day and a time, as for Remind Me Later… and Send Later….
enum WhenSheet {
    static func ask(_ title: String, _ button: String, on window: Window?, _ done: @escaping (Date) -> Void) {
        let c = RegionSettings.store.settings.calendar, now = Date(), start = c.startOfDay(for: now)
        // Today and the next five weeks.
        let days = (0..<36).map { c.date(byAdding: .day, value: $0, to: start)! }
        let names = days.enumerated().map { i, d in i == 0 ? tr("Today") : i == 1 ? tr("Tomorrow") : DateWords.text(d, "EEEEdMMMM") }
        var day = 1
        let soon = c.dateComponents([.hour], from: now.addingTimeInterval(3600))
        let dayButton = PopUpButton(names, selected: day) { day = $0 }
        dayButton.accessibilityLabel = tr("Day")
        let time = NumberFields([.init(tr("Hour"), 0...23), .init(tr("Minute"), 0...59)], values: [max(8, min(21, soon.hour ?? 9)), 0], font: Font(size: 15))
        time.accessibilityLabel = tr("Time")
        let note = Label("", isSecondary: true)
        func chosen() -> Date? {
            let v = time.values
            return c.date(bySettingHour: v[0], minute: v[1], second: 0, of: days[day])
        }
        let alert = Alert(title)
        func check() {
            let d = chosen()
            let ok = d.map { $0 > Date().addingTimeInterval(30) } ?? false
            note.text = ok ? "" : tr("Choose a time to come.")
            alert.setReady(ok)
        }
        dayButton.onChange = { day = $0; check() }
        time.onChange = { _ in check() }
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [Card([Row(tr("Day"), dayButton), Row(tr("Time"), time)]), note])
        alert.button(button) { if let d = chosen() { done(d) } }.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
        check()
    }
}

/// A smart mailbox: a name, words to look for, and which messages.
enum SmartSheet {
    static func edit(_ id: String?) {
        let old = id.flatMap { i in MailSettings.store.settings.smart.first { $0.id == i } } ?? SmartBox()
        let name = TextField(old.name, placeholder: tr("Name")), words = TextField(old.words, placeholder: tr("from:jane subject:trip"))
        name.accessibilityLabel = tr("Name")
        words.accessibilityLabel = tr("Contains")
        let shows = [tr("All Messages"), tr("Unread Only"), tr("Flagged Only"), tr("With Attachments Only")]
        var show = old.show
        let kind = PopUpButton(shows, selected: old.show) { show = $0 }
        kind.accessibilityLabel = tr("Messages")
        let alert = Alert(id == nil ? tr("New Smart Mailbox") : tr("Edit Smart Mailbox"), message: tr("It shows the messages of all folders that contain the words. “from:” and “subject:” look in one place."))
        alert.extra = Card([Row(tr("Name"), name), Row(tr("Contains"), words), Row(tr("Messages"), kind)])
        func check(_: String = "") { alert.setReady(!name.text.allSatisfy(\.isWhitespace)) }
        name.onChange = check
        alert.button(id == nil ? tr("Create") : tr("Save")) {
            var box = old
            (box.name, box.words, box.show) = (name.text.trimmingCharacters(in: .whitespaces), words.text.trimmingCharacters(in: .whitespaces), show)
            MailSettings.store.change { s in if let i = s.smart.firstIndex(where: { $0.id == box.id }) { s.smart[i] = box } else { s.smart.append(box) } }
            MailWindow.show()
            MailWindow.current?.show(.smart(box.id))
        }.button(tr("Cancel"), role: .cancel)
        alert.show(on: MailWindow.current?.window).focus(name)
        check()
    }
}

/// A rule: when a message comes that says something, something is done with it.
enum RuleSheet {
    static let fields: [(MailRule.Field, String)] = [(.from, tr("From", context: "rule")), (.to, tr("To", context: "rule")), (.subject, tr("Subject", context: "rule")), (.any, tr("Anywhere", context: "rule"))]
    static let actions: [(MailRule.Action, String)] = [(.move, tr("Move to Folder")), (.flag, tr("Flag")), (.read, tr("Mark as Read")), (.archive, tr("Archive")), (.trash, tr("Move to Trash"))]
    static func title(_ r: MailRule) -> String {
        let field = fields.first { $0.0 == r.field }?.1 ?? "", action = actions.first { $0.0 == r.action }?.1 ?? ""
        return tr("\(field) contains “\(r.words)”: \(action)")
    }
    static func edit(_ id: String?, on window: Window?) {
        let post = Post.shared, old = id.flatMap { i in MailSettings.store.settings.rules.first { $0.id == i } } ?? MailRule(account: post.main?.id ?? "")
        var rule = old
        // Folders that a message can be moved to, of all accounts.
        let folders = post.boxes.filter { $0.isSelectable && ![.outbox, .all, .inbox, .drafts].contains($0.role) }
        func folderName(_ b: Box) -> String { post.title(b) + (post.accounts.count > 1 ? " – " + (post.accounts.first { $0.id == b.account }?.title ?? "") : "") }
        let field = PopUpButton(fields.map(\.1), selected: fields.firstIndex { $0.0 == old.field } ?? 0) { rule.field = fields[$0].0 }
        let words = TextField(old.words, placeholder: tr("Words"))
        let folder = PopUpButton(folders.map(folderName), selected: folders.firstIndex { $0.account == old.account && $0.path == old.folder } ?? 0) { i in (rule.account, rule.folder) = (folders[i].account, folders[i].path) }
        if let first = folders.first, rule.folder.isEmpty { (rule.account, rule.folder) = (first.account, first.path) }
        let folderRow = Row(tr("Folder"), folder)
        var check: () -> Void = {}
        let action = PopUpButton(actions.map(\.1), selected: actions.firstIndex { $0.0 == old.action } ?? 0) { rule.action = actions[$0].0; folder.isEnabled = rule.action == .move; check() }
        folder.isEnabled = rule.action == .move
        (field.accessibilityLabel, words.accessibilityLabel, action.accessibilityLabel, folder.accessibilityLabel) = (tr("If"), tr("Contains"), tr("Then"), tr("Folder"))
        let alert = Alert(id == nil ? tr("New Rule") : tr("Edit Rule"), message: tr("Rules are applied to messages as they come into an inbox."))
        alert.extra = Card([Row(tr("If"), field), Row(tr("Contains"), words), Row(tr("Then"), action), folderRow])
        check = { alert.setReady(!words.text.allSatisfy(\.isWhitespace) && (rule.action != .move || !folders.isEmpty)) }
        words.onChange = { _ in check() }
        alert.button(id == nil ? tr("Add") : tr("Save")) {
            rule.words = words.text.trimmingCharacters(in: .whitespaces)
            MailSettings.store.change { s in if let i = s.rules.firstIndex(where: { $0.id == rule.id }) { s.rules[i] = rule } else { s.rules.append(rule) } }
            SettingsWindow.fill()
        }.button(tr("Cancel"), role: .cancel)
        alert.show(on: window).focus(words)
        check()
    }
}
