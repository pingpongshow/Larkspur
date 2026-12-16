import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Text Editor")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.dockMenu = Menu([MenuItem(tr("New Document")) { EditorWindow.new() }])
app.onSettings = { SettingsWindow.show() }
app.onReopen = { if EditorWindow.all.isEmpty { EditorWindow.new() } }
app.shouldQuit = {
    let edited = EditorWindow.all.flatMap { window in window.tabs.filter(\.isEdited).map { (window, $0) } }
    func review(_ rest: ArraySlice<(EditorWindow, Document)>) {
        guard let (window, document) = rest.first else {
            EditorWindow.all.flatMap(\.tabs).forEach { $0.dropDraft() }
            return app.quit()
        }
        window.review([document]) { review(rest.dropFirst()) }
    }
    if edited.isEmpty { return true }
    if edited.count == 1 { review(edited[...]); return false }
    Alert(tr("You have \(edited.count) documents with unsaved changes. Do you want to review them before quitting?", one: "You have \(edited.count) document with unsaved changes. Do you want to review it before quitting?", count: edited.count), message: tr("If you don’t, your changes will be lost."), style: .warning)
        .button(tr("Review Changes…")) { review(edited[...]) }
        .button(tr("Discard Changes"), role: .destructive) { EditorWindow.all.flatMap(\.tabs).forEach { $0.dropDraft() }; app.quit() }
        .button(tr("Cancel"), role: .cancel).show()
    return false
}
EditorSettings.store.onChange = { EditorWindow.settingsChanged(); SettingsWindow.refresh() }

let words = Array(CommandLine.arguments.dropFirst()), files = AppService.files(words.filter { !$0.hasPrefix("--") })
var hasRecovered = false
AppService.start("org.larkspur.TextEditor", !files.isEmpty ? .open(files) : words.contains("--new") ? .action("new", []) : .activate) { request, token in
    if !hasRecovered {
        hasRecovered = true
        for document in Document.recover() { EditorWindow.place(document, inTab: false) }
    }
    switch request {
    case .open(let files): EditorWindow.open(files, token: token)
    case .action("new", _): EditorWindow.new().window.activate(token: token)
    default: (EditorWindow.front ?? EditorWindow.all.last ?? EditorWindow.new()).window.activate(token: token)
    }
}
app.run()
