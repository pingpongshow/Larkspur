import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One time that the user chooses something to take a picture of.
final class Session {
    private(set) var stages: [(cover: ScreenCover, stage: Stage)] = []
    /// Begun with the keys for an area: there is no bar, and it ends as soon as
    /// something has been chosen.
    let isQuick: Bool
    private let toClipboard: Bool, connection: Connection, studio: Studio
    private var countdown: Countdown?, isDone = false
    var subject: Subject { didSet { if subject != oldValue { subjectChanged() } } }
    private var store: SettingsStore<Choices> { Choices.store }
    private var choices: Choices { store.settings }

    init(_ studio: Studio, isQuick: Bool, toClipboard: Bool) {
        (self.studio, self.connection, self.isQuick, self.toClipboard) = (studio, studio.connection, isQuick, toClipboard)
        subject = isQuick ? .area : Choices.store.settings.subject
        if !isQuick { open([:]); return }
        // First the pictures: opening something over it would close menus.
        let screens = Application.shared.screens
        var stills: [ObjectIdentifier: Raster] = [:], left = screens.count
        for screen in screens {
            connection.take(screen, pointer: false) { [weak self] pixels in
                stills[ObjectIdentifier(screen)] = pixels?.raster(isOpaque: true)
                left -= 1
                if left == 0 { self?.open(stills) }
            }
        }
    }
    private var stills: [ObjectIdentifier: Raster] = [:]

    private func open(_ stills: [ObjectIdentifier: Raster]) {
        guard !isDone else { return }
        self.stills = stills
        for screen in Application.shared.screens { add(screen) }
        // The main one has the keyboard, and it is the last one to ask for it.
        for (cover, _) in stages.reversed() { cover.setTakesKeyboard(true); cover.show() }
        connection.listWindows { [weak self] all in
            for (_, stage) in self?.stages ?? [] { stage.windows = all.filter { $0.screen == stage.screen.name } }
        }
    }
    private func add(_ screen: Screen) {
        let stage = Stage(self, screen, bar: isQuick ? nil : CaptureBar(self))
        stage.still = stills[ObjectIdentifier(screen)]?.image
        guard let cover = ScreenCover(tr("Screenshot"), on: screen, content: stage) else { return }
        if !isQuick, choices.remembersArea, let a = choices.area, choices.screen == screen.name { stage.select(Rect(a[0], a[1], a[2], a[3])) }
        cover.onKeyDown = { [unowned self, unowned stage] in key($0, stage) }
        cover.onKeyUp = { [unowned stage] in _ = stage.key($0, isDown: false) }
        stages.append((cover, stage))
    }

    func scale(of screen: Screen) -> Double? { connection.scales[screen.name] }
    private func key(_ event: KeyEvent, _ stage: Stage) {
        if stages.contains(where: { $0.stage.key(event) }) { return }
        switch event.key {
        case .escape: cancel()
        case .character(".") where event.modifiers == .command: cancel()
        case .space where isQuick && !event.isRepeat: subject = subject == .window ? .area : .window
        case .returnKey where !isQuick: go()
        case .character(let c) where !isQuick && event.modifiers.isEmpty:
            if let number = c.wholeNumberValue, Subject.allCases.indices.contains(number - 1) { subject = Subject.allCases[number - 1] }
        default: break
        }
    }
    private func subjectChanged() {
        if !isQuick { store.change { $0.subject = subject } }
        for (_, stage) in stages { if subject.hasArea, !isQuick { stage.selectMiddle() }; stage.subjectChanged() }
    }
    /// Only one screen has a selection, once there is one that counts.
    func selectionStarts(on stage: Stage) {
        chosen = stage
        for (_, other) in stages where other !== stage { other.select(nil) }
    }
    private weak var chosen: Stage?

    // MARK: Options

