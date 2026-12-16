import Foundation
@_spi(Shell) import LarkspurKit

/// Shows where a tab is, in the middle of the toolbar. After a click, or Command-L, it takes
/// an address or words to search for.
final class AddressField: View {
    struct State: Equatable {
        var address = "", isLoading = false, isBad = false, progress = 0.0
        var isPrivate = false, canRead = false, isReading = false
        /// A light page while the system is dark, which can be shown dark; or one that is.
        var canDarken = false, isDarkened = false
        /// How many pop-up windows were kept back.
        var popUps = 0
    }
    var state = State() { didSet { if state != oldValue { stateChanged(from: oldValue) } } }
    /// Return was pressed, with the modifiers of that key.
    var onGo: (String, Modifiers) -> Void = { _, _ in }
    var onReload: (_ all: Bool) -> Void = { _ in }, onStop: () -> Void = {}
    var pageMenu: () -> Menu = { Menu([]) }, siteInfo: (View) -> Void = { _ in }
    /// While something is written: what to propose, and which of them the arrow keys chose.
    var onChange: (String) -> Void = { _ in }, onMove: (Int) -> String? = { _ in nil }, onLeave: () -> Void = {}, onRead: () -> Void = {}, onDark: () -> Void = {}
    /// What to offer for the pop-up windows that were kept back, below the button that shows them.
    var popUpMenu: () -> Menu = { Menu([]) }
    private let field = TextField(placeholder: tr("Search or enter website name"), isPlain: true)
    private let reload: Small, page: Small, lock: Small, read: Small, dark = Small(.moon, tr("Use Dark Mode on This Site")), popUps = Small(PopUps.symbol, tr("Pop-up Window Blocked"))
    private var ring = Spring(0, response: 0.2, damping: 1), bar = Spring(0, response: 0.35, damping: 1), barOpacity = Spring(0, response: 0.3, damping: 1)
    private var isHovered = false { didSet { setNeedsDisplay() } }
    private(set) var isEditing = false
    /// What the user wrote, without what was added for them.
    private(set) var written = ""
    private var isShorter = false
    /// The whole of what the user may mean, if it begins as they wrote.
    func complete(_ whole: String?) {
        guard let whole, !isShorter, whole.hasPrefix(field.text) else { return }
        field.propose(String(whole.dropFirst(field.text.count)))
    }

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        (reload, page, lock, read) = (Small(.redo, tr("Reload")), Small(.letters, tr("Page Menu")), Small(.lock, tr("Connection")), Small(.document, tr("Show Reader")))
        super.init(frame: frame)
        for v in [field, reload, page, lock, read, dark, popUps] as [View] { addSubview(v) }
        popUps.action = { [unowned self] in popUpMenu().open(below: popUps) }
        dark.action = { [unowned self] in onDark() }
        reload.action = { [unowned self] in if state.isLoading { onStop() } else { onReload(Application.shared.modifiers.contains(.shift)) } }
        page.action = { [unowned self] in pageMenu().open(below: page) }
        read.action = { [unowned self] in onRead() }
        lock.action = { [unowned self] in siteInfo(lock) }
        field.isHidden = true
        field.onChange = { [unowned self] in
            // Nothing is added to what was made shorter.
            isShorter = $0.count < written.count || $0 == written
            written = $0
            onChange($0)
        }
        field.onSubmit = { [unowned self] text in finish(text); return true }
        field.onCancel = { [unowned self] in leave(); return true }
        field.onKey = { [unowned self] event in
            switch (event.key, event.modifiers) {
            case (.down, []), (.up, []):
                if let text = onMove(event.key == .down ? 1 : -1) { field.text = text; field.selectAll() } else { field.text = written }
                return true
            case (.returnKey, _) where !event.modifiers.isEmpty: finish(field.text, event.modifiers); return true
            default: return false
            }
        }
        field.onFocus = { [unowned self] has in
            ring.target = has ? 1 : 0
            if !has, isEditing { Application.shared.loop.post { [weak self] in if let self, isEditing, !field.isFocused { leave(keepsFocus: true) } } }
            setNeedsDisplay()
        }
        stateChanged(from: state)
    }

    func edit() {
        if !isEditing {
            isEditing = true
            written = Address.long(state.address)
            field.text = written
            field.isHidden = false
            for v in [reload, page, lock, read, dark, popUps] { v.isHidden = true }
            setNeedsLayout(); setNeedsDisplay()
        }
        window?.focus(field)
        field.selectAll()
    }
    private func finish(_ text: String, _ modifiers: Modifiers = []) {
        leave()
        onGo(text, modifiers)
    }
    func leave(keepsFocus: Bool = false) {
        guard isEditing else { return }
        isEditing = false
        field.isHidden = true
        stateChanged(from: nil)
        onLeave()
    }

    private func stateChanged(from old: State?) {
        let isPage = !state.address.isEmpty
        reload.isHidden = isEditing || !isPage && !state.isLoading
        page.isHidden = isEditing || !isPage
        read.isHidden = isEditing || !isPage || !(state.canRead || state.isReading)
        (read.isOn, read.label) = (state.isReading, state.isReading ? tr("Hide Reader") : tr("Show Reader"))
        dark.isHidden = isEditing || !isPage || !(state.canDarken || state.isDarkened)
        (dark.isOn, dark.label) = (state.isDarkened, state.isDarkened ? tr("Show This Site Light") : tr("Use Dark Mode on This Site"))
        popUps.isHidden = isEditing || !isPage || state.popUps == 0
        popUps.label = tr("\(state.popUps) Pop-up Windows Blocked", one: "Pop-up Window Blocked", count: state.popUps)
        lock.isHidden = isEditing || !isPage || Address.isSecure(state.address) && !state.isBad || state.address.hasPrefix("file:")
        (reload.symbol, reload.label) = state.isLoading ? (.cross, tr("Stop")) : (.redo, tr("Reload"))
        lock.symbol = state.isBad ? .warning : .info
        lock.label = state.isBad ? tr("Not Secure") : tr("Connection Not Protected")
        if old?.isLoading != state.isLoading {
            if state.isLoading { bar = Spring(0.05, response: 0.35, damping: 1); barOpacity = Spring(1, response: 0.3, damping: 1) } else { bar.target = 1; barOpacity.target = 0 }
        }
        if state.isLoading { bar.target = max(bar.target, min(0.97, state.progress)) }
        setNeedsLayout(); setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }

    override func naturalSize(forWidth width: Double?) -> Size {
        let room = window?.content.bounds.width ?? 900
        return Size(min(640, max(150, room * 0.46)).rounded(), 32)
    }
    override func layout() {
        let h = bounds.height, w = bounds.width
        field.frame = Rect(12, 1, max(0, w - 24), h - 2)
        page.frame = Rect(3, 2, 30, h - 4)
        read.frame = Rect(33, 2, 28, h - 4)
        reload.frame = Rect(w - 33, 2, 30, h - 4)
        dark.frame = Rect(w - 61, 2, 28, h - 4)
        popUps.frame = Rect(dark.isHidden ? w - 61 : w - 89, 2, 28, h - 4)
        let text = min(textWidth, w - side * 2)
        lock.frame = Rect(max(side - 18, (w - text) / 2 - 26), 4, 24, h - 8)
    }
    /// What the buttons need at both ends.
    private var side: Double { !popUps.isHidden && !dark.isHidden ? 92 : read.isHidden && dark.isHidden && popUps.isHidden ? 50 : 64 }
    private var shownName: String { state.address.isEmpty ? tr("Search or enter website name") : Address.short(state.address) }
    private static let font = Font(size: 13, weight: 450)
    private var textWidth: Double { TextLayout(control: shownName, font: Self.font, color: theme.text).width }
    override func animate(by dt: Double) -> Bool {
        var moves = false
        for path in [\AddressField.ring, \.bar, \.barOpacity] where !self[keyPath: path].isSettled { self[keyPath: path].advance(by: dt); moves = true }
        if moves { setNeedsDisplay() }
        return moves
    }

    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape { .text }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func mouseDown(_ event: MouseEvent) { edit() }
    override var drawingOutset: Double { 4 }
    override var accessibility: Accessibility? {
        guard !isEditing else { return Accessibility(.group, label: tr("Address")) }
        var a = Accessibility(.button, label: tr("Address"), value: shownName)
        a.actions = [.press]
        return a
    }
    override func accessibilityPress() { edit() }

    override func draw(_ canvas: Canvas) {
        let isActive = window?.isActive == true, round = bounds.height / 2
        canvas.fill(bounds, radius: round, isEditing ? theme.fieldBackground : theme.text.opacity(isHovered ? 0.09 : isActive ? 0.065 : 0.04))
        canvas.stroke(bounds.insetBy(0.5), radius: round - 0.5, width: 1, theme.text.opacity(0.07))
        if !isEditing {
            let room = bounds.width - side * 2
            if room > 0 {
                let text = TextLayout(control: shownName, font: Self.font, color: state.address.isEmpty || !isActive ? theme.secondaryText : theme.text, maxWidth: room)
                canvas.draw(text, at: Point(max(side, (bounds.width - text.width) / 2), ((bounds.height - text.height) / 2).rounded()))
            }
        }
        if barOpacity.value > 0.01 {
            canvas.clipped(to: bounds, radius: round) { canvas.fill(Rect(0, bounds.height - 2.5, bounds.width * bar.value, 2.5), theme.accent.opacity(barOpacity.value)) }
        }
        if ring.value > 0.001 {
            let reach = 3 * ring.value
            canvas.stroke(bounds.insetBy(-reach), radius: round + reach, width: reach, theme.accent.opacity(0.5 * ring.value))
        }
    }

    /// A button within the field.
    final class Small: View {
        var symbol: Symbol { didSet { setNeedsDisplay() } }
        var label: String { didSet { window?.accessibilityNeedsUpdate() } }
        var action: () -> Void = {}
        var isOn = false { didSet { setNeedsDisplay() } }
        private var isHovered = false { didSet { setNeedsDisplay() } }
        private var isPressed = false { didSet { setNeedsDisplay() } }
        init(_ symbol: Symbol, _ label: String) { (self.symbol, self.label) = (symbol, label); super.init() }
        override var acceptsMouse: Bool { true }
        override var cursor: CursorShape { .arrow }
        override func mouseEntered() { isHovered = true }
        override func mouseExited() { isHovered = false }
        override func mouseDown(_ event: MouseEvent) { isPressed = true }
        override func mouseUp(_ event: MouseEvent) { isPressed = false; if bounds.contains(event.location) { action() } }
        override var accessibility: Accessibility? { var a = Accessibility(.button, label: label); a.actions = [.press]; return a }
        override func accessibilityPress() { action() }
        override func draw(_ canvas: Canvas) {
            if isHovered || isPressed { canvas.fill(bounds, radius: bounds.height / 2, theme.text.opacity(isPressed ? 0.14 : 0.07)) }
            canvas.draw(symbol, in: bounds, size: 16, isOn ? theme.accent : theme.text.opacity(window?.isActive == true ? 0.72 : 0.4))
        }
    }
}
