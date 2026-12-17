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
                + [MenuItem(tr("Clear Menu"), isEnabled: !files.isEmpty) { PlayerSettings.change { ($0.recent, $0.places) = ([], []) } }]
        }
        let file = MenuItem.file([
            item(tr("Open…"), Shortcut("o"), if: always) { PlayerWindow.askToOpen() },
            item(tr("Open Address…"), Shortcut("l"), if: always) { PlayerWindow.askForAddress() },
            MenuItem(tr("Open Recent"), submenu: recent), .separator,
            item(tr("Trim…"), Shortcut("t"), if: { window?.canTrim == true }) { window?.beginTrimming() },
            changing(tr("Export As"), { $0.exportItems() }, none: tr("Nothing to Export")),
            item(tr("Save…"), Shortcut("s"), if: { window?.isEdited == true && window?.canTrim == true }) { window?.save() },
            MenuItem(tr("Share"), submenu: { let m = Menu(); m.willOpen = { $0.items = window.map { $0.share().items } ?? [] }; return m }()),
            item(tr("Show in Home"), if: isFile) { if let window { FilesApp.show([window.file.path]) } },
            item(tr("Show Info"), Shortcut("i")) { if let window { InfoWindow.show(window) } },
        ])
        let view = MenuItem.view([
            item(tr("Half Size"), Shortcut("0"), if: isFilm) { window?.resize(0.5) },
            item(tr("Actual Size"), Shortcut("1"), if: isFilm) { window?.resize(1) },
            item(tr("Double Size"), Shortcut("2"), if: isFilm) { window?.resize(2) }, .separator,
            item(tr("Fill the Window"), Shortcut("3"), if: isFilm, on: { window?.stage?.film.fillsView == true }) { window?.stage?.film.fillsView.toggle() }, .separator,
            changing(tr("Subtitles"), { $0.isFilm ? $0.textItems() : [] }, none: tr("No Film")),
        ])
        let playback = MenuItem(tr("Playback"), submenu: Menu([
            item(tr("Play"), Shortcut("p", option), named: { window?.player.isPlaying == true ? tr("Pause") : tr("Play") }) { window?.toggle() },
            item(tr("Repeat"), Shortcut("r", option), on: { window?.loops == true }) { window?.loops.toggle() }, .separator,
            item(tr("Back 10 Seconds"), Shortcut(.left, option)) { window?.skip(-10) },
            item(tr("Forward 10 Seconds"), Shortcut(.right, option)) { window?.skip(10) },
            item(tr("Go to Beginning"), Shortcut(.up, option)) { window?.seek(0) }, .separator,
            item(tr("Previous Frame"), if: { isFilm() && window?.player.isPlaying == false }) { window?.step(false) },
            item(tr("Next Frame"), if: { isFilm() && window?.player.isPlaying == false }) { window?.step(true) }, .separator,
            changing(tr("Speed"), { $0.rateItems() }, none: tr("Nothing Open")),
            changing(tr("Sound Track"), { $0.soundItems() }, none: tr("No Sound")),
            changing(tr("Chapters"), { $0.chapterItems() }, none: tr("No Chapters")), .separator,
            item(tr("Volume Up"), Shortcut(.up)) { window?.setVolume(min(1, PlayerSettings.now.volume + 0.1)) },
            item(tr("Volume Down"), Shortcut(.down)) { window?.setVolume(max(0, PlayerSettings.now.volume - 0.1)) },
            item(tr("Mute"), Shortcut(.down, option)) { window?.toggleMute() },
        ]))
        let edit = MenuItem.edit([
            item(tr("Rotate Left"), Shortcut("l", shift), if: isFilm) { window?.rotate(right: false) },
            item(tr("Rotate Right"), Shortcut("r", shift), if: isFilm) { window?.rotate(right: true) },
            item(tr("Flip Horizontal"), Shortcut("h", [.command, .option, .shift]), if: isFilm) { window?.flip(across: true) },
            item(tr("Flip Vertical"), Shortcut("v", [.command, .option, .shift]), if: isFilm) { window?.flip(across: false) },
        ])
        return Menu([file, edit, view, playback, MenuItem.window([])])
    }
}
