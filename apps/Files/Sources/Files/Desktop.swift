import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The files of the folder “Desktop” and the disks, right on the wallpaper of
/// each screen.
final class Desktop: FilesPane {
    private(set) static var shared: Desktop?
    /// The desktop, if commands are for it and not for a window.
    static var inUse: Desktop? { shared.flatMap { desktop in desktop.floors.contains { $0.floor === Application.shared.commandBase } ? desktop : nil } }
    static func start() { if shared == nil { shared = Desktop() } }

    private struct Floor { let screen: Screen, floor: ScreenFloor, icons: DesktopIcons }
    private var floors: [Floor] = []
    private let path: String
    private var listing: FolderListing
    private var store: SettingsStore<DesktopSettings> { DesktopSettings.store }
    var settings: DesktopSettings { store.settings }

    /// The screen whose files were used last.
    private weak var current: DesktopIcons?
    /// To select or rename once the files are there.
    private var wanted: Set<String> = [], renamesWanted = false
    /// Where new files are expected, until then.
    private var landing: (point: Point, screen: String?, until: Double)?
    /// What was there last time.
    private var known: Set<String>?
    /// The piles that are open, by path, and the files of each.
    private var opened: Set<String> = [], stacks: [String: [FileEntry]] = [:]

    var place: Place { .folder(path) }
    var folder: String? { path }
    var activeView: ItemsView? { current ?? floors.first?.icons }
    var dialogWindow: Window? { nil }
    var isChoosing: Bool { false }
    var choosesSeveral: Bool { true }
    func canChoose(_ file: FileEntry) -> Bool { true }
    func pathTyped(_ start: String) -> Bool { false }
    func sideKey(forward: Bool, in view: ItemsView) -> Bool { false }

    private init() {
        path = UserFolder.desktop.path ?? Place.home + "/Desktop"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        listing = FolderListing(path, showsHidden: FilesSettings.now.showsHidden)
        listing.onChange = { [unowned self] in update() }
        store.onChange = { [unowned self] in settingsChanged() }
        DockSettings.store.onChange = { [unowned self] in for floor in floors { floor.icons.roomChanged() }; update() }
        Application.shared.onScreensChange = { [unowned self] in
            // It says what it is called a moment later.
            Application.shared.loop.schedule(after: 0.1) { [weak self] in self?.screensChanged() }
        }
        screensChanged()
    }
    private func screensChanged() {
        let screens = Application.shared.screens
        for floor in floors where !screens.contains(where: { $0 === floor.screen }) { floor.floor.close() }
        floors = screens.compactMap { screen in
            if let old = floors.first(where: { $0.screen === screen }) { return old }
            let icons = DesktopIcons()
            (icons.owner, icons.folder) = (self, path)
            icons.accessibilityLabel = tr("Desktop")
            icons.onResize = { [weak self] in self?.update() }
            guard let floor = ScreenFloor(tr("Desktop"), on: screen, content: icons) else { return nil }
            floor.focus(icons)
            return Floor(screen: screen, floor: floor, icons: icons)
        }
        update()
    }
    private func settingsChanged() {
        for floor in floors { floor.icons.iconSize = settings.iconSize }
        update(animated: true)
    }
    func filesSettingsChanged() { listing.showsHidden = FilesSettings.now.showsHidden }
    func redraw() { for floor in floors { floor.icons.redrawFiles() } }

    // MARK: What lies where

    private static func key(_ file: FileEntry) -> String { file.isDisk || file.isServer ? "/" + file.name : file.name }
    private var disks: [FileEntry] {
        guard settings.showsDisks else { return [] }
        return Disks.shared.all.compactMap { disk in
            guard let mount = disk.mount, var file = FileEntry(mount) else { return nil }
            (file.name, file.isDisk, file.isServer, file.isFolder, file.isHidden) = (disk.name, true, disk.isRemote, true, false)
            return file
        }
    }
    /// Nil for the first screen, also where that has another name one day.
    private func name(of floor: Floor) -> String? { floor.screen === floors.first?.screen ? nil : floor.screen.name }

