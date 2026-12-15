import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The row of apps that Command-Tab shows. The window server handles the keys
/// and switches; this only draws, and passes on what the mouse does.
final class Switcher {
    /// Someone who just goes back to the last app never sees the row.
    private static let patience = 0.14

    private let server: WindowServer
    /// How wide a screen is and its scale, what is on an app's icon, and speaking a name.
    var measure: (Screen) -> (width: Double, scale: Double) = { _ in (1280, 2) }
    var badge: (RunningApp) -> String = { _ in "" }
    var announce: (String) -> Void = { _ in }

    private let view = SwitcherView()
    private var panel: ScreenPanel?
    private var timer: EventLoop.Timer?

    init(_ server: WindowServer) {
        self.server = server
        view.onPoint = { app, clicked in app.pointSwitcher(clicked: clicked) }
        server.onSwitcher = { [unowned self] in update() }
    }

    private func update() {
        guard let chosen = server.switcher.chosen else { return close() }
        guard let screen = Application.shared.screens.first(where: { $0.name == server.screen }) ?? Application.shared.screens.first else { return }
        let (room, scale) = measure(panel?.screen ?? screen)
        view.scale = panel?.scale ?? scale
        view.show(server.switcher.apps.map { .init(app: $0, subject: $0.subject, name: $0.name, badge: badge($0)) }, chosen: chosen, room: room)
        announce(chosen.name)
        if let panel { return resize(panel) }
        if timer == nil {
            timer = Application.shared.loop.schedule(after: Self.patience) { [unowned self] in open(on: screen) }
        }
    }

    private func open(on screen: Screen) {
        timer = nil
        guard server.switcher.chosen != nil, panel == nil else { return }
        view.removeFromSuperview()
        view.forgetMouse()
        panel = ScreenPanel(tr("App Switcher"), on: screen, size: view.wanted, content: view)
        panel?.touchable = [view.body]
        panel?.show()
    }

    private func resize(_ panel: ScreenPanel) {
        guard panel.currentSize != view.wanted else { return }
        panel.setSize(view.wanted)
        panel.touchable = [view.body]
    }

    private func close() {
        timer?.cancel()
        timer = nil
        panel?.close()
        panel = nil
        announce("")
    }
}

/// How large the icons are and where they go.
struct SwitcherLayout: Equatable {
    static let largest = 128.0, padding = 18.0, label = 30.0
    let count: Int, cell: Double

    /// They get smaller until all of them fit into one row.
    init(count: Int, room: Double) {
        self.count = count
        cell = min(Self.largest, max(16, ((room - 2 * Self.padding) / Double(max(1, count))).rounded(.down)))
    }
    /// A single app still needs room for its name.
    var size: Size { Size(max(200, Double(count) * cell + 2 * Self.padding), cell + Self.padding + Self.label + 8) }
    func place(_ i: Int) -> Rect {
        Rect((size.width - Double(count) * cell) / 2 + Double(i) * cell, Self.padding, cell, cell)
    }
    func index(at p: Point) -> Int? { (0..<count).first { place($0).contains(p) } }
}

final class SwitcherView: View {
    struct Entry { let app: RunningApp, subject: Icons.Subject, name: String, badge: String }
    /// Around the panel, for its shadow.
    private static let margin = 44.0
    private let background = MaterialView(.menu), row = Row()
    var onPoint: (RunningApp, _ clicked: Bool) -> Void = { _, _ in }

    /// Pixels to a point, for sharp icons.
    var scale: Double { get { row.scale } set { row.scale = newValue } }
    private(set) var body = Rect(0, 0, 0, 0)
    var wanted: Size { Size(body.width + 2 * Self.margin, body.height + 2 * Self.margin) }

    init() {
        super.init()
        background.cornerRadius = 26
        addSubview(background)
        background.addSubview(row)
        row.onPoint = { [unowned self] in onPoint($0, $1) }
    }

    func show(_ entries: [Entry], chosen: RunningApp, room: Double) {
        row.layoutNow = SwitcherLayout(count: entries.count, room: room - 2 * Self.margin)
        row.entries = entries
        row.chosen = entries.firstIndex { $0.app === chosen } ?? 0
        let size = row.layoutNow.size
        body = Rect(Self.margin, Self.margin, size.width, size.height)
        row.load()
        setNeedsLayout()
        row.setNeedsDisplay()
    }
    func forgetMouse() { row.rest = nil }

    override func layout() {
        background.frame = Rect((bounds.width - body.width) / 2, (bounds.height - body.height) / 2, body.width, body.height)
        row.frame = background.bounds
    }
    override func draw(_ canvas: Canvas) {
        canvas.shadow(background.frame.offsetBy(0, 10), radius: background.cornerRadius, blur: 32, Color(0, 0, 0, 0.34))
    }

    private final class Row: View {
        var scale = 2.0
        var entries: [Entry] = [], chosen = 0, layoutNow = SwitcherLayout(count: 0, room: 0)
        var onPoint: (RunningApp, Bool) -> Void = { _, _ in }
        /// Where the mouse was when the row appeared. It counts once it moves.
        var rest: Point?
        private var images: [Icons.Subject: Image] = [:]
        private var name = CachedText(), badges: [CachedText] = []
        private static let font = Font(size: 14, weight: 500)

        func load() {
            let pixels = Int((layoutNow.cell * scale).rounded(.up))
            images = images.filter { known in entries.contains { $0.subject == known.key } }
            for subject in Set(entries.map(\.subject)) {
                let image = Icons.shared.image(subject, pixels: pixels) { [weak self] image in
                    guard let self, entries.contains(where: { $0.subject == subject }) else { return }
                    images[subject] = image
                    setNeedsDisplay()
                }
                if let image { images[subject] = image }
            }
            while badges.count < entries.count { badges.append(CachedText()) }
        }

        override func draw(_ canvas: Canvas) {
            for (i, entry) in entries.enumerated() {
                let cell = layoutNow.place(i)
                if i == chosen {
                    canvas.fill(cell, radius: cell.width * 0.16, theme.text.opacity(Theme.appearance == .dark ? 0.20 : 0.15))
                }
                let icon = cell.insetBy(cell.width * 0.03)
                if let image = images[entry.subject] { canvas.draw(image, in: icon) }
                if !entry.badge.isEmpty { Badge.draw(entry.badge, on: icon, &badges[i], canvas) }
            }
            guard entries.indices.contains(chosen) else { return }
            // Below its icon, but never past the panel.
            let title = entries[chosen].name, cell = layoutNow.place(chosen)
            let width = min(bounds.width - 24, TextLayout(title, font: Self.font, color: theme.text).width + 4)
            let x = min(max(12, cell.x + (cell.width - width) / 2), bounds.width - 12 - width)
            name.draw(title, in: Rect(x, cell.y + cell.height + 4, width, SwitcherLayout.label - 6), font: Self.font, color: theme.text, alignment: .center, on: canvas)
        }

        override var acceptsMouse: Bool { true }
        override func mouseMoved(_ event: MouseEvent) {
            guard let start = rest else { rest = event.location; return }
            guard abs(start.x - event.location.x) + abs(start.y - event.location.y) > 2 else { return }
            rest = Point(-1000, -1000)
            if let i = layoutNow.index(at: event.location), i != chosen { onPoint(entries[i].app, false) }
        }
        override func mouseUp(_ event: MouseEvent) {
            if let i = layoutNow.index(at: event.location) { onPoint(entries[i].app, true) }
        }
        override var accessibility: Accessibility? { Accessibility(.list, label: tr("Apps")) }
    }
}