    func optionsMenu() -> Menu {
        let now = choices, desktop = UserFolder.desktop.path, documents = UserFolder.documents.path
        var items = [MenuItem.heading(tr("Save to"))]
        func place(_ title: String, _ folder: String?) -> MenuItem {
            MenuItem(title, state: !now.toClipboard && now.opensIn == nil && now.place == (folder ?? desktop) ? .on : .off) { [unowned self] in store.change { $0.folder = folder; $0.toClipboard = false; $0.opensIn = nil } }
        }
        items.append(place(tr("Desktop"), nil))
        if let documents { items.append(place(tr("Documents"), documents)) }
        if let pictures = UserFolder.pictures.path { items.append(place(tr("Pictures"), pictures)) }
        if !now.toClipboard, let folder = now.folder, ![desktop, documents, UserFolder.pictures.path].contains(folder), now.place == folder { items.append(place((folder as NSString).lastPathComponent, folder)) }
        items.append(MenuItem(tr("Clipboard"), state: now.toClipboard ? .on : .off) { [unowned self] in store.change { $0.toClipboard = true; $0.opensIn = nil } })
        for (app, title, id) in [(Choices.App.mail, tr("Mail"), "org.larkspur.Mail"), (.preview, tr("Preview"), "org.larkspur.Preview")] where DesktopEntry.find(id) != nil {
            items.append(MenuItem(title, state: !now.toClipboard && now.opensIn == app ? .on : .off) { [unowned self] in store.change { $0.opensIn = app; $0.toClipboard = false } })
        }
        items.append(MenuItem(tr("Other Folder…")) { [unowned self] in chooseFolder() })
        items += [.separator, .heading(tr("Timer"))]
        for seconds in [0, 5, 10] { items.append(MenuItem(seconds == 0 ? tr("None") : tr("\(seconds) Seconds", one: "\(seconds) Second", count: seconds), state: now.delay == seconds ? .on : .off) { [unowned self] in store.change { $0.delay = seconds } }) }
        items += [.separator, .heading(tr("Microphone")),
                  MenuItem(tr("None"), state: now.recordsSound ? .off : .on) { [unowned self] in store.change { $0.recordsSound = false } }]
        if let input = Audio.shared.input { items.append(MenuItem(input.title, state: now.recordsSound ? .on : .off) { [unowned self] in store.change { $0.recordsSound = true } }) }
        func toggle(_ title: String, _ path: WritableKeyPath<Choices, Bool>) -> MenuItem {
            MenuItem(title, state: now[keyPath: path] ? .on : .off) { [unowned self] in store.change { $0[keyPath: path].toggle() } }
        }
        items += [.separator, .heading(tr("Options")), toggle(tr("Show Floating Thumbnail"), \.showsThumbnail), toggle(tr("Remember Last Selection"), \.remembersArea), toggle(tr("Show Mouse Pointer"), \.showsPointer)]
        return Menu(items)
    }
    private func chooseFolder() {
        let studio = studio, current = choices.place
        // It is a window like any other, so all this would be in its way.
        close()
        FileDialog.openFolder(tr("Save Screenshots to"), in: current) { folder in
            if let folder { Choices.store.change { $0.folder = folder; $0.toClipboard = false; $0.opensIn = nil } }
            studio.begin(isQuick: false, toClipboard: false)
        }
    }

    // MARK: Ends

    func cancel() { close(); studio.ended(self) }
    private func close() {
        isDone = true
        countdown?.stop()
        for (cover, _) in stages where !cover.isClosed { cover.setTakesKeyboard(false); cover.close() }
    }

    /// The button, or Return.
    func go() {
        guard subject != .window else { return }
        go(on: chosen ?? (subject.hasArea ? stages.first { $0.stage.screen.name == choices.screen && choices.remembersArea }?.stage : nil) ?? stages.first { $0.cover.isKey }?.stage ?? stages.first?.stage)
    }
    func go(on stage: Stage?) {
        guard let stage, !isDone else { return }
        let area = subject.hasArea ? stage.selection?.rect : nil
        if subject.hasArea, area == nil { return }
        if !isQuick, let area { store.change { $0.area = [area.x, area.y, area.width, area.height]; $0.screen = stage.screen.name } }
        let (screen, scale, still) = (stage.screen, stage.scale, stills[ObjectIdentifier(stage.screen)])
        close()
        if isQuick, let still {
            let p = Selection.pixels(area ?? Rect(0, 0, 1e6, 1e6), scale: scale)
            studio.finish([(p.x == 0 && p.y == 0 && p.width >= still.width && p.height >= still.height ? still : still.cropped(x: p.x, y: p.y, width: p.width, height: p.height))], scale: scale, toClipboard: toClipboard, on: screen)
            return studio.ended(self)
        }
        let isFilm = subject.isFilm
        wait(on: screen) { [self] in
            if isFilm { studio.record(screen, area: area, scale: scale) }
            else if let area { studio.take(screen, area: area, scale: scale, toClipboard: toClipboard) }
            else { studio.take([screen], toClipboard: toClipboard) }
            studio.ended(self)
        }
    }
    func take(window: Connection.Window, withShadow: Bool) {
        guard !isDone, let stage = stages.first(where: { $0.stage.screen.name == window.screen })?.stage else { return }
        let screen = stage.screen
        close()
        wait(on: screen) { [self] in
            connection.take(window, shadow: withShadow) { [self] raster, scale in
                studio.finish([raster], scale: scale, toClipboard: toClipboard, on: screen)
                studio.ended(self)
            }
        }
    }
    private func wait(on screen: Screen, _ then: @escaping () -> Void) {
        guard !isQuick, choices.delay > 0 else { return then() }
        countdown = Countdown(choices.delay, on: screen, cancelled: { [self] in countdown = nil; studio.ended(self) }, done: { [self] in countdown = nil; then() })
    }
}
