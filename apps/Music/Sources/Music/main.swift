import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

signal(SIGPIPE, SIG_IGN)
let app = Application.shared
app.name = tr("Music")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { MusicWindow.show() }
app.onSettings = { SettingsWindow.show() }
app.shouldQuit = { Playback.shared.remember(); Library.shared.saveNow(); return true }

/// What was heard last waits where it was, once its songs are known.
var starting: Observation? = Library.shared.observe {
    guard Library.shared.hasLoaded else { return }
    app.loop.schedule(after: 0) { starting = nil; Playback.shared.restore(); waiting.forEach { $0() }; waiting = [] }
}
var waiting: [() -> Void] = []
func loaded(_ action: @escaping () -> Void) { if starting == nil { action() } else { waiting.append(action) } }

/// Plays files, whether they are in the library or not.
func play(_ files: [String]) {
    let lists = files.filter { ["m3u", "m3u8"].contains(($0 as NSString).pathExtension.lowercased()) }, rest = files.filter { !lists.contains($0) }
    if !lists.isEmpty { MusicWindow.current?.readPlaylists(lists) }
    guard !rest.isEmpty else { return }
    let known = Library.shared.find(rest)
    if known.count == rest.count { return Playback.shared.play(known, at: 0, shuffled: false) }
    app.loop.inBackground({ rest.compactMap { path in (try? MediaFile(path)).map { Song(path: path, duration: $0.duration, tags: $0.tags) } } }) { songs in
        Playback.shared.play(songs.map { Library.shared[$0.path] ?? $0 }, at: 0, shuffled: false)
    }
}
Library.shared.start()
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
AppService.start("org.larkspur.Music", files.isEmpty ? .activate : .open(files)) { request, token in
    MusicWindow.show(token: token)
    if case .open(let files) = request { loaded { play(files) } }
}
app.run()
