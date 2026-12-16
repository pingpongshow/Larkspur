import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

signal(SIGPIPE, SIG_IGN)
// Before anything reads where the browser keeps its files.
WebApps.current = WebApps.load(CommandLine.arguments)
let app = Application.shared
var hasRestored = false
app.name = WebApps.current?.name ?? tr("Browser")
if let web = WebApps.current { app.id = web.program }
app.version = "0.1"
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
// Before the first page, which gets what they put into pages.
Extensions.shared.start()
app.onSettings = { SettingsWindow.show() }
app.onReopen = { if BrowserWindow.all.isEmpty { BrowserWindow.open() } }
app.atEnd { BrowserWindow.end() }
History.shared.onChange = BrowserWindow.shelfChanged
Bookmarks.shared.onChange.append(BrowserWindow.shelfChanged)
Bookmarks.shared.onProblem = { Alert(tr("Bookmarks can’t be saved."), message: $0, style: .warning).show(on: BrowserWindow.front?.window) }
TabGroups.shared.onChange = BrowserWindow.shelfChanged
AllSites.store.onChange = BrowserWindow.sitesChanged
BrowserSettings.store.onChange = { for w in BrowserWindow.all { w.settingsChanged() } }
app.loop.schedule(after: 30, every: 3600) { BrowserWindow.closeOld() }
let wanted = CommandLine.arguments.dropFirst().enumerated().filter { i, one in !one.hasPrefix("--") && (i == 0 || CommandLine.arguments[i] != "--web-app") }.map(\.1).map { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0).standardizedFileURL.path : $0 }
// What the menu of the Dock asks for.
let asks = CommandLine.arguments.contains("--private-window") ? "private" : CommandLine.arguments.contains("--new-window") ? "window" : nil
AppService.start(WebApps.current?.entryID ?? "org.larkspur.Browser", !wanted.isEmpty ? .action("open", wanted) : asks.map { .action($0, []) } ?? .activate) { request, token in
    let isFirst = BrowserWindow.all.isEmpty
    if isFirst, BrowserSettings.now.opens == "tabs", !hasRestored { _ = BrowserWindow.restore(token: token) }
    hasRestored = true
    switch request {
    case .open(let all), .action("open", let all):
        // Links of other apps never go into a private window.
        for one in all.prefix(20) {
            if let w = BrowserWindow.all.first(where: { $0.window.isMain && !$0.session.isPrivate }) ?? BrowserWindow.all.first(where: { !$0.session.isPrivate }) { w.showOverview(false); w.add(address: one); w.window.activate(token: token) } else { BrowserWindow.open(one, token: token) }
        }
    case .action("window", _): if !isFirst || BrowserWindow.all.isEmpty { BrowserWindow.open(token: token) }
    case .action("private", _): BrowserWindow.open(isPrivate: true, token: token)
    default: if let w = BrowserWindow.front ?? BrowserWindow.all.first { w.window.activate(token: token) } else { BrowserWindow.open(token: token) }
    }
}
app.run()
