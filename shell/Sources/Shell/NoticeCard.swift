import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One notification, as a banner or among all the others.
final class NoticeCard: Control {
    /// Around it, for the button that closes it.
    static let margin = 6.0
    private static let icon = 38.0, left = 12.0, start = 62.0, right = 14.0
    private(set) var notice: Notice
    private let isBanner: Bool, scale: Double
    private let background: MaterialView?, content = Content()
    private let title = Label("", font: Font(size: 13, weight: 600)), text = Label("", font: Font(size: 13)), time = Label("", font: Font(size: 11.5), isSecondary: true)
    private let close: CloseButton
    private var buttons: [Button] = [], field: TextField?
    private var image: Image?
    private var isUnderMouse = false
    private(set) var isReplying = false
    /// How far it was pushed aside.
    private var push = Spring(0, response: 0.3, damping: 0.9), drag: (start: Double, last: Double, speed: Double, hasMoved: Bool)?
    /// Its height changed.
    var onResize: () -> Void = {}
    /// The mouse is at it, or it is in use otherwise, so it must not go.
    var onHold: (Bool) -> Void = { _ in }
    var onReply: (TextField) -> Void = { _ in }
    var onDismiss: () -> Void = {}

    init(_ notice: Notice, isBanner: Bool, scale: Double) {
        (self.notice, self.isBanner, self.scale) = (notice, isBanner, scale)
        background = isBanner ? MaterialView(.menu) : nil
        close = CloseButton()
        super.init()
        if let background { background.cornerRadius = Self.radius; addSubview(background) }
        content.clipsToBounds = true
        content.drawing = { [unowned self] in drawContent($0) }
        addSubview(content)
        for label in [title, text, time] { content.addSubview(label); label.isAccessibilityHidden = true }
        addSubview(close)
        close.isHidden = true
        close.action = { [unowned self] in onDismiss() }
        update(notice)
    }
    private static let radius = 16.0
    override var ringRadius: Double { Self.radius }
    override var ringRect: Rect { body }
    private var body: Rect { Rect(Self.margin + push.value, Self.margin, bounds.width - 2 * Self.margin, bounds.height - 2 * Self.margin) }
    /// What the mouse meets, in the coordinates of its parent.
    var area: Rect { Rect(frame.x + max(0, push.value), frame.y, frame.width - abs(push.value), frame.height) }

