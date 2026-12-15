import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Dictionary")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { DictionaryWindow.show() }
let asked = CommandLine.arguments.dropFirst().first.flatMap { word(ofAddress: $0) ?? ($0.hasPrefix("-") ? nil : $0) }
AppService.start("org.larkspur.Dictionary", asked.map { .action("look-up", [$0]) } ?? .activate) { request, token in
    DictionaryWindow.show(token: token)
    if case .action("look-up", let words) = request, let word = words.first { DictionaryWindow.current?.ask(about: word) }
}
app.run()