    func update(animated: Bool = false) {
        guard !floors.isEmpty, listing.isLoaded else { return }
        let files = settings.showsFiles ? listing.files : [], all = disks + files
        if settings.usesStacks {
            // Piles first, each followed by its files while it is open, then the others.
            let (piles, alone) = DesktopStacks.gather(files, by: settings.stacksBy)
            stacks = Dictionary(piles.map { ($0.entry.path, $0.files) }) { a, _ in a }
            opened.formIntersection(stacks.keys)
            var shown = disks
            for pile in piles { shown.append(pile.entry); if opened.contains(pile.entry.path) { shown += pile.files } }
            shown += alone
            // Files that come meanwhile are not new once the piles are gone.
            (known, landing) = (Set(all.map(Self.key)), nil)
            for (i, floor) in floors.enumerated() {
                let grid = floor.icons.grid
                (floor.icons.stacks, floor.icons.opened) = i == 0 ? (stacks, opened) : ([:], [])
                floor.icons.show(i == 0 ? shown.enumerated().map { ($1, grid.point($0)) } : [], animated: animated)
            }
        } else if let sorting = settings.sorting {
            let order = FileOrder(sorting, ascending: ![.modified, .created, .size].contains(sorting))
            let sorted = disks + order.sorted(files)
            for (i, floor) in floors.enumerated() {
                let grid = floor.icons.grid
                (floor.icons.stacks, floor.icons.opened) = ([:], [])
                floor.icons.show(i == 0 ? sorted.enumerated().map { ($1, grid.point($0)) } : [], animated: animated)
            }
        } else {
            for floor in floors { (floor.icons.stacks, floor.icons.opened) = ([:], []) }
            if let landing, landing.until < EventLoop.now { self.landing = nil }
            var new: [String: DesktopSettings.Spot] = [:]
            let names = Set(floors.compactMap { name(of: $0) }), keys = Set(all.map(Self.key)), came = known.map { keys.subtracting($0) } ?? []
            known = keys
            var spots = settings.spots
            // A new file may have the name of one that was there long ago. It
            // only goes where that was if nothing else is wanted.
            for key in came where landing != nil { spots[key] = nil }
            for floor in floors {
                let screen = name(of: floor), grid = floor.icons.grid
                guard grid.area.width > 0 else { continue }
                // One whose screen is gone is on the first one meanwhile.
                let here = all.filter { file in
                    let spot = spots[Self.key(file)], lost = landing.map { $0.screen } ?? nil
                    return (spot.map { $0.screen.flatMap { names.contains($0) ? $0 : nil } } ?? lost) == screen
                }
                let old = here.filter { !came.contains(Self.key($0)) }.compactMap { spots[Self.key($0)].map(grid.point) }
                for file in here where came.contains(Self.key(file)) { if let spot = spots[Self.key(file)], grid.covers(grid.point(spot), old) { spots[Self.key(file)] = nil } }
                let points = grid.arrange(here.map(Self.key), spots, near: landing.flatMap { $0.screen == screen ? $0.point : nil })
                for file in here where spots[Self.key(file)] == nil { new[Self.key(file)] = grid.spot(points[Self.key(file)]!, screen: screen) }
                floor.icons.show(here.map { ($0, points[Self.key($0)]!) }, animated: animated)
            }
            if !new.isEmpty { let names = Set(all.map(Self.key)); store.change { $0.keep(new, among: names) } }
        }
        selectWanted()
        QuickPreview.update(self)
    }

