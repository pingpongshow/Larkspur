import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Something on the Dock. It draws itself, and describes itself to assistive
/// software; the Dock handles the mouse, as only it knows the zoom.
final class DockItem: View {
    enum Key: Hashable {
        case app(String), divider, window(ObjectIdentifier), stack(String), trash
        /// Room for something that is about to be dropped.
        case gap
    }
    let key: Key
    var title = "" { didSet { if title != oldValue { changed() } } }
    /// Of the app, also for a window, which shows it as a small badge.
    var subject: Icons.Subject? { didSet { if subject != oldValue { load() } } }
    /// More pictures below the first one, for a stack.
    var pile: [Icons.Subject] = [] { didSet { if pile != oldValue { load() } } }
    var entry: DesktopEntry?
    /// The processes of this app. Some apps run more than once.
    var running: [RunningApp] = [] { didSet { changed() } }
    var isKept = false
    var minimized: ShellWindow?
    var stack: DockSettings.Stack?

    var badge = "" { didSet { if badge != oldValue { changed() } } }
    var progress: Double? { didSet { if progress != oldValue { changed() } } }
    var showsDot = true { didSet { if showsDot != oldValue { changed() } } }
    var isPressed = false { didSet { if isPressed != oldValue { changed() } } }
    /// Chosen with the keyboard, or a file is held over it.
    var isHighlighted = false { didSet { if isHighlighted != oldValue { changed() } } }
    /// It hangs on the mouse at the moment.
    var isLifted = false { didSet { if isLifted != oldValue { changed() } } }

    /// From 0 to 1 as it comes, and back when it goes.
    var presence: Spring
    /// How far it still is from its place, after others changed theirs.
    var shift = Spring(0, response: 0.28, damping: 1)
    var isLeaving: Bool { presence.target == 0 }
    var weight: Double { (key == .divider ? DockLayout.divider : DockLayout.cell) * max(0, presence.value) }

    /// Where the icon is within the view.
    private(set) var icon = Rect(0, 0, 0, 0)
    private(set) var edge = ScreenEdge.bottom
    private var metrics = DockLayout.Metrics(size: 50)
    private var pixels = 0, images: [Image?] = []
    private var badgeText = CachedText()
    private var showsLight = Spring(0, response: 0.25, damping: 1)

    init(_ key: Key, isNew: Bool) {
        self.key = key
        presence = Spring(isNew ? 0 : 1, response: 0.3, damping: 1)
        presence.target = 1
        super.init()
    }

    private func changed() { setNeedsDisplay() }

    // MARK: Pictures

    /// Asks for pictures that are sharp on screen at this size.
    func prepare(pixels new: Int) {
        guard new != pixels else { return }
        pixels = new
        load()
    }
    private func load() {
        guard pixels > 0, let subject else { return }
        let subjects = [subject] + pile
        if images.count != subjects.count { images = Array(repeating: nil, count: subjects.count) }
        for (i, subject) in subjects.enumerated() {
            let image = Icons.shared.image(subject, pixels: pixels) { [weak self] image in
                // It may have become something else meanwhile.
                guard let self, ([self.subject] + self.pile.map(Optional.some)).indices.contains(i),
                      ([self.subject] + self.pile.map(Optional.some))[i] == subject, images.indices.contains(i) else { return }
                images[i] = image
                setNeedsDisplay()
            }
            if let image { images[i] = image }
        }
        day = subjects.contains(where: Icons.isDated) ? day ?? Icons.shared.observeDay { [weak self] in self?.load() } : nil
        setNeedsDisplay()
    }
    private var day: Observation?
    var image: Image? { liveIcon ?? images.first ?? nil }
    /// What the app draws as its icon while it runs.
    var liveIcon: Image? { didSet { if liveIcon !== oldValue { setNeedsDisplay() } } }

    // MARK: Bouncing

    private var bounceTime = 0.0
    /// Its name is not shown meanwhile, as it would be in the way.
    private(set) var isBouncing = false { didSet { superview?.setNeedsLayout() } }
    /// Goes on until it returns false, and then comes to rest on the ground.
    var keepsBouncing: () -> Bool = { false }
    private static let bounce = 0.62
    func startBouncing() {
        guard !isBouncing else { return }
        (isBouncing, bounceTime) = (true, 0)
        setNeedsDisplay()
    }
    /// How high it is, in icons, or how far through a pulse.
    private var height: Double {
        guard isBouncing else { return 0 }
        let t = bounceTime / Self.bounce
        return 4 * t * (1 - t)
    }

