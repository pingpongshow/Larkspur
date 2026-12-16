import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The picture just taken, small, in the corner for a few seconds. A click opens
/// it to draw on it, and it can be dragged into any app.
final class FloatingThumbnail {
    private static let wide = 190.0, high = 150.0, margin = 24.0, shadow = 30.0
    private static let stays = 5.0
    private let panel: ScreenPanel?, view: ThumbnailView
    private let path: String
    private var timer: EventLoop.Timer?, onGone: (FloatingThumbnail) -> Void

    init(_ picture: Raster, _ path: String, on screen: Screen, _ onGone: @escaping (FloatingThumbnail) -> Void) {
        (self.path, self.onGone) = (path, onGone)
        let fit = min(Self.wide / Double(picture.width), Self.high / Double(picture.height))
        let size = Size(max(48, (Double(picture.width) * fit).rounded()), max(36, (Double(picture.height) * fit).rounded()))
        let sharp = 2.0, w = max(1, Int(Double(picture.width) * fit * sharp)), h = max(1, Int(Double(picture.height) * fit * sharp))
        view = ThumbnailView((w < picture.width ? picture.scaled(to: w, h) : picture)?.image, size, isFilm: path.hasSuffix(".mp4"))
        panel = ScreenPanel(tr("Screenshot Thumbnail"), atBottomEndOf: screen, size: Size(size.width + 2 * Self.shadow, size.height + 2 * Self.shadow),
                            fromBottom: Self.margin - Self.shadow, fromSide: Self.margin - Self.shadow, content: view)
        view.path = path
        view.onPress = { [unowned self] in open(markup: true) }
        view.onLeave = { [unowned self] in leave() }
        view.onHover = { [unowned self] in $0 ? timer?.cancel() : wait() }
        view.makeMenu = { [unowned self] in menu() }
        view.onGone = { [unowned self] in close() }
        panel?.touchable = [view.place]
        panel?.show()
        wait()
    }
    private func wait() {
        timer?.cancel()
        timer = Application.shared.loop.schedule(after: Self.stays) { [weak self] in self?.leave() }
    }
    private func leave() {
        timer?.cancel()
        panel?.touchable = []
        view.leave()
    }
    func close() {
        timer?.cancel()
        guard let panel, !panel.isClosed else { return }
        panel.close()
        // This may run in the middle of drawing or of an event of its own.
        Application.shared.loop.schedule(after: 0) { [self] in onGone(self) }
    }
    private func open(markup: Bool) {
        defer { leave() }
        guard markup, !path.hasSuffix(".mp4"), let entry = DesktopEntry.find("org.larkspur.Preview"), var words = entry.arguments(files: [path]) else { return Launcher.openFiles([path]) }
        words.insert("--markup", at: 1)
        Application.shared.activationToken(for: entry.id) { [words] token in
            Launcher.run(words, token.map { ["XDG_ACTIVATION_TOKEN": $0] } ?? [:])
        }
    }
    private func menu() -> Menu {
        let isFilm = path.hasSuffix(".mp4")
        timer?.cancel()
        return Menu([
            MenuItem(tr("Open"), shortcut: nil) { [unowned self] in open(markup: false) },
            MenuItem(tr("Markup"), isEnabled: !isFilm) { [unowned self] in open(markup: true) },
            MenuItem(tr("Show in Files")) { [unowned self] in FilesApp.show([path]); leave() },
            .separator,
            MenuItem(tr("Delete")) { [unowned self] in
                if Trash.move(path) == nil { Alert(tr("“\((path as NSString).lastPathComponent)” can’t be moved to the Trash."), style: .warning).show() } else { Sound.moveToTrash.play() }
                leave()
            },
            .separator,
            MenuItem(tr("Close")) { [unowned self] in leave() },
        ])
    }
}

final class ThumbnailView: View {
    private let image: Image?, size: Size, isFilm: Bool
    var path = ""
    var onPress: () -> Void = {}, onLeave: () -> Void = {}, onGone: () -> Void = {}, onHover: (Bool) -> Void = { _ in }, makeMenu: () -> Menu = { Menu() }
    private var shown = Spring(0, response: 0.4, damping: 0.86), start: Point?, isLeaving = false, isLit = false, pushed = 0.0
    private static let room = 30.0