    /// The icons were dropped somewhere else on the desktop.
    func move(_ files: [String: Point], in icons: DesktopIcons) {
        guard settings.sorting == nil, !settings.usesStacks, let floor = floors.first(where: { $0.icons === icons }) else { return }
        let grid = icons.grid, screen = name(of: floor)
        var taken = icons.points.filter { files[$0.key] == nil }.map(\.value)
        var new: [String: DesktopSettings.Spot] = [:]
        // Those in front first, so that they keep their order where it is tight.
        for (path, point) in files.sorted(by: { ($0.value.y, $0.value.x) < ($1.value.y, $1.value.x) }) {
            let place = settings.snaps ? grid.free(near: point, taken: taken) : grid.clamp(point)
            taken.append(place)
            new[key(of: path)] = grid.spot(place, screen: screen)
        }
        let names = Set(floors.flatMap { $0.icons.items.map { Self.key($0.file) } })
        store.change { $0.keep(new, among: names) }
    }
    private func key(of path: String) -> String {
        floors.lazy.flatMap(\.icons.items).first { $0.file.path == path }.map { Self.key($0.file) } ?? (path as NSString).lastPathComponent
    }
    /// Puts all icons in line, in the order in which they are or in another one.
    func cleanUp(by key: FileOrder.Key? = nil) {
        var new: [String: DesktopSettings.Spot] = [:]
        for floor in floors {
            let grid = floor.icons.grid, screen = name(of: floor), items = floor.icons.items.map(\.file)
            var taken: [Point] = []
            if let key {
                let order = FileOrder(key, ascending: ![.modified, .created, .size].contains(key))
                for (i, file) in (items.filter { $0.isDisk || $0.isServer } + order.sorted(items.filter { !$0.isDisk && !$0.isServer })).enumerated() { new[Self.key(file)] = grid.spot(grid.point(i), screen: screen) }
            } else {
                for file in items {
                    let place = grid.free(near: floor.icons.points[file.path] ?? grid.point(0), taken: taken)
                    taken.append(place)
                    new[Self.key(file)] = grid.spot(place, screen: screen)
                }
            }
        }
        store.change { $0.keep(new, among: Set(new.keys)); $0.sorting = nil }
    }
    private func sort(by key: FileOrder.Key?) {
        // They stay where the order has put them.
        if settings.usesStacks { useStacks(false) }
        if key == nil, let old = settings.sorting { cleanUp(by: old) }
        store.change { $0.sorting = key }
    }

    /// What comes next lands here.
    func expect(at point: Point, in icons: DesktopIcons) {
        guard let floor = floors.first(where: { $0.icons === icons }) else { return }
        landing = (point, name(of: floor), EventLoop.now + 20)
    }
    func arrived(_ files: [String]) {
        let here = files.filter { ($0 as NSString).deletingLastPathComponent == path }
        guard !here.isEmpty else { return }
        wanted = Set(here)
        selectWanted()
    }
    private func selectWanted() {
        guard !wanted.isEmpty, let icons = floors.map(\.icons).first(where: { icons in wanted.contains { icons.index(of: $0) != nil } }) else { return }
        let found = wanted.filter { icons.index(of: $0) != nil }
        wanted.subtract(found)
        if wanted.isEmpty { landing = nil }
        icons.select(found)
        if renamesWanted { renamesWanted = false; icons.layout(); icons.focus(); icons.beginRenaming() }
    }

    // MARK: What the files ask for

    // MARK: Stacks

    /// A pile opens where it lies, and the others move aside.
    func toggle(_ stack: String) {
        guard stacks[stack] != nil else { return }
        if opened.remove(stack) == nil { opened.insert(stack) }
        update(animated: true)
    }
    func useStacks(_ isOn: Bool, by key: DesktopStacks.Key? = nil) {
        opened = []
        store.change { settings in
            settings.usesStacks = isOn
            if let key { settings.stacksBy = key }
            // The piles come in order, not where icons were put.
            if isOn { settings.sorting = nil }
        }
    }
    func stackItems() -> [MenuItem] {
        DesktopStacks.Key.allCases.map { key in
            MenuItem(key.title, state: settings.stacksBy == key ? .on : .off) { [self] in useStacks(true, by: key) }
        }
    }
    /// Opening a pile shows its files instead of opening them all.
    func open(_ files: [FileEntry], from view: ItemsView) {
        let chosen = view.selectedIndexes.map { view.items[$0].file }
        if !chosen.isEmpty, chosen.allSatisfy(\.isStack) { return chosen.forEach { toggle($0.path) } }
        open(files)
    }

