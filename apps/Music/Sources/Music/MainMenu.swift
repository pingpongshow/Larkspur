import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (MusicWindow) -> Void) -> () -> Void { { MusicWindow.show(); action(MusicWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let w = MusicWindow.current, some = w?.selected ?? [], known = some.filter { Library.shared[$0.path] != nil }
            return [
                MenuItem("New Playlist…", shortcut: Shortcut("n"), action: with { $0.newPlaylist([]) }),
                MenuItem("New Playlist from Selection…", shortcut: Shortcut("n", [.command, .shift]), isEnabled: !known.isEmpty, action: with { $0.newPlaylist(known.map(\.path)) }), .separator,
                MenuItem("Add to Library…", shortcut: Shortcut("o"), action: with { $0.askToAdd() }),
                MenuItem("Import Playlist…", action: with { $0.importPlaylist() }),
                MenuItem("Export Playlist…", isEnabled: w?.playlistInView != nil) { if let w, let id = w.playlistInView { w.exportPlaylist(id) } }, .separator,
                MenuItem("Edit Names…", shortcut: Shortcut("i"), isEnabled: !known.isEmpty) { if let w { EditSheet.show(known, w) } },
                MenuItem("Show in Files", shortcut: Shortcut("r", [.command, .shift]), isEnabled: !some.isEmpty) { FilesApp.show(some.map(\.path)) },
                MenuItem("Look for New Music", shortcut: Shortcut("r"), isEnabled: !Library.shared.isScanning) { Library.shared.look() }, .separator,
                MenuItem("Export Song List as PDF…", isEnabled: w != nil) { if let w { PrintDialog.saveAsPDF(w.printPages, on: w.window) } },
                MenuItem("Print…", shortcut: Shortcut("p"), isEnabled: w != nil) { if let w { PrintDialog.show(w.printPages, on: w.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = MusicWindow.current
            func go(_ p: Place, _ key: Character) -> MenuItem { MenuItem(p.title, shortcut: Shortcut(key), state: w?.place == p ? .on : .off, action: with { $0.show(p) }) }
            return [
                go(.recent, "1"), go(.artists, "2"), go(.albums, "3"), go(.songs, "4"), go(.loved, "5"), .separator,
                MenuItem("Back", shortcut: Shortcut("["), isEnabled: w?.album != nil) { w?.goBack() },
                MenuItem("Go to What Plays", shortcut: Shortcut("l"), isEnabled: Playback.shared.song != nil, action: with { $0.revealPlaying() }),
                MenuItem("Playing Next", shortcut: Shortcut("u", [.command, .option]), action: with { $0.showQueue() }), .separator,
                MenuItem("Larger Covers", shortcut: Shortcut("+"), action: with { $0.tile *= 1.2 }), MenuItem("Smaller Covers", shortcut: Shortcut("-"), action: with { $0.tile /= 1.2 }), .separator,
                MenuItem("Find", shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(MusicSettings.now.showsSidebar ? "Hide Sidebar" : "Show Sidebar", shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillControls() -> [MenuItem] {
            let p = Playback.shared, r = p.queue.repeats
            func again(_ title: String, _ to: Queue.Repeat) -> MenuItem { MenuItem(title, state: r == to ? .on : .off) { p.setRepeat(to) } }
            return [
                MenuItem(p.isPlaying ? "Pause" : "Play", shortcut: Shortcut("p", [.command, .option])) { p.toggle() },
                MenuItem("Stop", shortcut: Shortcut("."), isEnabled: p.song != nil) { p.stop() },
                MenuItem("Next", shortcut: Shortcut(.right), isEnabled: p.queue.next(byItself: false) != nil) { p.next() },
                MenuItem("Previous", shortcut: Shortcut(.left), isEnabled: p.song != nil) { p.back() }, .separator,
                MenuItem("Shuffle", state: MusicSettings.now.shuffles ? .on : .off) { p.setShuffle(!MusicSettings.now.shuffles) },
                MenuItem("Repeat", submenu: Menu([again("Off", .off), again("All", .all), again("One", .one)])), .separator,
                MenuItem("Volume Up", shortcut: Shortcut(.up)) { MusicWindow.setVolume(MusicSettings.now.volume + 0.1) },
                MenuItem("Volume Down", shortcut: Shortcut(.down)) { MusicWindow.setVolume(MusicSettings.now.volume - 0.1) },
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), controls = MenuItem("Controls", submenu: Menu(fillControls()))
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        controls.submenu!.willOpen = { $0.items = fillControls() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView(); controls.submenu!.items = fillControls() }
        return Menu([file, .edit([]), view, controls, .window([MenuItem("Music", shortcut: Shortcut("0")) { MusicWindow.show() }])])
    }
    static var refresh: () -> Void = {}
}
