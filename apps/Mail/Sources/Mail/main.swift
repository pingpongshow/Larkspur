import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

signal(SIGPIPE, SIG_IGN)
let app = Application.shared
app.name = tr("Mail")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
Post.shared.start()
app.mainMenu = MainMenu.make()
People.start()
app.onReopen = { MailWindow.show() }
app.onSettings = { SettingsWindow.show() }
app.shouldQuit = { ComposeWindow.saveAll(); Post.shared.stop(); return true }
RegionSettings.store.onChange = { MailWindow.current?.refresh() }
app.loop.inBackground({ Files.tidy() }) {}

/// Links to addresses, and messages that were saved.
let words = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
func open(_ some: [String], _ token: String?) {
    for s in some {
        if s.lowercased().hasPrefix("mailto:") { if let d = Mailto.draft(s) { ComposeWindow.begin(d) } } else if s.lowercased().hasSuffix(".eml") || FileApps.kind(of: s) == "message/rfc822" { MessageWindow.open(s) }
    }
    // All others are sent to somebody.
    let files = some.filter { !$0.lowercased().hasPrefix("mailto:") && !$0.lowercased().hasSuffix(".eml") && FileApps.kind(of: $0) != "message/rfc822" }
    if !files.isEmpty { ComposeWindow.begin(Draft(), files: files) }
}
func handle(_ request: AppService.Request, _ token: String?) {
    switch request {
    case .open(let some): open(some, token)
    case .action("new", _): ComposeWindow.write(to: [])
    case .action("settings", _): MailWindow.show(token: token); SettingsWindow.show()
    case .action("link", let some): open(some, token)
    default: MailWindow.show(token: token)
    }
}
let links = words.filter { $0.lowercased().hasPrefix("mailto:") }, files = AppService.files(words.filter { !links.contains($0) })
if CommandLine.arguments.contains("--background") { AppService.serve("org.larkspur.Mail", handle) } else {
    AppService.start("org.larkspur.Mail", CommandLine.arguments.contains("--new") ? .action("new", []) : CommandLine.arguments.contains("--settings") ? .action("settings", []) : !links.isEmpty ? .action("link", links) : files.isEmpty ? .activate : .open(files), handle)
}
app.run()