    func update(_ new: Notice) {
        notice = new
        (title.text, text.text) = (new.title, new.body)
        text.isHidden = new.body.isEmpty
        tick()
        let pixels = Int((Self.icon * scale).rounded())
        image = Icons.shared.image(new.subject, pixels: pixels) { [weak self] in self?.image = $0; self?.content.setNeedsDisplay() } ?? image
        buttons.forEach { $0.removeFromSuperview() }
        buttons = new.buttons.map { action in Button(action.title) { [unowned self] in Notifications.shared.choose(notice, action) } }
        if let reply = new.reply, !isReplying { buttons.append(Button(reply.title.isEmpty ? "Reply" : reply.title) { [unowned self] in startReply() }) }
        buttons.forEach(content.addSubview)
        updateExpansion()
        setNeedsLayout()
        setNeedsDisplay()
        content.setNeedsDisplay()
    }
    /// How long ago it was.
    func tick() { time.text = isBanner ? "" : Self.ago(notice.date) }
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let format = DateFormatter()
        format.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(date, inSameDayAs: now) ? "jmm" : minutes < 6 * 24 * 60 ? "EEEjmm" : "dMMM")
        return format.string(from: date)
    }

    // MARK: Size

    private var isExpanded: Bool { !isBanner || isUnderMouse || isReplying || notice.stays || buttons.contains(where: \.isFocused) || isFocused }
    private func updateExpansion() {
        text.maxLines = !isBanner ? 4 : isExpanded ? 8 : 2
        for button in buttons { button.isHidden = !isExpanded || isReplying }
        onResize()
        setNeedsLayout()
    }
    private func textWidth(_ width: Double) -> Double { width - 2 * Self.margin - Self.start - Self.right - (notice.picture == nil ? 0 : Self.icon + 10) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let width = width ?? 360
        var height = 11 + 18.0
        if !notice.body.isEmpty { height += 1 + text.naturalSize(forWidth: textWidth(width)).height }
        if notice.progress != nil { height += 14 }
        height = max(height, 11 + Self.icon) + 12
        if buttons.contains(where: { !$0.isHidden }) || isReplying { height += 36 }
        return Size(width, height.rounded(.up) + 2 * Self.margin)
    }
    private var rowTop: Double { naturalSize(forWidth: bounds.width).height - 2 * Self.margin - 40 }
    private func place(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Rect {
        Rect(Theme.isRightToLeft ? bounds.width - 2 * Self.margin - x - w : x, y, w, h)
    }

    override func layout() {
        background?.frame = body
        content.frame = body
        let width = textWidth(bounds.width), timeWidth = time.text.isEmpty ? 0 : time.naturalSize().width.rounded(.up) + 1
        // Alone it is level with the middle of the icon.
        let top = text.isHidden && notice.progress == nil ? 21.0 : 11
        title.frame = place(Self.start, top, max(0, width - (timeWidth > 0 ? timeWidth + 8 : 0)), 18)
        time.frame = place(Self.start + width - timeWidth, top + 1, timeWidth, 16)
        text.frame = place(Self.start, 30, width, text.isHidden ? 0 : text.naturalSize(forWidth: width).height)
        close.frame = Theme.isRightToLeft ? Rect(body.x + body.width - 16, 0, 22, 22) : Rect(body.x - Self.margin, 0, 22, 22)
        let shown = buttons.filter { !$0.isHidden }
        let room = bounds.width - 2 * Self.margin - Self.start - Self.right, each = (room - 8 * Double(max(0, shown.count - 1))) / Double(max(1, shown.count))
        for (i, button) in shown.enumerated() { button.frame = place(Self.start + Double(i) * (each + 8), rowTop, each, 28) }
        field?.frame = place(Self.start, rowTop, room, 28)
    }

    override func draw(_ canvas: Canvas) {
        if !isBanner {
            canvas.fill(body, radius: Self.radius, theme.text.opacity(isUnderMouse ? 0.10 : 0.065))
        }
        drawFocusRing(canvas)
    }

    /// Above the glass of a banner.
    private func drawContent(_ canvas: Canvas) {
        if let image { canvas.draw(image, in: place(Self.left, 11, Self.icon, Self.icon)) }
        if let picture = notice.picture {
            let fit = min(Self.icon / Double(picture.width), Self.icon / Double(picture.height)), w = Double(picture.width) * fit, h = Double(picture.height) * fit
            let r = place(bounds.width - 2 * Self.margin - Self.right - (Self.icon + w) / 2, (time.text.isEmpty ? 11 : 32) + (Self.icon - h) / 2, w, h)
            canvas.draw(picture, in: r, radius: 6)
        }
        if let progress = notice.progress {
            let width = textWidth(bounds.width), y = 30 + (text.isHidden ? 0 : text.frame.height) + 6, bar = place(Self.start, y, width, 5)
            canvas.fill(bar, radius: 2.5, theme.track)
            let done = width * progress
            if done > 0 { canvas.fill(Rect(Theme.isRightToLeft ? bar.x + width - done : bar.x, y, max(5, done), 5), radius: 2.5, theme.accent) }
        }
    }
    private final class Content: View {
        var drawing: (Canvas) -> Void = { _ in }
        override func draw(_ canvas: Canvas) { drawing(canvas) }
    }

    // MARK: Answering

    private func startReply() {
        guard !isReplying else { return }
        let field = TextField(placeholder: "Reply")
        isReplying = true
        self.field = field
        field.accessibilityLabel = "Reply"
        field.onSubmit = { [unowned self] text in
            if !text.isEmpty { Notifications.shared.reply(notice, text) }
            return true
        }
        field.onCancel = { [unowned self] in endReply(); return true }
        content.addSubview(field)
        updateExpansion()
        onHold(true)
        onReply(field)
    }
    func endReply() {
        guard isReplying else { return }
        isReplying = false
        field?.removeFromSuperview()
        field = nil
        update(notice)
        onHold(isUnderMouse)
    }

    // MARK: Use

    override func mouseInside(_ isInside: Bool) {
        isUnderMouse = isInside
        close.isHidden = !isInside
        updateExpansion()
        setNeedsDisplay()
        onHold(isInside || isReplying)
    }
    override func focusChanged() { super.focusChanged(); updateExpansion() }
    override func mouseDown(_ event: MouseEvent) {
        let x = convertToWindow(event.location).x
        drag = (x, x, 0, false)
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard var drag else { return }
        let x = convertToWindow(event.location).x
        (drag.speed, drag.last) = (0.6 * drag.speed + 0.4 * (x - drag.last), x)
        if abs(x - drag.start) > 5 { drag.hasMoved = true }
        self.drag = drag
        if drag.hasMoved { push(to: x - drag.start) }
    }
    override func mouseUp(_ event: MouseEvent) {
        defer { drag = nil }
        guard let drag else { return }
        if drag.hasMoved { letGo(drag.speed * 8) } else if bounds.contains(event.location) { Notifications.shared.choose(notice) }
    }
    /// Easily to the edge of the screen, and hardly the other way.
    private func push(to x: Double) {
        let out = Theme.isRightToLeft ? -x : x
        push = Spring((out > 0 ? out : out / 6) * (Theme.isRightToLeft ? -1 : 1), response: 0.3, damping: 0.9)
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func letGo(_ ahead: Double) {
        let out = (push.value + ahead) * (Theme.isRightToLeft ? -1 : 1)
        if out > bounds.width * 0.35 { return onDismiss() }
        push.target = 0
        setNeedsDisplay()
    }
    private var swipe: Double?
    override func scroll(_ event: ScrollEvent) -> Bool {
        switch event.phase {
        case .began:
            guard abs(event.delta.x) > abs(event.delta.y) else { swipe = nil; return false }
            swipe = push.value - event.delta.x
        case .changed:
            guard let now = swipe else { return false }
            swipe = now - event.delta.x
        case .ended:
            guard swipe != nil else { return false }
            swipe = nil
            letGo(0)
            return true
        default: return false
        }
        push(to: swipe ?? 0)
        return true
    }
    override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !push.isSettled else { return ring }
        push.advance(by: dt)
        setNeedsLayout()
        setNeedsDisplay()
        return ring || !push.isSettled
    }
    override func menu(for event: MouseEvent) -> Menu? { Notifications.shared.menu(for: notice) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .space, .returnKey: if !event.isRepeat { Notifications.shared.choose(notice) }
        case .deleteBackward, .deleteForward: onDismiss()
        default: return false
        }
        return true
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.listItem, label: notice.appName == notice.title ? notice.title : "\(notice.appName), \(notice.title)")
        out.description = [notice.body, time.text].filter { !$0.isEmpty }.joined(separator: ", ")
        out.actions = [.press]
        return out
    }
    override func accessibilityPress() { Notifications.shared.choose(notice) }

    /// A small round cross at its corner.
    final class CloseButton: PressControl {
        var action: () -> Void = {}
        override func press() { action() }
        override var acceptsFocus: Bool { false }
        override func draw(_ canvas: Canvas) {
            let r = bounds.insetBy(1)
            canvas.shadow(r.offsetBy(0, 1), radius: r.width / 2, blur: 3, Color(0, 0, 0, 0.25))
            canvas.fill(r, radius: r.width / 2, pressed(theme.controlBackground))
            canvas.stroke(r, radius: r.width / 2, width: 0.5, theme.fieldBorder)
            canvas.draw(.cross, in: r, size: 13, weight: 1.4, theme.text.opacity(0.8))
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: "Close")
            out.actions = [.press]
            return out
        }
    }
}
