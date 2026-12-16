import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// Goes back to how files were.
//   Snapshots [FOLDER or FILE]
if Thumbnail.runIfAsked() { exit(0) }
let app = Application.shared
app.name = tr("Snapshots")
app.version = "0.1"
app.onSettings = { SettingsWindow.show() }
func fileItems() -> [MenuItem] {
    let w = SnapshotsWindow.current
    return [MenuItem(tr("Restore"), shortcut: Shortcut("r"), isEnabled: w?.canRestore == true) { w?.restore() }, MenuItem(tr("Restore To…"), shortcut: Shortcut("r", [.command, .shift]), isEnabled: w?.canRestore == true) { w?.restoreElsewhere() }, .separator,
            MenuItem(tr("Take a Snapshot Now"), isEnabled: w != nil) { w?.take() }, MenuItem(tr("Delete This Snapshot…"), isEnabled: w?.hasMoment == true) { w?.deleteChosen() }]
}
func viewItems() -> [MenuItem] {
    let w = SnapshotsWindow.current
    return [MenuItem(tr("Enclosing Folder"), shortcut: Shortcut(.up), isEnabled: w?.canGoUp == true) { w?.goUp() }, .separator,
            MenuItem(tr("Only What Is Different"), isEnabled: w != nil, state: w?.onlyChanged == true ? .on : .off) { w?.toggleChanged() },
            MenuItem(tr("Show Hidden Files"), shortcut: Shortcut(".", [.command, .shift]), isEnabled: w != nil, state: w?.showsHidden == true ? .on : .off) { w?.toggleHidden() }]
}
let file = MenuItem.file(fileItems()), view = MenuItem.view(viewItems())
file.submenu!.willOpen = { $0.items = fileItems() }
view.submenu!.willOpen = { $0.items = viewItems() }
app.mainMenu = Menu([file, .edit([]), view, .window([MenuItem(tr("Snapshots"), shortcut: Shortcut("0")) { SnapshotsWindow.show() }])])
app.onReopen = { SnapshotsWindow.show() }
let given = CommandLine.arguments.dropFirst().first
AppService.start("org.larkspur.Snapshots", given.map { .open([$0]) } ?? .activate) { request, token in
    if case .open(let files) = request { SnapshotsWindow.show(files.first, token: token) } else { SnapshotsWindow.show(token: token) }
}
app.run()
