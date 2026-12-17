import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (PhotoWindow) -> Void) -> () -> Void { { PhotoWindow.show(); action(PhotoWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let w = PhotoWindow.current, some = w?.selected ?? [], isEditing = w?.editor != nil
            return [
                MenuItem(tr("New Album…"), shortcut: Shortcut("n"), isEnabled: !isEditing, action: with { $0.newAlbum([]) }),
                MenuItem(tr("New Album from Selection…"), shortcut: Shortcut("n", [.command, .shift]), isEnabled: !some.isEmpty && !isEditing && w?.place.isTrash != true, action: with { $0.newAlbum(some.map(\.path)) }),
                MenuItem(tr("New Smart Album…"), shortcut: Shortcut("n", [.command, .option]), isEnabled: !isEditing, action: with { $0.newSmartAlbum() }), .separator,
                MenuItem(tr("Import…"), shortcut: Shortcut("i", [.command, .shift]), isEnabled: !isEditing, action: with { $0.askToAdd() }),
                MenuItem(tr("Import a Folder or Camera…"), isEnabled: !isEditing, action: with { $0.askToAddFolder() }),
                MenuItem(tr("Export…"), shortcut: Shortcut("e", [.command, .shift]), isEnabled: !some.isEmpty) { w?.export(some) }, .separator,
                MenuItem(tr("Show in Home"), shortcut: Shortcut("r", [.command, .shift]), isEnabled: !some.isEmpty) { FilesApp.show(some.map(\.path)) },
                MenuItem(tr("Look for New Photos"), isEnabled: !Library.shared.isScanning) { Library.shared.look() }, .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: some.contains { !$0.isFilm }) { if let w, let pages = w.printPages(some) { PrintDialog.saveAsPDF(pages, on: w.window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: some.contains { !$0.isFilm }) { if let w, let pages = w.printPages(some) { PrintDialog.show(pages, on: w.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = PhotoWindow.current, isGrid = w.map { !$0.isViewing && $0.editor == nil } ?? false, isViewing = w?.isViewing ?? false && w?.editor == nil
            func go(_ p: Place, _ key: Character?) -> MenuItem { MenuItem(p.title, shortcut: key.map { Shortcut($0) }, state: w?.place == p ? .on : .off, action: with { $0.show(p) }) }
            let only = ShowOnly(rawValue: PhotoSettings.now.only) ?? .all
            func by(_ g: Grouping, _ title: String) -> MenuItem { MenuItem(title, isEnabled: isGrid && w?.place == .all, state: PhotoSettings.now.grouping == g ? .on : .off) { w?.setGrouping(g) } }
            return [
                go(.all, "1"), go(.loved, "2"), go(.recent, "3"), go(.map, "4"), go(.films, "5"), go(.screenshots, "6"), go(.imports, nil), go(.duplicates, nil), go(.deleted, nil), .separator,
                by(.years, tr("Years")), by(.months, tr("Months")), by(.days, tr("All Photos")), .separator,
                MenuItem(only == .all ? tr("Show Only") : tr("Show Only: \(only.title)"), submenu: Menu(isGrid && w?.place.isTrash != true && w?.place != .map ? w?.showOnlyItems() ?? [] : [])),
                MenuItem(tr("Square Grid"), isEnabled: isGrid, state: PhotoSettings.now.squares ? .on : .off, action: with { $0.toggleSquares() }),
                MenuItem(PhotoSettings.now.showsHidden ? tr("Hide the Album Hidden") : tr("Show the Album Hidden"), action: with { $0.toggleHidden() }), .separator,
                MenuItem(tr("Back"), shortcut: Shortcut("["), isEnabled: !isGrid) { w?.goBack() },
                MenuItem(tr("Zoom In"), shortcut: Shortcut("+"), isEnabled: isGrid || isViewing) { w?.zoom(in: true) }, MenuItem(tr("Zoom Out"), shortcut: Shortcut("-"), isEnabled: isGrid || isViewing) { w?.zoom(in: false) },
                MenuItem(tr("Actual Size"), shortcut: Shortcut("0"), isEnabled: isViewing) { w?.viewer.actualSize() }, MenuItem(tr("Fit to Window"), shortcut: Shortcut("9"), isEnabled: isViewing) { w?.viewer.zoom(to: 1) }, .separator,
                MenuItem(tr("Slideshow"), shortcut: Shortcut("f", [.command, .shift]), isEnabled: w?.editor == nil && !(w?.photos.isEmpty ?? true)) { w?.startSlides() },
                MenuItem(tr("Find"), shortcut: Shortcut("f"), isEnabled: isGrid, action: with { $0.editSearch() }),
                MenuItem(PhotoSettings.now.showsSidebar ? tr("Hide Sidebar") : tr("Show Sidebar"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillPhoto() -> [MenuItem] {
            let w = PhotoWindow.current, some = w?.selected ?? [], has = some.contains { !$0.isFilm }, isEditing = w?.editor != nil, library = Library.shared
            let isLoved = !some.isEmpty && some.allSatisfy { library.isLoved($0.path) }, isHidden = !some.isEmpty && some.allSatisfy { library.isHidden($0.path) }
            if w?.place.isTrash == true {
                return [MenuItem(tr("Info"), shortcut: Shortcut("i"), isEnabled: some.count == 1) { w?.showInfo() }, .separator,
                        MenuItem(tr("Recover"), isEnabled: !some.isEmpty) { w?.recover(some) }, MenuItem(tr("Delete Immediately…"), shortcut: Shortcut(.deleteBackward), isEnabled: !some.isEmpty) { w?.deleteForever(some) }]
            }
            return [
                MenuItem(tr("Info"), shortcut: Shortcut("i"), isEnabled: some.count == 1 && !isEditing) { w?.showInfo() },
                MenuItem(isLoved ? tr("Remove from Favorites") : tr("Add to Favorites"), shortcut: Shortcut("."), isEnabled: !some.isEmpty && !isEditing) { w?.love() },
                MenuItem(isHidden ? tr("Unhide") : some.count > 1 ? tr("Hide \(count(some))") : tr("Hide Photo"), shortcut: Shortcut("l"), isEnabled: !some.isEmpty && !isEditing) { w?.hide() },
                MenuItem(tr("Duplicate"), shortcut: Shortcut("d"), isEnabled: !some.isEmpty && !isEditing) { w?.duplicate() },
                MenuItem(tr("Adjust Date and Time…"), isEnabled: !some.isEmpty && !isEditing) { w?.adjustTime() }, .separator,
                MenuItem(tr("Edit"), shortcut: Shortcut("e"), isEnabled: some.count == 1 && has && !isEditing) { w?.beginEditing() },
                MenuItem(tr("Improve by Itself"), shortcut: Shortcut("e", [.command, .option]), isEnabled: has) { w?.improve() },
                MenuItem(tr("Rotate Left"), shortcut: Shortcut("r"), isEnabled: has) { w?.rotate(.left) }, MenuItem(tr("Rotate Right"), shortcut: Shortcut("r", [.command, .option]), isEnabled: has) { w?.rotate(.right) },
                MenuItem(tr("Flip"), isEnabled: has) { w?.rotate(.mirrored) }, .separator,
                MenuItem(tr("Copy Corrections"), shortcut: Shortcut("c", [.command, .shift]), isEnabled: some.count == 1 && has) { w?.copyLook() },
                MenuItem(tr("Paste Corrections"), shortcut: Shortcut("v", [.command, .shift]), isEnabled: has && PhotoWindow.copied != nil) { w?.pasteLook() },
                MenuItem(tr("Back to the Original…"), isEnabled: !isEditing && some.contains { library.mine.edits[$0.path] != nil }) { w?.revert() }, .separator,
                MenuItem(tr("Use as Wallpaper"), isEnabled: some.count == 1 && has && !isEditing) { w?.useAsWallpaper() },
                MenuItem(tr("Move to Trash…"), shortcut: Shortcut(.deleteBackward), isEnabled: !some.isEmpty && !isEditing) { w?.trash(some) },
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), photo = MenuItem(tr("Image"), submenu: Menu(fillPhoto()))
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        photo.submenu!.willOpen = { $0.items = fillPhoto() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView(); photo.submenu!.items = fillPhoto() }
        return Menu([file, .edit([]), view, photo, .window([MenuItem(tr("Photos")) { PhotoWindow.show() }])])
    }
    static var refresh: () -> Void = {}
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if window == nil {
            let w = Window(title: tr("Photos Settings"), size: Size(480, 260), minimumSize: Size(480, 260), kind: .settings)
            w.onClose = { window = nil }
            window = w
            fill()
        }
        window!.activate()
    }
    private static func fill() {
        guard let window else { return }
        let times = [3.0, 4, 6, 10, 20], home = NSHomeDirectory(), now = PhotoSettings.now.slideSeconds
        let slides = PopUpButton(times.map { tr("\(Int($0)) seconds", one: "\(Int($0)) second", count: Int($0)) }, selected: times.firstIndex(of: now) ?? 1) { i in PhotoSettings.change { $0.slideSeconds = times[i] } }
        func short(_ path: String) -> String { path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path }
        let rows = Library.folders.enumerated().map { i, path -> Row in
            i == 0 ? Row(short(path), note: tr("New photos are copied here.")) : Row(short(path), Button(tr("Remove")) { PhotoSettings.change { $0.folders.removeAll { $0 == path } }; Library.shared.look(); fill() })
        }
        let add = Button(tr("Add Folder…")) {
            FileDialog.openFolder(tr("Add Folder"), on: window) { path in
                // A folder in another one is there already.
                guard !Library.folders.contains(where: { path == $0 || path.hasPrefix($0 + "/") }), path != "/", path != home else { return }
                PhotoSettings.change { $0.folders.append(path) }; Library.shared.look(); fill()
            }
        }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Card([Row(tr("Slideshow"), note: tr("How long each photo is shown."), slides)]), Heading(tr("Photo Folders")), Card(rows), Stack(.horizontal, [Spacer(), add])])
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(stack))
        window.resizeContent(to: Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up)))
    }
}
