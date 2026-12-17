import Foundation

/// Asks or tells something that cannot wait, on a window or by itself.
public final class Alert {
    public enum Role: Sendable {
        case normal, cancel, destructive
        /// Gives somebody else a right. A question about that may come up while one types, so
        /// no key says yes.
        case permission
        var isDestructive: Bool { self == .destructive }
    }
    public enum Style: Sendable { case message, warning, locked }

    public let title: String
    public private(set) var message: String
    public let style: Style
    private var buttons: [(title: String, role: Role, staysOpen: Bool, action: () -> Void)] = []
    private var views: [Button] = []
    private weak var body: AlertBody?
    private let text = Label("", font: Font(size: 12), alignment: .center, maxLines: 0)
    /// Between the message and the buttons, such as a checkbox.
    public var extra: View?

    public init(_ title: String, message: String = "", style: Style = .message) {
        self.title = title; self.message = message; self.style = style
    }

    /// The first one is the default, which Return presses, unless it destroys
    /// something. Escape presses the one that cancels. With `staysOpen`, whoever
    /// shows the alert closes it, once what was typed in it is right.
    @discardableResult
    public func button(_ title: String, role: Role = .normal, staysOpen: Bool = false, action: @escaping () -> Void = {}) -> Alert {
        buttons.append((title, role, staysOpen, action))
        return self
    }

    /// Says something else, such as what was wrong, while it is open.
    public func setMessage(_ new: String) {
        guard new != message else { return }
        (message, text.text) = (new, new)
        body?.message = new
        text.setNeedsLayout()
    }
    /// Whether the first button can be pressed, and what it would do is not being done already.
    public func setReady(_ ready: Bool) { views.first?.isEnabled = ready }