    func selectionChanged(in view: ItemsView) {
        if !view.selection.isEmpty {
            current = view as? DesktopIcons
            for floor in floors where floor.icons !== view { floor.icons.select([], notify: false) }
        }
        QuickPreview.update(self)
    }
    func open(_ files: [FileEntry], with app: DesktopEntry?) {
        for folder in files where folder.isFolder && app == nil { Service.show(.folder(folder.path)) }
        openFiles(app == nil ? files.filter { !$0.isFolder } : files, with: app)
    }
    func show(_ files: [String]) {
        guard let first = files.first else { return }
        let folder = (first as NSString).deletingLastPathComponent
        Service.show(.folder(folder), selecting: Set(files.filter { ($0 as NSString).deletingLastPathComponent == folder }))
    }
    func goUp(from view: ItemsView) { show([path]) }
    func spring(into file: FileEntry, from view: ItemsView) { Service.show(.folder(file.path)) }
    func rename(_ file: FileEntry, to name: String) {
        // It keeps its place.
        if let spot = settings.spots[Self.key(file)], !file.isDisk { store.change { $0.spots[name] = spot } }
        Operations.shared.rename(file, to: name, on: nil)
    }
    func drop(_ files: [String], into folder: String, _ operation: Drop.Operation) {
        if operation != .none { Operations.shared.transfer(operation == .move ? .move : .copy, files, into: folder, on: nil) }
    }
    func newFolder(with files: [String]) {
        guard canChangeFolder else { return Sound.alert() }
        Operations.shared.newFolder(in: path, with: files, on: nil) { [weak self] path in
            guard let self else { return }
            (wanted, renamesWanted) = ([path], true)
            selectWanted()
        }
    }

    // MARK: Menus

    static let orders: [FileOrder.Key] = [.name, .kind, .modified, .created, .size, .tags]
    private static func title(_ key: FileOrder.Key) -> String { RowsView.Column(rawValue: key.rawValue)!.title }

    func sortItems() -> [MenuItem] {
        let now = settings.sorting, snaps = settings.snaps
        return [MenuItem(tr("None"), state: now == nil && !snaps ? .on : .off) { [self] in sort(by: nil); store.change { $0.snaps = false } },
                MenuItem(tr("Snap to Grid"), state: now == nil && snaps ? .on : .off) { [self] in sort(by: nil); cleanUp(); store.change { $0.snaps = true } }, .separator]
            + Self.orders.map { key in MenuItem(Self.title(key), state: now == key ? .on : .off) { [self] in sort(by: key) } }
    }
    func cleanUpItems() -> [MenuItem] { Self.orders.map { key in MenuItem(Self.title(key)) { [self] in cleanUp(by: key) } } }
    var canCleanUp: Bool { settings.sorting == nil && !settings.usesStacks }

    func menu(for files: [FileEntry], in view: ItemsView) -> Menu {
        if !files.isEmpty { return MainMenu.context(files, in: self) }
        return Menu([
            MenuItem(tr("New Folder"), isEnabled: canChangeFolder) { [self] in newFolder() },
            .separator, MenuItem(tr("Get Info")) { [path] in InfoWindow.show([path]) },
            MenuItem(tr("Paste"), isEnabled: Clipboard.shared.hasFiles && canChangeFolder) { [path] in Operations.shared.paste(into: path, on: nil) },
            MenuItem(tr("Change Wallpaper…"), symbol: .picture) { SettingsApp.open(.wallpaper) },
            .separator, MenuItem(tr("Use Stacks"), state: settings.usesStacks ? .on : .off) { [self] in useStacks(!settings.usesStacks) },
            MenuItem(tr("Group Stacks By"), submenu: Menu(stackItems())),
            MenuItem(tr("Sort By"), submenu: Menu(sortItems())),
            MenuItem(tr("Clean Up"), isEnabled: canCleanUp) { [self] in cleanUp() },
            MenuItem(tr("Clean Up By"), submenu: Menu(cleanUpItems())),
            MenuItem(tr("Show View Options")) { DesktopOptions.show() },
        ] + (TerminalApp.program == nil ? [] : [.separator, MenuItem(tr("New Terminal at Folder")) { [path] in TerminalApp.open(in: path) }]))
    }
}

