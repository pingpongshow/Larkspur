import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

// A reader that has ended must not take the app with it.
signal(SIGPIPE, SIG_IGN)

let app = Application.shared
app.name = tr("Preview")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onSettings = { SettingsWindow.show() }
PreviewSettings.store.onChange = { PreviewWindow.settingsChanged() }
app.onReopen = { if PreviewWindow.all.isEmpty { PreviewWindow.askToOpen() } }
app.shouldQuit = {
    PreviewWindow.all.forEach { $0.remember() }
    let edited = PreviewWindow.all.flatMap { window in window.documents.filter(\.isEdited).map { (window, $0) } }
    func review(_ rest: ArraySlice<(PreviewWindow, Document)>) {
        guard let (window, document) = rest.first else { return app.quit() }
        window.review([document]) { review(rest.dropFirst()) }
    }
    if edited.isEmpty { return true }
    if edited.count == 1 { review(edited[...]); return false }
    Alert(tr("You have \(edited.count) documents with unsaved changes. Do you want to review them before quitting?", one: "You have \(edited.count) document with unsaved changes. Do you want to review it before quitting?", count: edited.count), message: tr("If you don’t, your changes will be lost."), style: .warning)
        .button(tr("Review Changes…")) { review(edited[...]) }
        .button(tr("Discard Changes"), role: .destructive) { app.quit() }
        .button(tr("Cancel"), role: .cancel).show()
    return false
}

let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
let isMarkup = CommandLine.arguments.contains("--markup")
AppService.start("org.larkspur.Preview", files.isEmpty ? .activate : isMarkup ? .action("markup", files) : .open(files)) { request, token in
    switch request {
    case .open(let files): PreviewWindow.open(files, token: token)
    case .action("markup", let files): PreviewWindow.open(files, token: token, isMarkup: true)
    default: if let window = PreviewWindow.front ?? PreviewWindow.all.last { window.window.activate(token: token) } else { PreviewWindow.askToOpen() }
    }
}
app.run()