    @discardableResult
    public func show(on window: Window? = nil) -> Window {
        if buttons.isEmpty { button(tr("OK")) }
        // A question that one has asked for oneself needs no sound.
        if style == .warning, buttons.count == 1 { Sound.alert() }
        let width = 280.0, inner = width - 40
        let symbol = AlertSymbol(style)
        let heading = Label(title, font: Font(size: 13, weight: 700), alignment: .center, maxLines: 0)
        heading.isHeading = true
        text.text = message
        // One that stays may have more to say later, and keeps its size.
        let words = Reserve(text, lines: buttons.contains(where: \.staysOpen) ? 2 : 0)
        words.isHidden = message.isEmpty && !buttons.contains(where: \.staysOpen)

        var close: () -> Void = {}
        views = buttons.enumerated().map { i, b -> Button in
            let button = Button(b.title, style: b.role == .destructive ? .destructive : i == 0 && b.role != .permission ? .prominent : .standard) { if !b.staysOpen { close() }; b.action() }
            button.isDefault = i == 0 && b.role != .destructive && b.role != .permission
            button.isCancel = b.role == .cancel || buttons.count == 1
            return button
        }
        // Two short ones side by side with the default last, others below each other.
        let fit = views.count == 2 && views.allSatisfy { $0.naturalSize().width <= (inner - 8) / 2 }
        let row = Stack(fit ? .horizontal : .vertical, spacing: 8, alignment: .fill, fit ? views.reversed() : views)
        if fit { for view in views { row.stretching(view) } }
        let content = AlertBody(self, Stack(.vertical, spacing: 8, insets: Insets(20), alignment: .fill, [symbol, heading, words] + (extra.map { [$0] } ?? []) + [row])
            .spacing(14, after: symbol).spacing(extra == nil ? 18 : 12, after: words.isHidden ? heading : words).spacing(18, after: extra ?? symbol, if: extra != nil))
        body = content
        let size = Size(width, content.naturalSize(forWidth: width).height.rounded(.up))
        let shown = Window(title: title, size: size, minimumSize: size, kind: window.map { .sheet(on: $0) } ?? .alert)
        shown.shouldClose = { false }
        close = { [unowned shown] in shown.close() }
        shown.content.addSubview(content)
        // The space bar must not destroy anything by accident either.
        func field(_ view: View) -> TextField? { view.isHidden ? nil : (view as? TextField).flatMap { $0.isEnabled ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first }
        // What is asked for can be typed at once.
        shown.focus(extra.flatMap(field) ?? views.first { !(buttons[0].role.isDestructive || buttons[0].role == .permission) || $0.isCancel } ?? views.first)
        return shown
    }

    private final class Reserve: View {
        private let label: Label, lines: Int
        init(_ label: Label, lines: Int) { (self.label, self.lines) = (label, lines); super.init(); addSubview(label) }
        override func naturalSize(forWidth width: Double? = nil) -> Size {
            let size = label.naturalSize(forWidth: width), least = lines == 0 ? 0 : TextLayout(Array(repeating: "X", count: lines).joined(separator: "\n"), font: Font(size: 12), color: theme.text, maxLines: 0, maxWidth: 100).height
            return Size(size.width, max(size.height, least))
        }
        override func layout() { label.frame = Rect(0, 0, bounds.width, label.naturalSize(forWidth: bounds.width).height) }
    }

    private final class AlertBody: View {
        private let stack: Stack
        private let label: String
        /// What is typed may change the alert for as long as it is open.
        private let alert: Alert
        private var asked: Double?
        var message: String { didSet { window?.accessibilityNeedsUpdate() } }
        init(_ alert: Alert, _ stack: Stack) {
            (self.alert, label, message, self.stack) = (alert, alert.title, alert.message, stack)
            super.init()
            addSubview(stack)
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
        override func layout() {
            if let superview { frame = superview.bounds }
            stack.frame = bounds
            // It grows and shrinks with what is asked for in it.
            let height = stack.naturalSize(forWidth: bounds.width).height.rounded(.up)
            if height != bounds.height, height != asked, bounds.width > 0, let window {
                asked = height
                Application.shared.loop.schedule(after: 0) { [weak self, weak window] in
                    guard let self, let window else { return }
                    window.resizeContent(to: Size(bounds.width, height))
                }
            } else if height == bounds.height { asked = nil }
            if case .alert = window?.kind {
                stack.layout()
                var holes: [Rect] = []
                for case let row as Stack in stack.subviews {
                    row.layout()
                    holes += row.subviews.map { Rect(row.frame.x + $0.frame.x, row.frame.y + $0.frame.y, $0.frame.width, $0.frame.height) }
                }
                window?.setAlertHoles(holes)
            }
        }
        override var accessibility: Accessibility? {
            var element = Accessibility(.alert, label: label)
            element.description = message
            return element
        }
    }

    private final class AlertSymbol: View {
        private let style: Style
        init(_ style: Style) { self.style = style; super.init() }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(64, 64) }
        /// As on the Mac, an alert shows the icon of the app it comes from.
        private var icon: Image? { style == .locked ? nil : AppIcon.image(pixels: Int((64 * pixelScale).rounded())) }
        // The same signs as in the icon theme.
        private static let circle = Shape("M50 10 A40 40 0 1 1 49.99 10 Z"), dot = Shape("M50 27.5 A5 5 0 1 1 49.99 27.5 Z"), stem = Shape("M50 47 V68")
        private static let triangle = Shape("M43.5 15.5 A7.5 7.5 0 0 1 56.5 15.5 L91 76 A7.5 7.5 0 0 1 84.5 87 H15.5 A7.5 7.5 0 0 1 9 76 Z")
        private static let shackle = Shape("M31 46 V31 A19 19 0 0 1 69 31 V46"), lock = Shape("M27 43 H73 A8 8 0 0 1 81 51 V82 A8 8 0 0 1 73 90 H27 A8 8 0 0 1 19 82 V51 A8 8 0 0 1 27 43 Z")
        private static let hole = Shape("M50 56 A6.5 6.5 0 0 1 53.6 67.9 L55 77 H45 L46.4 67.9 A6.5 6.5 0 0 1 50 56 Z")
        private static let bar = Shape("M50 37 V58"), point = Shape("M50 67.4 A4.6 4.6 0 1 1 49.99 67.4 Z")
        override func draw(_ canvas: Canvas) {
            if let icon {
                let r = Rect(((bounds.width - 64) / 2).rounded(), 0, 64, 64)
                canvas.draw(icon, in: r)
                // A warning has the sign of caution on the icon's corner.
                if style == .warning {
                    canvas.mapped(to: Rect(r.x + r.width - 30, r.y + r.height - 30, 32, 32), units: 100) {
                        // A white edge keeps it apart from the icon.
                        canvas.stroke(Self.triangle, width: 12, Color(1, 1, 1))
                        canvas.fill(Self.triangle, from: Color(hex: 0xFFD566), to: Color(hex: 0xF5A623))
                        canvas.stroke(Self.bar, width: 9, Color(hex: 0x5A3A05))
                        canvas.fill(Self.point, Color(hex: 0x5A3A05))
                    }
                }
                return
            }
            canvas.mapped(to: Rect((bounds.width - 60) / 2, 2, 60, 60), units: 100) {
                if style == .warning {
                    canvas.fill(Self.triangle, from: Color(hex: 0xFFD566), to: Color(hex: 0xF5A623))
                    canvas.stroke(Self.bar, width: 7.5, Color(hex: 0x5A3A05))
                    canvas.fill(Self.point, Color(hex: 0x5A3A05))
                } else if style == .locked {
                    canvas.stroke(Self.shackle, width: 9, Color(hex: 0x9AA0AD))
                    canvas.fill(Self.lock, from: Color(hex: 0xFFD566), to: Color(hex: 0xF0A01F))
                    canvas.fill(Self.hole, Color(hex: 0x5A3A05))
                } else {
                    canvas.fill(Self.circle, from: Color(hex: 0x93A4FF), to: Color(hex: 0x5A5FE0))
                    canvas.stroke(Self.stem, width: 8, Color(1, 1, 1))
                    canvas.fill(Self.dot, Color(1, 1, 1))
                }
            }
        }
    }
}

/// The icon of the running app, from the same files the Dock shows.
enum AppIcon {
    private static var known: [Int: Image] = [:]
    private static var file: String? = {
        let env = ProcessInfo.processInfo.environment
        let home = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        let shared = (env["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share").split(separator: ":").map(String.init)
        let name = Application.shared.iconName ?? "org.larkspur." + Application.shared.id
        for root in [home] + shared {
            for path in ["\(root)/icons/Larkspur/scalable/apps/\(name).svg", "\(root)/icons/hicolor/scalable/apps/\(name).svg", "\(root)/icons/hicolor/256x256/apps/\(name).png"]  // never shown
            where FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }()
    static func image(pixels: Int) -> Image? {
        if let image = known[pixels] { return image }
        guard let file, let image = Image(path: file, fitting: pixels, pixels) else { return nil }
        known[pixels] = image
        return image
    }
}