/// The icons on one screen. They lie wherever they were put.
final class DesktopIcons: IconsView {
    private(set) var points: [String: Point] = [:]
    var onResize: () -> Void = {}
    /// The files of each pile, and the piles that are open.
    var stacks: [String: [FileEntry]] = [:] { didSet { tops = tops.filter { stacks[$0.key] != nil } } }
    var opened: Set<String> = [] { didSet { if opened != oldValue { redrawFiles() } } }
    /// Which file of a pile lies on top while one scrolls through it.
    private var tops: [String: Int] = [:], scrolled = 0.0
    private var pictures: [String: Image] = [:]
    private var stackPress: (path: String, at: Point)?
    /// Where the wallpaper was pressed, beside all files.
    private var wallpaperPress: Point?
    private var desktop: Desktop? { owner as? Desktop }

    // On a picture, letters are white with a shadow, whatever the appearance.
    override func nameColor(_ file: FileEntry) -> Color { Color(1, 1, 1, file.isHidden ? 0.7 : 1) }
    override var iconMark: Color { Color(0, 0, 0, 0.24) }
    override var nameMark: Color { Color(0, 0, 0, 0.42) }
    override var dotEdge: Color { Color(1, 1, 1) }
    override var framesDrops: Bool { false }
    override func drawName(on canvas: Canvas, isPlain: Bool, _ body: () -> Void) {
        guard isPlain else { return body() }
        // One keeps the letters sharp, the other sets them off from what is bright.
        canvas.shadowed(y: 0.5, blur: 0.6, Color(0, 0, 0, 0.75)) { canvas.shadowed(y: 1, blur: 3, Color(0, 0, 0, 0.55), body) }
    }

    // MARK: Stacks

    override func expand(_ file: FileEntry) -> [FileEntry] { file.isStack ? stacks[file.path] ?? [] : [file] }

    /// A few of its files, one on another, the newest on top.
    override func drawIcon(of view: ItemView, in r: Rect, on canvas: Canvas) {
        let file = view.item.file
        guard file.isStack else { return super.drawIcon(of: view, in: r, on: canvas) }
        let members = stacks[file.path] ?? []
        guard !members.isEmpty else { return }
        if opened.contains(file.path) { canvas.fill(r.insetBy(-3, -3), radius: r.width * 0.22, Color(1, 1, 1, 0.24)) }
        let top = min(tops[file.path] ?? 0, members.count - 1)
        let shown = [top] + members.indices.filter { $0 != top }.prefix(2)
        // Cards fanned a little, as a pile on a table, the top one straight.
        let side = (r.width * 0.78).rounded(), turns = [0.0, -7, 6], shifts = [0.0, -0.05, 0.06]
        for (depth, i) in shown.enumerated().reversed() {
            guard let image = picture(of: members[i], points: side) else { continue }
            let scale = min(side / Double(image.width), side / Double(image.height))
            let w = Double(image.width) * scale, h = Double(image.height) * scale
            let fit = Rect(r.x + (r.width - w) / 2 + r.width * shifts[depth], r.y + r.height - h - r.height * 0.06, w, h)
            canvas.rotated(turns[depth], around: Point(fit.x + w / 2, fit.y + h)) {
                canvas.shadowed(y: 1, blur: 3, Color(0, 0, 0, depth == 0 ? 0.35 : 0.25)) { canvas.draw(image, in: fit) }
            }
        }
    }
    private func picture(of file: FileEntry, points: Double) -> Image? {
        let pixels = max(16, Int((points * (base?.scale ?? 1)).rounded()))
        if let image = pictures[file.path], max(image.width, image.height) >= pixels { return image }
        let new = Icons.shared.image(file.subject, pixels: pixels) { [weak self] image in self?.pictures[file.path] = image; self?.redrawFiles() }
        if let new { pictures[file.path] = new }
        return new ?? pictures[file.path]
    }

