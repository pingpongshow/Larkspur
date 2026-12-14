import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

signal(SIGPIPE, SIG_IGN)
let app = Application.shared
var hasRestored = false
app.name = "Browser"
app.version = "0.1"
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onSettings = { SettingsWindow.show() }
app.onReopen = { if BrowserWindow.all.isEmpty { BrowserWindow.open() } }
app.atEnd { BrowserWindow.end() }
History.shared.onChange = BrowserWindow.shelfChanged
Bookmarks.shared.onChange.append(BrowserWindow.shelfChanged)
Bookmarks.shared.onProblem = { Alert("Bookmarks can’t be saved.", message: $0, style: .warning).show(on: BrowserWindow.front?.window) }
TabGroups.shared.onChange = BrowserWindow.shelfChanged
let wanted = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }.map { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0).standardizedFileURL.path : $0 }
AppService.start("org.larkspur.Browser", wanted.isEmpty ? .activate : .action("open", wanted)) { request, token in
    let isFirst = BrowserWindow.all.isEmpty
    if isFirst, BrowserSettings.now.opens == "tabs", !hasRestored { _ = BrowserWindow.restore(token: token) }
    hasRestored = true
    switch request {
    case .open(let all), .action("open", let all):
        // Links of other apps never go into a private window.
        for one in all.prefix(20) {
            if let w = BrowserWindow.all.first(where: { $0.window.isMain && !$0.session.isPrivate }) ?? BrowserWindow.all.first(where: { !$0.session.isPrivate }) { w.showOverview(false); w.add(address: one); w.window.activate(token: token) } else { BrowserWindow.open(one, token: token) }
        }
    default: if let w = BrowserWindow.front ?? BrowserWindow.all.first { w.window.activate(token: token) } else { BrowserWindow.open(token: token) }
    }
}
app.run()
