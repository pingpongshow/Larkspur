import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Takes the pictures and films, keeps them, and ends the program when there is
/// nothing more to do.
final class Studio {
    let connection: Connection
    private var session: Session?, recorder: Recorder?, thumbnail: FloatingThumbnail?
    private var atWork = 0 { didSet { rest() } }
    private var resting: EventLoop.Timer?
    private var app: Application { .shared }
    private var choices: Choices { Choices.store.settings }
    private let problems = Problems()
    private lazy var sharing = Sharing(connection)
    /// The sign in the menu bar, which also ends it.
    private func showRecording() { connection.setRecording(recorder != nil || sharing.isOn) }

    init(_ connection: Connection) {
        self.connection = connection
        connection.onAsk = { [unowned self] kind, toClipboard in asked(kind, toClipboard) }
        connection.onStop = { [unowned self] in recorder?.stop(); sharing.stop() }
        sharing.onChange = { [unowned self] in showRecording(); rest() }
        app.onScreensChange = { [unowned self] in session?.cancel(); recorder?.screensChanged(); sharing.screensChanged() }
        rest()
    }

    private func asked(_ kind: Connection.Kind, _ toClipboard: Bool) {
        switch kind {
        case .share: sharing.next()
        case .screen: take(app.screens, toClipboard: toClipboard, isQuick: true)
        case .area, .panel:
            // The same keys again change nothing, others take over.
            if let session { if session.isQuick == (kind == .area) { return }; session.cancel() }
            begin(isQuick: kind == .area, toClipboard: toClipboard)
        }
    }
    func begin(isQuick: Bool, toClipboard: Bool) {
        thumbnail?.close()
        session = Session(self, isQuick: isQuick, toClipboard: toClipboard)
        rest()
    }
    func ended(_ session: Session) {
        if self.session === session { self.session = nil }
        // It may be in the middle of an event of one of its views.
        app.loop.schedule(after: 0) { withExtendedLifetime(session) {} }
        rest()
    }

    /// Goes a while after the last picture, as another one may follow.
    private func rest() {
        resting?.cancel()
        resting = nil
        guard session == nil, recorder == nil, thumbnail == nil, atWork == 0, !sharing.isBusy, !problems.areOpen else { return }
        resting = app.loop.schedule(after: 20) { [unowned self] in if !problems.areOpen { app.quit() } else { rest() } }
    }

    // MARK: Pictures

    func take(_ screens: [Screen], toClipboard: Bool, isQuick: Bool = false) {
        var all = [Raster?](repeating: nil, count: screens.count), left = screens.count
        atWork += 1
        for (i, screen) in screens.enumerated() {
            connection.take(screen, pointer: choices.showsPointer) { [self] pixels in
                all[i] = pixels?.raster(isOpaque: true)
                left -= 1
                guard left == 0 else { return }
                finish(all, scale: connection.scales[screens[0].name] ?? 1, toClipboard: toClipboard, on: screens[0])
                atWork -= 1
            }
        }
    }
    func take(_ screen: Screen, area: Rect, scale: Double, toClipboard: Bool) {
        atWork += 1
        connection.take(screen, pointer: choices.showsPointer) { [self] pixels in
            let p = Selection.pixels(area, scale: scale)
            finish([pixels?.raster(isOpaque: true).cropped(x: p.x, y: p.y, width: p.width, height: p.height)], scale: scale, toClipboard: toClipboard, on: screen)
            atWork -= 1
        }
    }

    /// Puts pictures where the user wants them, and shows that it did.
    func finish(_ pictures: [Raster?], scale: Double, toClipboard: Bool, on screen: Screen) {
        let taken = pictures.compactMap { $0 }
        guard let first = taken.first else { return problems.tell(tr("The picture can’t be taken."), tr("The screen could not be read.")) }
        Sound.screenshot.play()
        let toClipboard = toClipboard || choices.toClipboard, opensIn = toClipboard ? nil : choices.opensIn, folder = choices.picturePlace, date = Date()
        atWork += 1
        app.loop.inBackground {
            if toClipboard { return (first.png.map { [Saving.png($0, scale: scale)] } ?? [], [String]()) }
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            var paths: [String] = []
            for picture in taken {
                let path = Saving.path(tr("Screenshot", context: "file"), date, "png", in: folder)
                if Saving.save(picture, scale: scale, to: path) { paths.append(path) }
            }
            return ([Data](), paths)
        } then: { [self] (copies: [Data], paths: [String]) in
            if let png = copies.first { connection.putOnClipboard(png) }
            if copies.isEmpty, paths.count < taken.count { problems.tell(tr("The screenshot can’t be saved."), tr("There may be no space left, or no permission to change the folder “\((folder as NSString).lastPathComponent)”.")) }
            if let opensIn, !paths.isEmpty { hand(paths, to: opensIn) }
            else if !toClipboard, let path = paths.first, choices.showsThumbnail { show(first, path, on: screen) }
            atWork -= 1
        }
    }
    /// Into a new message, or open in Preview, as the Mac does.
    private func hand(_ paths: [String], to app: Choices.App) {
        guard let entry = DesktopEntry.find(app == .mail ? "org.larkspur.Mail" : "org.larkspur.Preview"), let words = entry.arguments(files: paths) else { return Launcher.openFiles(paths) }
        Application.shared.activationToken(for: entry.id) { token in Launcher.run(words, token.map { ["XDG_ACTIVATION_TOKEN": $0] } ?? [:]) }
    }
    private func show(_ picture: Raster, _ path: String, on screen: Screen) {
        thumbnail?.close()
        thumbnail = FloatingThumbnail(picture, path, on: screen) { [weak self] gone in
            if self?.thumbnail === gone { self?.thumbnail = nil }
            self?.rest()
        }
        rest()
    }

    // MARK: Films

    func record(_ screen: Screen, area: Rect?, scale: Double) {
        guard recorder == nil else { return }
        let path = Saving.path(tr("Screen Recording", context: "file"), Date(), "mp4", in: choices.place)
        try? FileManager.default.createDirectory(atPath: choices.place, withIntermediateDirectories: true)
        let new = Recorder(connection, screen, area: area, pointer: choices.showsPointer, sound: choices.recordsSound, path)
        new.onEnd = { [unowned self] problem, first in
            recorder = nil
            showRecording()
            if let problem { problems.tell(tr("The screen can’t be recorded."), problem) }
            else {
                Sound.screenshot.play()
                if choices.showsThumbnail, let first { show(first, path, on: app.screens.contains { $0 === screen } ? screen : app.screens[0]) }
            }
            rest()
        }
        recorder = new
        showRecording()
        new.start()
        rest()
    }
}

/// Says what went wrong, in a window.
final class Problems {
    private var open = 0
    var areOpen: Bool { open > 0 }
    func tell(_ title: String, _ message: String) {
        open += 1
        Alert(title, message: message, style: .warning).button(tr("OK"), role: .cancel) { [self] in open -= 1 }.show()
    }
}