    override func mouseDown(_ event: MouseEvent) {
        stackPress = nil
        wallpaperPress = index(at: event.location) == nil && event.modifiers.isEmpty ? event.location : nil
        if let i = index(at: event.location), items[i].file.isStack, event.modifiers.isDisjoint(with: [.command, .shift]) {
            // The second click of a double click would open all of them.
            if event.clickCount > 1 { return }
            stackPress = (items[i].file.path, event.location)
        }
        super.mouseDown(event)
    }
    override func mouseUp(_ event: MouseEvent) {
        super.mouseUp(event)
        if let press = stackPress, abs(event.location.x - press.at.x) + abs(event.location.y - press.at.y) < 5 { desktop?.toggle(press.path) }
        // A click, not the start of a frame around files, shows the desktop.
        if let press = wallpaperPress, abs(event.location.x - press.x) + abs(event.location.y - press.y) < 5, DesktopSettings.store.settings.clickShowsDesktop {
            Application.shared.desktopClicked()
        }
        (stackPress, wallpaperPress) = (nil, nil)
    }
    /// Scrolling over a closed pile goes through its files.
    override func scroll(_ event: ScrollEvent) -> Bool {
        guard let i = index(at: event.location), items[i].file.isStack, !opened.contains(items[i].file.path),
              let count = stacks[items[i].file.path]?.count, count > 1 else { return super.scroll(event) }
        let path = items[i].file.path
        scrolled += event.phase == .wheel ? event.delta.y * 16 : event.delta.y
        let steps = Int(scrolled / 16)
        guard steps != 0 else { return true }
        scrolled -= Double(steps) * 16
        tops[path] = (((tops[path] ?? 0) + steps) % count + count) % count
        if let view = view(i) { view.setNeedsDisplay() }
        return true
    }

    /// What is left beside the menu bar and the Dock.
    var grid: DesktopGrid {
        let dock = DockSettings.store.settings, space = dock.hides ? 0 : DockSettings.reserved(for: dock.size), edge = 6.0
        var r = Rect(edge, Self.menuBar + edge, bounds.width - 2 * edge, bounds.height - Self.menuBar - 2 * edge)
        switch dock.edge {
        case .bottom: r = Rect(r.x, r.y, r.width, r.height - space)
        case .left: r = Rect(r.x + space, r.y, r.width - space, r.height)
        case .right: r = Rect(r.x, r.y, r.width - space, r.height)
        }
        return DesktopGrid(area: r, cell: cell, isMirrored: Theme.isRightToLeft)
    }
    private static let menuBar = 24.0
    private var lastRoom: DesktopGrid?
    func roomChanged() { lastRoom = nil; setNeedsLayout() }
    override func layout() {
        super.layout()
        let now = grid
        guard now != lastRoom, bounds.width > 1 else { return }
        lastRoom = now
        // Not while the views are being placed.
        Application.shared.loop.schedule(after: 0) { [weak self] in self?.onResize() }
    }

    // MARK: Places