    /// Moves on towards its place. Returns whether it is still on its way, as
    /// seen after this step the first time.
    func advance(by dt: Double) -> Bool {
        guard !presence.isSettled || !shift.isSettled else { return false }
        presence.advance(by: dt)
        shift.advance(by: dt)
        return true
    }

    override func animate(by dt: Double) -> Bool {
        showsLight.target = running.isEmpty || !showsDot ? 0 : 1
        if !showsLight.isSettled { showsLight.advance(by: dt); setNeedsDisplay() }
        if isBouncing {
            bounceTime += dt
            if bounceTime >= Self.bounce {
                bounceTime = bounceTime.truncatingRemainder(dividingBy: Self.bounce)
                if !keepsBouncing() { (isBouncing, bounceTime) = (false, 0) }
            }
            setNeedsDisplay()
        }
        return isBouncing || !showsLight.isSettled
    }

    // MARK: Drawing

    func place(_ frame: Rect, icon: Rect, edge: ScreenEdge, metrics: DockLayout.Metrics) {
        if (icon, edge, metrics) != (self.icon, self.edge, self.metrics) || frame.size != self.frame.size { setNeedsDisplay() }
        self.frame = frame
        (self.icon, self.edge, self.metrics) = (icon, edge, metrics)
    }

    /// Bounces, dots and badges reach out of it.
    override var drawingOutset: Double { icon.width * 0.75 + 12 }

    /// A point that is some way from the edge of the screen.
    private func away(_ p: Point, _ distance: Double) -> Point {
        switch edge {
        case .bottom: Point(p.x, p.y - distance)
        case .left: Point(p.x + distance, p.y)
        case .right: Point(p.x - distance, p.y)
        }
    }

    /// The picture without anything that belongs to its place.
    func drawPicture(_ canvas: Canvas, in r: Rect, shade: Double = 0) {
        // The back of the pile shows above the front.
        for (i, image) in images.enumerated().reversed() where i > 0 {
            guard let image else { continue }
            let inset = r.width * 0.06 * Double(i)
            let back = Rect(r.x + inset, r.y + inset - r.height * 0.09 * Double(i), r.width - 2 * inset, r.height - 2 * inset)
            canvas.draw(image, in: back, opacity: 0.95, shade: min(1, shade + 0.12 * Double(i)))
        }
        if let image = liveIcon ?? images.first ?? nil {
            let drop = pile.isEmpty ? 0 : r.height * 0.05
            canvas.draw(image, in: r.offsetBy(0, drop), shade: shade)
        }
    }

    override func draw(_ canvas: Canvas) {
        let p = presence.value
        guard p > 0.02, icon.width > 0.5 else { return }
        if key == .divider { return drawDivider(canvas) }
        guard key != .gap, !isLifted else { return }
        let up = Theme.reducesMotion ? 0 : height * metrics.size * 0.62
        let corner = away(Point(icon.x, icon.y), up)
        let r = Rect(corner.x, corner.y, icon.width, icon.height)
        // Without movement an app that starts pulses instead.
        let opacity = min(1, p * 1.4) * (Theme.reducesMotion ? 1 - 0.6 * height : 1)
        let shade = isPressed ? 0.42 : isHighlighted ? 0.24 : 0
        canvas.faded(opacity) {
            if minimized != nil {
                // The window server draws the picture of the window below this.
                let size = (r.width * 0.42).rounded()
                if shade > 0 { canvas.fill(thumbnail(in: r), radius: 3, Color(0, 0, 0, shade)) }
                let at = thumbnail(in: r)
                let mark = Rect(min(at.x + at.width - size * 0.72, r.x + r.width - size), at.y + at.height - size * 0.78, size, size)
                if let image { canvas.draw(image, in: mark) }
            } else {
                drawPicture(canvas, in: r, shade: shade)
                if let progress { drawProgress(canvas, r, progress) }
            }
        }
        if !badge.isEmpty { drawBadge(canvas, r) }
        if showsLight.value > 0.01 {
            let middle = Point(icon.x + icon.width / 2, icon.y + icon.height / 2), d = metrics.dot
            let c = away(middle, -(cross / 2 + metrics.padding / 2))
            // Clear glass may lie on anything, so it brings its own contrast.
            let dot = Rect(c.x - d / 2, c.y - d / 2, d, d), part = showsLight.value * opacity
            canvas.shadow(dot, radius: d / 2, blur: 2, Color(0, 0, 0, 0.55 * part))
            canvas.fill(dot, radius: d / 2, Color(1, 1, 1, 0.95 * part))
        }
    }
    /// The size of the icon away from the edge.
    private var cross: Double { edge == .bottom ? icon.height : icon.width }

