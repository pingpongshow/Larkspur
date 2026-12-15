import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

// Finds, installs, updates and removes apps from Flathub.
//   Software [ID]        the window, with one app open
//   Software --automatic  once a day, without any window
signal(SIGPIPE, SIG_IGN)
let words = CommandLine.arguments.dropFirst()
if words.first == "--automatic" {
    guard SoftwareSettings.store.settings.keepsCurrent else { exit(0) }
    let list = [Store.tool, "automatic"], copies = list.map { strdup($0) } + [nil]
    execv(list[0], copies)
    exit(1)
}
let app = Application.shared
app.name = tr("Software")
app.version = "0.1"
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onSettings = { SettingsWindow.show() }
app.onReopen = { SoftwareWindow.show() }
app.shouldQuit = {
    guard let job = Store.shared.jobs.first(where: \.isRunning) else { return true }
    Store.shared.stop(job.id)
    return true
}
// appstream:org.example.App is how websites name one.
let wanted = words.first { !$0.hasPrefix("--") }.map { $0.replacingOccurrences(of: "appstream://", with: "").replacingOccurrences(of: "appstream:", with: "") }
var opening = wanted
let loaded = Store.shared.observe { if let id = opening, Store.shared.byID[id] != nil { opening = nil; SoftwareWindow.current?.open(id: id) } }
AppService.start("org.larkspur.Software", wanted.map { .open([$0]) } ?? .activate) { request, token in
    SoftwareWindow.show(token: token)
    if case .open(let ids) = request, let id = ids.first { let name = id.replacingOccurrences(of: "appstream://", with: "").replacingOccurrences(of: "appstream:", with: ""); if Store.shared.byID[name] != nil { SoftwareWindow.current?.open(id: name) } else { opening = name } }
}
Store.shared.start()
app.run()
