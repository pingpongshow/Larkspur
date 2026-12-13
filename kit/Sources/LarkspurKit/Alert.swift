import Foundation

/// Asks or tells something that cannot wait, on a window or by itself.
public final class Alert {
    public enum Role: Sendable {
        case normal, cancel, destructive
        var isDestructive: Bool { self == .destructive }
    }
    public enum Style: Sendable { case message, warning }

    public let title: String, message: String
    public let style: Style
    private var buttons: [(title: String, role: Role, action: () -> Void)] = []
    private var strong: Alert?

    public init(_ title: String, message: String = "", style: Style = .message) {
        self.title = title; self.message = message; self.style = style
    }

    /// The first one is the default, which Return presses, unless it destroys
    /// something. Escape presses the one that cancels.
    @discardableResult
    public func button(_ title: String, role: Role = .normal, action: @escaping () -> Void = {}) -> Alert {
        buttons.append((title, role, action))
        return self
    }

    @discardableResult
    public func show(on window: Window? = nil) -> Window {
        if buttons.isEmpty { button("OK") }
        let width = 280.0, inner = width - 40
        let symbol = AlertSymbol(style)
        let heading = Label(title, font: Font(size: 13, weight: 700), alignment: .center, maxLines: 0)
        heading.isHeading = true
        let text = Label(message, font: Font(size: 12), alignment: .center, maxLines: 0)
        text.isHidden = message.isEmpty

        var close: () -> Void = {}
        let views = buttons.enumerated().map { i, b -> Button in
            let button = Button(b.title, style: b.role == .destructive ? .destructive : i == 0 ? .prominent : .standard) { close(); b.action() }
            button.isDefault = i == 0 && b.role != .destructive
            button.isCancel = b.role == .cancel || buttons.count == 1
            return button
        }
        // Two short ones side by side with the default last, others below each other.
        let fit = views.count == 2 && views.allSatisfy { $0.naturalSize().width <= (inner - 8) / 2 }
        let row = Stack(fit ? .horizontal : .vertical, spacing: 8, alignment: .fill, fit ? views.reversed() : views)
        if fit { for view in views { row.stretching(view) } }
        let content = AlertBody(self, Stack(.vertical, spacing: 8, insets: Insets(20), alignment: .fill, [symbol, heading, text, row])
            .spacing(14, after: symbol).spacing(18, after: message.isEmpty ? heading : text))
        let size = Size(width, content.naturalSize(forWidth: width).height.rounded(.up))
        let shown = Window(title: title, size: size, minimumSize: size, kind: window.map { .sheet(on: $0) } ?? .alert)
        shown.shouldClose = { false }
        close = { [unowned shown] in shown.close() }
        shown.content.addSubview(content)
        // The space bar must not destroy anything by accident either.
        shown.focus(views.first { !buttons[0].role.isDestructive || $0.isCancel } ?? views.first)
        return shown
    }

    private final class AlertBody: View {
        private let stack: Stack
        private let label: String, message: String
        init(_ alert: Alert, _ stack: Stack) {
            (label, message, self.stack) = (alert.title, alert.message, stack)
            super.init()
            addSubview(stack)
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
        override func layout() {
            if let superview { frame = superview.bounds }
            stack.frame = bounds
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
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(48, 48) }
        override func draw(_ canvas: Canvas) {
            let r = Rect((bounds.width - 48) / 2, 0, 48, 48)
            canvas.fill(r, radius: 11, style == .warning ? Color(hex: 0xE5AE38) : theme.accent)
            if style == .warning { return canvas.draw(.warning, in: r, size: 36, weight: 2.4, Color(1, 1, 1)) }
            canvas.fill(Rect(r.x + 21.5, 12, 5, 5), radius: 2.5, Color(1, 1, 1))
            canvas.fill(Rect(r.x + 22, 20, 4, 17), radius: 2, Color(1, 1, 1))
        }
    }
}