    /// The largest place in the icon's square with the proportions of the window.
    func thumbnail(in r: Rect) -> Rect {
        guard let window = minimized else { return r }
        let inner = r.insetBy(r.width * 0.04), fit = min(inner.width / window.size.width, inner.height / window.size.height)
        let (w, h) = (max(6, window.size.width * fit), max(6, window.size.height * fit))
        return Rect(inner.x + (inner.width - w) / 2, inner.y + (inner.height - h) / 2, w, h)
    }

    private func drawDivider(_ canvas: Canvas) {
        let m = metrics.size * 0.86, light = Color(1, 1, 1, 0.42 * presence.value), dark = Color(0, 0, 0, 0.16 * presence.value)
        for (offset, color) in [(0.0, light), (1.0, dark)] {
            if edge == .bottom { canvas.fill(Rect((bounds.width - 2) / 2 + offset, icon.y + (icon.height - m) / 2, 1, m), color) }
            else { canvas.fill(Rect(icon.x + (icon.width - m) / 2, (bounds.height - 2) / 2 + offset, m, 1), color) }
        }
    }

    private func drawBadge(_ canvas: Canvas, _ r: Rect) {
        Badge.draw(badge, on: r, &badgeText, canvas)
    }

    private func drawProgress(_ canvas: Canvas, _ r: Rect, _ part: Double) {
        let h = max(4, r.height * 0.1), track = Rect(r.x + r.width * 0.14, r.y + r.height * 0.74, r.width * 0.72, h)
        canvas.fill(track, radius: h / 2, Color(0, 0, 0, 0.55))
        let inner = track.insetBy(1)
        canvas.fill(Rect(inner.x, inner.y, max(inner.height, inner.width * max(0, min(1, part))), inner.height), radius: inner.height / 2, Color(1, 1, 1, 0.95))
    }

    // MARK: Accessibility

    var onPress: () -> Void = {}
    override func accessibilityPress() { onPress() }
    override var accessibility: Accessibility? {
        guard key != .gap, key != .divider, !isLeaving else { return nil }
        var out = Accessibility(.button, label: title)
        var more: [String] = []
        switch key {
        case .app: if !running.isEmpty { more.append("running") }
        case .window: more.append(tr("minimized window"))
        case .stack: more.append("folder")
        default: break
        }
        if !badge.isEmpty { more.append(badge) }
        if !more.isEmpty { out.description = more.joined(separator: ", ") }
        out.actions = [.press]
        out.opensMenu = stack != nil
        return out
    }
}

/// The red mark at the corner of an icon.
enum Badge {
    static func draw(_ badge: String, on r: Rect, _ text: inout CachedText, _ canvas: Canvas) {
        let h = max(12, r.width * 0.36), font = Font(size: h * 0.62, weight: 600)
        let w = max(h, TextLayout(badge, font: font, color: Color(1, 1, 1)).width + h * 0.62)
        let at = Rect(r.x + r.width - w + r.width * 0.04, r.y - r.height * 0.02, w, h)
        canvas.shadow(at, radius: h / 2, blur: 3, Color(0, 0, 0, 0.35))
        canvas.fill(at, radius: h / 2, from: Color(hex: 0xFF5A50), to: Color(hex: 0xF0342B))
        text.draw(badge, in: at, font: font, color: Color(1, 1, 1), alignment: .center, on: canvas)
    }
}

/// The name above the icon at the pointer.
final class DockLabel: MaterialView {
    private var text: TextLayout?
    private static let font = Font(size: 13, weight: 500), widest = 320.0
    static let height = 26.0
    var title = "" {
        didSet {
            guard title != oldValue else { return }
            text = nil
            setNeedsDisplay()
        }
    }
    private var appearance: Appearance?
    private func layoutText() -> TextLayout {
        if let text, appearance == Theme.appearance { return text }
        appearance = Theme.appearance
        let new = TextLayout(title, font: Self.font, color: theme.text, maxWidth: Self.widest)
        text = new
        return new
    }
    init() {
        super.init(.menu)
        cornerRadius = 8
        isAccessibilityHidden = true
        isHidden = true
    }
    var wanted: Size { Size((min(layoutText().width, Self.widest) + 22).rounded(.up), Self.height) }
    override func draw(_ canvas: Canvas) {
        super.draw(canvas)
        let text = layoutText()
        canvas.draw(text, at: Point(11, (bounds.height - text.height) / 2))
    }
}
