import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

enum MainMenu {
    private static var window: PlayerWindow? { PlayerWindow.front }
    private static let shift: Modifiers = [.command, .shift], option: Modifiers = [.command, .option]
    private static func item(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { window != nil }, on: (() -> Bool)? = nil, named: (() -> String)? = nil, _ action: @escaping () -> Void) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut, action: action)
        item.update = { $0.isEnabled = enabled(); if let on { $0.state = on() ? .on : .off }; if let named { $0.title = named() } }
        return item
    }
    private static func changing(_ title: String, _ items: @escaping (PlayerWindow) -> [MenuItem], none: String) -> MenuItem {
        let menu = Menu()
        menu.willOpen = { let found = window.map(items) ?? []; $0.items = found.isEmpty ? [MenuItem(none, isEnabled: false) {}] : found }
        return MenuItem(title, submenu: menu)
    }

    static func make() -> Menu {
        let isFilm = { window?.isFilm == true }, always = { true }, isFile = { window.map { PlayerWindow.address($0.file.path) == nil } ?? false }
        let recent = Menu()
        recent.willOpen = {
            let files = PlayerSettings.now.recent.filter { PlayerWindow.address($0) != nil || FileManager.default.fileExists(atPath: $0) }
            $0.items = files.map { path in MenuItem((path as NSString).lastPathComponent) { PlayerWindow.open([path]) } } + (files.isEmpty ? [] : [.separator])
                + [MenuItem("Clear Menu", isEnabled: !files.isEmpty) { PlayerSettings.change { ($0.recent, $0.places) = ([], []) } }]
        }
        let file = MenuItem.file([
            item("Open…", Shortcut("o"), if: always) { PlayerWindow.askToOpen() },
            item("Open Address…", Shortcut("l"), if: always) { PlayerWindow.askForAddress() },
            MenuItem("Open Recent", submenu: recent), .separator,
            item("Trim…", Shortcut("t"), if: { window?.canTrim == true }) { window?.beginTrimming() },
            changing("Export As", { $0.exportItems() }, none: "Nothing to Export"),
            item("Show in Files", Shortcut("r", shift), if: isFile) { if let window { FilesApp.show([window.file.path]) } },
            item("Show Info", Shortcut("i")) { if let window { InfoWindow.show(window) } },
        ])
        let view = MenuItem.view([
            item("Half Size", Shortcut("0"), if: isFilm) { window?.resize(0.5) },
            item("Actual Size", Shortcut("1"), if: isFilm) { window?.resize(1) },
            item("Double Size", Shortcut("2"), if: isFilm) { window?.resize(2) }, .separator,
            item("Fill the Window", Shortcut("3"), if: isFilm, on: { window?.stage?.film.fillsView == true }) { window?.stage?.film.fillsView.toggle() }, .separator,
            changing("Subtitles", { $0.isFilm ? $0.textItems() : [] }, none: "No Film"),
        ])
        let playback = MenuItem("Playback", submenu: Menu([
            item("Play", Shortcut("p", option), named: { window?.player.isPlaying == true ? "Pause" : "Play" }) { window?.toggle() },
            item("Repeat", Shortcut("r", option), on: { window?.loops == true }) { window?.loops.toggle() }, .separator,
            item("Back 10 Seconds", Shortcut(.left, option)) { window?.skip(-10) },
            item("Forward 10 Seconds", Shortcut(.right, option)) { window?.skip(10) },
            item("Go to Beginning", Shortcut(.up, option)) { window?.seek(0) }, .separator,
            item("Previous Frame", if: { isFilm() && window?.player.isPlaying == false }) { window?.step(false) },
            item("Next Frame", if: { isFilm() && window?.player.isPlaying == false }) { window?.step(true) }, .separator,
            changing("Speed", { $0.rateItems() }, none: "Nothing Open"),
            changing("Sound Track", { $0.soundItems() }, none: "No Sound"),
            changing("Chapters", { $0.chapterItems() }, none: "No Chapters"), .separator,
            item("Volume Up", Shortcut(.up)) { window?.setVolume(min(1, PlayerSettings.now.volume + 0.1)) },
            item("Volume Down", Shortcut(.down)) { window?.setVolume(max(0, PlayerSettings.now.volume - 0.1)) },
            item("Mute", Shortcut(.down, option)) { window?.toggleMute() },
        ]))
        return Menu([file, MenuItem.edit([]), view, playback, MenuItem.window([])])
    }
}
