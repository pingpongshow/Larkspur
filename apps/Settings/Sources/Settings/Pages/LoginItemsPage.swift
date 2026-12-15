import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What opens by itself at login.
final class LoginItemsPage: Page {
    private var card: Card!, shown: [LoginItems.Item]?, watch: FolderWatch?
    private let none = Row(tr("Nothing opens at login"))

    override func build() {
        card = add(tr("Open at Login"), [none], note: tr("These open when you log in. Apps can add themselves here, and the switch keeps one from opening without forgetting it."))
        add(Stack(.horizontal, [Button(tr("Add App…")) { [unowned self] in choose() }, Spacer()]))
        try? FileManager.default.createDirectory(atPath: LoginItems.folder, withIntermediateDirectories: true)
        watch = FolderWatch(LoginItems.folder) { [weak self] in self?.refresh() }
    }
    override func refresh() {
        let all = LoginItems.list()
        guard all != shown else { return }
        shown = all
        card.show(all.isEmpty ? [none] : all.map { item in
            let isOn = Switch { on in LoginItems.set(item.id, on: on) }
            isOn.isOn = item.isOn
            isOn.accessibilityLabel = tr("Open \(item.name) at login")
            let remove = Button(tr("Remove")) { [unowned self] in LoginItems.remove(item.id); later() }
            remove.accessibilityLabel = tr("Remove \(item.name)")
            return Row(item.name, note: DesktopEntry.find(item.id) == nil ? item.command : "", icon: AppMark(item.id, name: item.name), Stack(.horizontal, spacing: 12, [remove, isOn]))
        })
        setNeedsLayout()
    }
    /// The button that was pressed goes, so not while it is at work.
    private func later() { Application.shared.loop.post { [weak self] in self?.refresh() } }
    private func choose() {
        let here = Set(LoginItems.list().map(\.id)), apps = FileApps.all().filter { !$0.isHidden && !here.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !apps.isEmpty else { return }
        let list = PopUpButton(apps.map(\.name)), alert = Alert(tr("Which app should open at login?"))
        list.accessibilityLabel = tr("App")
        alert.extra = list
        alert.button(tr("Add")) { [unowned self] in if apps.indices.contains(list.selected) { LoginItems.add(apps[list.selected]); later() } }.button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
}