    init(_ image: Image?, _ size: Size, isFilm: Bool) {
        (self.image, self.size, self.isFilm) = (image, size, isFilm)
        super.init()
        shown.target = 1
        if Theme.reducesMotion { shown = Spring(1) }
    }
    var place: Rect { Rect(Self.room, Self.room, size.width, size.height) }
    func leave() {
        guard !isLeaving else { return }
        isLeaving = true
        if Theme.reducesMotion { return onGone() }
        shown.target = 0
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        guard !shown.isSettled else { return false }
        shown.advance(by: dt)
        setNeedsDisplay()
        if isLeaving, shown.value < 0.02 { onGone(); return false }
        return !shown.isSettled
    }
    override func draw(_ canvas: Canvas) {
        // It comes from the edge of the screen, and goes there.
        let away = ((1 - shown.value) * (size.width + 60) + pushed) * (Theme.isRightToLeft ? -1 : 1), r = place.offsetBy(away, 0)
        canvas.shadow(r.offsetBy(0, 5), radius: 8, blur: 16, Color(0, 0, 0, 0.35))
        canvas.fill(r, radius: 8, Theme.appearance == .dark ? Color(hex: 0x2A2B30) : Color(1, 1, 1))
        if let image {
            let fit = min(r.width / Double(image.width), r.height / Double(image.height)), w = Double(image.width) * fit, h = Double(image.height) * fit
            canvas.clipped(to: r, radius: 8) { canvas.draw(image, in: Rect(r.x + (r.width - w) / 2, r.y + (r.height - h) / 2, w, h)) }
        }
        if isFilm {
            let c = Point(r.x + r.width / 2, r.y + r.height / 2)
            canvas.fill(Rect(c.x - 17, c.y - 17, 34, 34), radius: 17, Color(0, 0, 0, 0.55))
            canvas.fill(Shape("M\(c.x - 5) \(c.y - 8) L\(c.x + 9) \(c.y) L\(c.x - 5) \(c.y + 8) Z"), Color(1, 1, 1))
        }
        if isLit { canvas.fill(r, radius: 8, Color(0, 0, 0, 0.18)) }
        canvas.stroke(r, radius: 8, width: 1, Color(1, 1, 1, 0.5))
    }
    override var acceptsMouse: Bool { true }
    override func mouseInside(_ isInside: Bool) { if !isLeaving { onHover(isInside) } }
    override func mouseDown(_ event: MouseEvent) { start = event.location; isLit = true; setNeedsDisplay() }
    override func mouseDragged(_ event: MouseEvent) {
        guard let from = start, hypot(event.location.x - from.x, event.location.y - from.y) > 4 else { return }
        (start, isLit) = (nil, false)
        setNeedsDisplay()
        let r = place
        beginDrag(files: [path], size: size, grab: Point(from.x - r.x, from.y - r.y), ended: { [weak self] operation in
            // Once it is elsewhere, it is of no use here.
            if operation != .none { self?.leave() } else { self?.onHover(false) }
        }) { canvas in
            if let image { canvas.draw(image, in: Rect(size: r.size), radius: 8, opacity: 0.85) }
        }
    }
    override func mouseUp(_ event: MouseEvent) {
        if start != nil { onPress() }
        (start, isLit) = (nil, false)
        setNeedsDisplay()
    }
    override func menu(for event: MouseEvent) -> Menu? { makeMenu() }
    /// Two fingers push it out of the way.
    override func scroll(_ event: ScrollEvent) -> Bool {
        let outwards = -event.delta.x * (Theme.isRightToLeft ? -1 : 1)
        pushed = max(0, pushed + outwards)
        setNeedsDisplay()
        if pushed > 40 { onLeave() } else if event.phase == .ended { pushed = 0 }
        return true
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: isFilm ? tr("Screen Recording") : tr("Screenshot"))
        out.description = tr("Opens \((path as NSString).lastPathComponent)")
        out.actions = [.press]
        return out
    }
    override func accessibilityPress() { onPress() }
}
