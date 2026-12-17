import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (MusicWindow) -> Void) -> () -> Void { { MusicWindow.show(); action(MusicWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let w = MusicWindow.current, some = w?.selected ?? [], known = some.filter { Library.shared[$0.path] != nil }
            return [
                MenuItem(tr("New Playlist…"), shortcut: Shortcut("n"), action: with { $0.newPlaylist([]) }),
                MenuItem(tr("New Playlist from Selection…"), shortcut: Shortcut("n", [.command, .shift]), isEnabled: !known.isEmpty, action: with { $0.newPlaylist(known.map(\.path)) }),
                MenuItem(tr("New Smart Playlist…"), shortcut: Shortcut("n", [.command, .option]), action: with { $0.newSmartPlaylist() }),
                MenuItem(tr("New Playlist Folder"), action: with { $0.newFolder() }),
                MenuItem(tr("Edit Smart Playlist…"), isEnabled: w?.smartInView != nil) { if let w, let id = w.smartInView { w.editSmart(id) } }, .separator,
                MenuItem(tr("Add to Library…"), shortcut: Shortcut("o"), action: with { $0.askToAdd() }),
                MenuItem(tr("Import Playlist…"), action: with { $0.importPlaylist() }),
                MenuItem(tr("Export Playlist…"), isEnabled: w?.playlistInView != nil) { if let w, let id = w.playlistInView { w.exportPlaylist(id) } }, .separator,
                MenuItem(tr("Edit Names…"), shortcut: Shortcut("i"), isEnabled: !known.isEmpty) { if let w { EditSheet.show(known, w) } },
                MenuItem(tr("Show in Home"), shortcut: Shortcut("r", [.command, .shift]), isEnabled: !some.isEmpty) { FilesApp.show(some.map(\.path)) },
                MenuItem(tr("Look for New Music"), shortcut: Shortcut("r"), isEnabled: !Library.shared.isScanning) { Library.shared.look() }, .separator,
                MenuItem(tr("Export Song List as PDF…"), isEnabled: w != nil) { if let w { PrintDialog.saveAsPDF(w.printPages, on: w.window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: w != nil) { if let w { PrintDialog.show(w.printPages, on: w.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = MusicWindow.current
            func go(_ p: Place, _ key: Character) -> MenuItem { MenuItem(p.title, shortcut: Shortcut(key), state: w?.place == p ? .on : .off, action: with { $0.show(p) }) }
            return [
                go(.recent, "1"), go(.artists, "2"), go(.albums, "3"), go(.songs, "4"), go(.genres, "5"), go(.loved, "6"), .separator,
                MenuItem(tr("Sort Albums By"), submenu: Menu([("title", tr("Title")), ("artist", tr("Artist")), ("year", tr("Year")), ("added", tr("Date Added"))].map { key, title in
                    MenuItem(title, state: MusicSettings.now.albumSort == key ? .on : .off, action: with { $0.sortAlbums(by: key) })
                })), .separator,
                MenuItem(tr("Back"), shortcut: Shortcut("["), isEnabled: w?.album != nil) { w?.goBack() },
                MenuItem(tr("Go to What Plays"), shortcut: Shortcut("l"), isEnabled: Playback.shared.song != nil, action: with { $0.revealPlaying() }),
                MenuItem(tr("Playing Next"), shortcut: Shortcut("u", [.command, .option]), action: with { $0.showQueue() }),
                MenuItem(tr("Lyrics"), shortcut: Shortcut("l", [.command, .option]), action: with { $0.showLyrics() }), .separator,
                MenuItem(tr("Larger Covers"), shortcut: Shortcut("+"), action: with { $0.tile *= 1.2 }), MenuItem(tr("Smaller Covers"), shortcut: Shortcut("-"), action: with { $0.tile /= 1.2 }), .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(MusicSettings.now.showsSidebar ? tr("Hide Sidebar") : tr("Show Sidebar"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillControls() -> [MenuItem] {
            let p = Playback.shared, r = p.queue.repeats
            func again(_ title: String, _ to: Queue.Repeat) -> MenuItem { MenuItem(title, state: r == to ? .on : .off) { p.setRepeat(to) } }
            return [
                MenuItem(p.isPlaying ? tr("Pause") : tr("Play"), shortcut: Shortcut("p", [.command, .option])) { p.toggle() },
                MenuItem(tr("Stop"), shortcut: Shortcut("."), isEnabled: p.song != nil) { p.stop() },
                MenuItem(tr("Next"), shortcut: Shortcut(.right), isEnabled: p.queue.next(byItself: false) != nil) { p.next() },
                MenuItem(tr("Previous"), shortcut: Shortcut(.left), isEnabled: p.song != nil) { p.back() }, .separator,
                MenuItem(tr("Shuffle"), state: MusicSettings.now.shuffles ? .on : .off) { p.setShuffle(!MusicSettings.now.shuffles) },
                MenuItem(tr("Repeat"), submenu: Menu([again(tr("Off"), .off), again(tr("All"), .all), again(tr("One"), .one)])), .separator,
                MenuItem(tr("Volume Up"), shortcut: Shortcut(.up)) { MusicWindow.setVolume(MusicSettings.now.volume + 0.1) },
                MenuItem(tr("Volume Down"), shortcut: Shortcut(.down)) { MusicWindow.setVolume(MusicSettings.now.volume - 0.1) },
            ]
        }
        func fillWindow() -> [MenuItem] {
            [MenuItem(tr("Music"), shortcut: Shortcut("0")) { MusicWindow.show() },
             MenuItem(tr("MiniPlayer"), shortcut: Shortcut("m", [.command, .option])) { MiniPlayer.toggle() },
             MenuItem(tr("Equalizer"), shortcut: Shortcut("e", [.command, .option])) { EqualizerWindow.toggle() }]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), controls = MenuItem(tr("Controls"), submenu: Menu(fillControls())), window = MenuItem.window(fillWindow())
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        controls.submenu!.willOpen = { $0.items = fillControls() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView(); controls.submenu!.items = fillControls() }
        return Menu([file, .edit([]), view, controls, window])
    }
    static var refresh: () -> Void = {}
}