    private var from: [String: Point] = [:], progress = 1.0
    func show(_ files: [(file: FileEntry, point: Point)], animated: Bool) {
        // The keyboard goes through them as one reads them: column by column.
        let side = Theme.isRightToLeft ? 1.0 : -1.0
        let sorted = files.sorted { abs($0.point.x - $1.point.x) > cell.width / 2 ? ($0.point.x - $1.point.x) * side < 0 : $0.point.y < $1.point.y }
        let new = Dictionary(sorted.map { ($0.file.path, $0.point) }) { a, _ in a }
        if animated, !Theme.reducesMotion, new != points {
            from = Dictionary(uniqueKeysWithValues: points.keys.map { ($0, position($0)) })
            progress = 0
        } else if new != points { progress = 1 }
        points = new
        show(sorted.map { Item(file: $0.file) })
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func position(_ path: String) -> Point {
        guard let goal = points[path] else { return Point(0, 0) }
        guard progress < 1, let start = from[path] else { return goal }
        let t = 1 - pow(1 - progress, 3)
        return Point(start.x + (goal.x - start.x) * t, start.y + (goal.y - start.y) * t)
    }
    override func animate(by dt: Double) -> Bool {
        guard progress < 1 else { return false }
        progress = min(1, progress + dt / 0.35)
        setNeedsLayout()
        return progress < 1
    }

    override var contentHeight: Double { bounds.height }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? bounds.width, bounds.height) }
    override func rect(of index: Int) -> Rect {
        let p = position(items[index].file.path)
        return Rect(p.x.rounded(), p.y.rounded(), cell.width, cell.height - 4)
    }
    override func indexes(in r: Rect) -> Range<Int> { 0..<items.count }
    /// The nearest one in that direction, those straight ahead before others.
    override func neighbor(of index: Int, _ key: Key) -> Int? {
        let here = points[items[index].file.path] ?? Point(0, 0)
        func far(_ i: Int) -> Double? {
            let p = points[items[i].file.path] ?? Point(0, 0), dx = p.x - here.x, dy = p.y - here.y
            let (ahead, aside) = switch key { case .left: (-dx, dy); case .right: (dx, dy); case .up: (-dy, dx); default: (dy, dx) }
            return ahead > 4 && abs(aside) < ahead * 2.5 ? ahead + abs(aside) * 2 : nil
        }
        return items.indices.filter { $0 != index }.compactMap { i in far(i).map { (i, $0) } }.min { $0.1 < $1.1 }?.0
    }

    // MARK: Dropping

    /// Files of the desktop that stay there only change their places.
    private func isMove(_ drop: Drop) -> Bool {
        guard let files = drop.files, !files.isEmpty, !Application.shared.modifiers.contains(.option) else { return false }
        let own = ItemsView.dragged.flatMap { $0.view is DesktopIcons ? $0.rects : nil } // Disks, too, which are elsewhere.
        guard files.allSatisfy({ path in (path as NSString).deletingLastPathComponent == folder || own?[path] != nil }) else { return false }
        let target = index(at: drop.location).map { items[$0].file }
        return target.map { !$0.isFolder || files.contains($0.path) } ?? true
    }
    override func dropMoved(_ drop: Drop) -> Drop.Operation {
        guard isMove(drop) else { return super.dropMoved(drop) }
        dropExited()
        return desktop?.canCleanUp == true ? .move : .none
    }
    override func dropped(_ files: [String], _ drop: Drop) {
        let corner = Point(drop.location.x - cell.width / 2, drop.location.y - iconSize / 2)
        guard isMove(drop) else {
            if index(at: drop.location).map({ !items[$0].file.isFolder }) ?? true { desktop?.expect(at: corner, in: self) }
            return super.dropped(files, drop)
        }
        var new: [String: Point] = [:]
        for (i, file) in files.enumerated() {
            if let dragged = ItemsView.dragged, dragged.view is DesktopIcons, let r = dragged.rects[file] {
                new[file] = Point(r.x + drop.location.x - dragged.from.x, r.y + drop.location.y - dragged.from.y)
            } else { new[file] = Point(corner.x + Double(i) * 8, corner.y + Double(i) * 8) }
        }
        desktop?.move(new, in: self)
    }
    override func menu(for event: MouseEvent) -> Menu? {
        if index(at: event.location) == nil { desktop?.expect(at: Point(event.location.x - cell.width / 2, event.location.y - iconSize / 2), in: self) }
        return super.menu(for: event)
    }
}

/// How the desktop looks.
enum DesktopOptions {
    private static weak var window: Window?
    static func show() {
        if let window { return window.activate() }
        let store = DesktopSettings.store, now = store.settings
        let new = Window(title: tr("Desktop"), size: Size(300, 190), minimumSize: Size(300, 190), kind: .panel)
        window = new
        let size = Slider(now.iconSize, in: DesktopSettings.sizes, step: 4) { value in store.change { $0.iconSize = value } }
        size.accessibilityLabel = tr("Icon Size")
        let files = Checkbox(tr("Show files on the desktop"), state: now.showsFiles ? .on : .off) { isOn in store.change { $0.showsFiles = isOn } }
        let disks = Checkbox(tr("Show disks and servers"), state: now.showsDisks ? .on : .off) { isOn in store.change { $0.showsDisks = isOn } }
        new.content.addSubview(Filling(Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Label(tr("Icon Size"), font: Font(size: 13, weight: 600)), size, files, disks])))
    }
}
