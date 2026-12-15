import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class NotificationsPage: Page {
    private let store = NotificationSettings.store
    private static let styles: [NotificationSettings.Style] = [.banner, .quiet, .off]
    private lazy var focus = Switch { [unowned self] on in store.change { $0.focus(on) } }
    private lazy var focusRow = Row(tr("Do Not Disturb"), icon: Mark(.moon), focus)
    private var apps: Card!, rows: [(id: String, name: String, row: Row, button: PopUpButton)] = []
    private let none = Row(tr("No app has sent a notification yet"))

    override func build() {
        add(nil, [focusRow], note: tr("Notifications still go to the list behind the clock, without banners and sounds. Urgent ones come through."))
        apps = add(tr("Apps"), [none], note: tr("Quiet ones only go to the list behind the clock."))
    }
    override func refresh() {
        let now = store.settings
        focus.isOn = now.isFocused
        focusRow.setNote(now.focusEnds != nil && now.isFocused ? now.focusSummary : "")
        let all = now.known.map { (id: $0.key, name: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !all.elementsEqual(rows, by: { $0.id == $1.id && $0.name == $1.name }) {
            rows = all.map { app in
                let button = PopUpButton([tr("Banners"), tr("Quiet", context: "notifications"), tr("Off")]) { [unowned self] i in
                    store.change { $0.apps[app.id] = Self.styles[i] == .banner ? nil : Self.styles[i] }
                }
                return (app.id, app.name, Row(app.name, icon: AppMark(app.id, name: app.name), button), button)
            }
            apps.show(rows.isEmpty ? [none] : rows.map(\.row))
        }
        for row in rows { row.button.selected = Self.styles.firstIndex(of: now.style(of: row.id)) ?? 0 }
    }
}
