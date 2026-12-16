import CWeb
import Foundation
@_spi(Shell) import LarkspurKit

/// Shows a page and lets the user work in it. One view can show one page after another,
/// as the window of a browser does with its tabs.
open class WebPageView: View, TextInputClient {
    public var page: WebPage? { didSet { if page !== oldValue { pageChanged(from: oldValue) } } }
    /// The place each picture is drawn into, for as long as WebKit uses it.
    static var sheets: [UnsafeMutableRawPointer: Sheet] = [:]
    private var shown: (sheet: Sheet, buffer: UnsafeMutableRawPointer)?, isNew = false
    private var fence: (file: Int32, damage: Rect?)?
    private var shape = CursorShape.arrow, buttons: UInt32 = 0, size = (0, 0, 0.0)
    /// The page is seen but not worked in, such as under a sheet.
    public var isAsleep = false { didSet { if isAsleep != oldValue { tellState() } } }

    public override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        clipsToBounds = true
    }
    deinit { dropFence(); page?.view = nil }

    private func pageChanged(from old: WebPage?) {
        // What it drew last and was not shown yet counts as shown, or it would wait for that forever.
        if let old, let buffer = shown?.buffer, isNew || fence != nil { cw_page_drawn(old.handle, buffer) }
        dropFence()
        if let old, old.view === self { old.view = nil; cw_page_show(old.handle, false, false, false) }
        // Its last picture comes back at once, instead of nothing until it draws again.
        (shown, isNew) = (page?.last.flatMap { last in Self.sheets[last].map { ($0, last) } }, false)
        page?.view = self
        size = (0, 0, 0)
        resize()
        tellState()
        textInputMoved(isOther: true)
        setNeedsDisplay()
    }

    // MARK: Pictures

    func take(_ p: cw_picture) {
        dropFence()
        let buffer = p.buffer!
        if Self.sheets[buffer] == nil {
            if let pixels = p.pixels {
                Self.sheets[buffer] = Sheet(width: Int(p.width), height: Int(p.height))
                Self.sheets[buffer]?.set(pixels, stride: p.stride)
            } else {
                let all = [p.planes.0, p.planes.1, p.planes.2, p.planes.3].prefix(Int(p.plane_count))
                Self.sheets[buffer] = Sheet(width: Int(p.width), height: Int(p.height), format: p.format, planes: all.map { .init(file: $0.fd, format: p.format, offset: $0.offset, pitch: $0.pitch, modifier: p.modifier) })
            }
        } else if let pixels = p.pixels { Self.sheets[buffer]?.set(pixels, stride: p.stride) }
        guard let sheet = Self.sheets[buffer] else { if p.fence >= 0 { close(p.fence) }; return }
        let isSame = shown.map { $0.sheet.width == sheet.width && $0.sheet.height == sheet.height } ?? false
        var damage: Rect?
        if isSame, p.damage_count > 0, let all = p.damage {
            let s = pixelScale
            damage = (0..<Int(p.damage_count)).map { Rect(Double(all[$0].0) / s, Double(all[$0].1) / s, Double(all[$0].2) / s, Double(all[$0].3) / s) }.reduce(Rect(0, 0, 0, 0)) { $0.union($1) }
        }
        shown = (sheet, buffer)
        page?.last = buffer
        guard p.fence >= 0 else { return isReady(damage) }
        // The chip is still drawing it. Often it is done by now.
        var file = pollfd(fd: p.fence, events: Int16(POLLIN), revents: 0)
        if poll(&file, 1, 0) > 0 { close(p.fence); return isReady(damage) }
        fence = (p.fence, damage)
        Application.shared.loop.whenReadable(p.fence) { [weak self] in
            guard let self, let damage = fence?.damage else { self?.dropFence(); self?.isReady(nil); return }
            dropFence()
            isReady(damage)
        }
    }
    private func dropFence() {
        guard let file = fence?.file else { return }
        Application.shared.loop.stopReading(file)
        close(file)
        fence = nil
    }
    private func isReady(_ damage: Rect?) {
        isNew = true
        if pinch?.isOver == true { pinch = nil; return setNeedsDisplay() }
        // Never nothing, as WebKit waits to hear that it was drawn.
        if let damage, damage.width > 0, damage.height > 0 { setNeedsDisplay(damage) } else { setNeedsDisplay() }
    }

    open override func draw(_ canvas: Canvas) {
        guard let shown, let page else { return canvas.fill(bounds, theme.windowBackground) }
        let s = pixelScale, w = Double(shown.sheet.width) / s, h = Double(shown.sheet.height) / s
        // While the window changes its size, the page is behind for a moment.
        if w < bounds.width - 0.5 || h < bounds.height - 0.5 { canvas.fill(bounds, page.color ?? theme.windowBackground) }
        if let pinch {
            let p = pinch.at, f = pinch.factor
            canvas.clipped(to: bounds) {
                canvas.fill(bounds, page.color ?? theme.windowBackground)
                canvas.draw(shown.sheet, in: Rect(p.x * (1 - f), p.y * (1 - f), w * f, h * f))
            }
        } else { canvas.draw(shown.sheet, in: Rect(0, 0, w, h)) }
        if isNew {
            isNew = false
            let buffer = shown.buffer, page = page
            // WebKit may begin the next one, but not in the middle of our drawing.
            Application.shared.loop.post { [weak page] in if let page { cw_page_drawn(page.handle, buffer) } }
        }
    }
    open override func layout() { resize() }

    // MARK: Two fingers apart

    /// The picture grows with the fingers; the page is laid out anew when they are lifted.
    private var pinch: (at: Point, factor: Double, isOver: Bool)?
    /// By how much the page shall be larger. Without this the page gets nothing of it.
    public var onMagnify: ((Double) -> Void)?
    open override func magnify(_ event: MagnifyEvent) -> Bool {
        guard onMagnify != nil, let page else { return false }
        switch event.phase {
        case .began: pinch = (event.location, 1, false)
        case .changed:
            guard let now = pinch else { return true }
            pinch = (now.at, min(5 / page.zoom, max(0.3 / page.zoom, event.scale)), false)
        case .cancelled: pinch = nil
        case .ended:
            guard let now = pinch, abs(now.factor - 1) > 0.04 else { pinch = nil; break }
            pinch?.isOver = true
            let old = page.zoom, new = old * now.factor
            onMagnify?(now.factor)
            // What was between the fingers stays there.
            page.run("scrollBy(\(now.at.x * (1 / old - 1 / new)), \(now.at.y * (1 / old - 1 / new)))")
            // Should nothing new come, such as on an empty page.
            Application.shared.loop.schedule(after: 0.5) { [weak self] in if let self, pinch?.isOver == true { pinch = nil; setNeedsDisplay() } }
        }
        setNeedsDisplay()
        return true
    }
    open override func themeChanged() { WebEngine.looksChanged(); setNeedsDisplay() }
    private func resize() {
        let new = (Int(bounds.width.rounded()), Int(bounds.height.rounded()), pixelScale)
        guard let page, new.0 > 0, new.1 > 0, new != size else { return }
        size = new
        cw_page_resize(page.handle, Int32(new.0), Int32(new.1), new.2)
        // The fastest one, as a page may be moved to it.
        if let screen = Application.shared.screens.max(by: { $0.rate < $1.rate }) { cw_set_screen(Int32(screen.pixels.width / new.2), Int32(screen.pixels.height / new.2), new.2, Int32(screen.rate * 1000)) }
    }

    // MARK: Attention

    private func tellState() {
        guard let page else { return }
        let isActive = window?.isActive ?? false
        cw_page_show(page.handle, window != nil && !isHidden, isActive, isFocused && isActive && !isAsleep)
    }
    open override var isHidden: Bool { didSet { if isHidden != oldValue { tellState() } } }
    open override func windowActivityChanged() { tellState() }
    open override func focusChanged() { tellState(); super.focusChanged() }
    open override var acceptsFocus: Bool { true }
    open override var takesFocusOnClick: Bool { true }

    // MARK: Mouse

    open override var acceptsMouse: Bool { true }
    open override var cursor: CursorShape { shape }
    func setCursor(_ name: String) {
        let new: CursorShape = switch name {
        case "pointer": .pointingHand
        case "text", "vertical-text": .text
        case "none": .hidden
        case "crosshair", "cell": .crosshair
        case "grab", "move", "all-scroll": .openHand
        case "grabbing": .closedHand
        case "ew-resize", "e-resize", "w-resize", "col-resize": .resizeHorizontal
        case "ns-resize", "n-resize", "s-resize", "row-resize": .resizeVertical
        case "nwse-resize", "nw-resize", "se-resize": .resizeDiagonalDown
        case "nesw-resize", "ne-resize", "sw-resize": .resizeDiagonalUp
        default: .arrow
        }
        if new != shape { shape = new; cursorChanged() }
    }
    private func mouse(_ what: cw_mouse, _ event: MouseEvent, button: Int32 = 0) {
        guard let page else { return }
        cw_page_mouse(page.handle, what, button, event.location.x, event.location.y, UInt32(event.modifiers.rawValue) | buttons, Int32(event.clickCount), EventLoop.now)
    }
    open override func mouseDown(_ event: MouseEvent) { buttons |= 256; mouse(CW_DOWN, event, button: 1) }
    open override func mouseDragged(_ event: MouseEvent) { mouse(CW_MOVE, event) }
    open override func mouseUp(_ event: MouseEvent) { buttons &= ~256; mouse(CW_UP, event, button: 1) }
    open override func mouseMoved(_ event: MouseEvent) { mouse(CW_MOVE, event) }
    open override func mouseExited() {
        guard let page else { return }
        cw_page_mouse(page.handle, CW_LEAVE_VIEW, 0, -1, -1, 0, 0, EventLoop.now)
    }
    open override func contextPressed(_ event: MouseEvent) -> Bool {
        window?.focus(self)
        mouse(CW_DOWN, event, button: 3)
        mouse(CW_UP, event, button: 3)
        return true
    }
    open override func otherButton(_ button: OtherButton, pressed: Bool, _ event: MouseEvent) -> Bool {
        switch button {
        case .middle: mouse(pressed ? CW_DOWN : CW_UP, event, button: 2)
        case .back: if pressed { page?.move(-1) }
        case .forward: if pressed { page?.move(1) }
        }
        return true
    }
    /// Sees what two fingers do before the page. From when it says true, they move something else.
    public var onSideways: (ScrollEvent) -> Bool = { _ in false }
    private var isSideways = false
    open override func scroll(_ event: ScrollEvent) -> Bool {
        guard let page, event.phase != .rested else { return page != nil }
        let was = isSideways
        isSideways = event.phase != .wheel && onSideways(event)
        if isSideways {
            // For the page, the fingers have left.
            if !was { cw_page_scroll(page.handle, event.location.x, event.location.y, 0, 0, true, true, UInt32(event.modifiers.rawValue), event.time) }
            if event.phase == .ended { isSideways = false }
            return true
        }
        let isTrackpad = event.phase != .wheel
        // WebKit counts the other way round: how the content moves.
        cw_page_scroll(page.handle, event.location.x, event.location.y, -event.delta.x, -event.delta.y, isTrackpad, event.phase == .ended, UInt32(event.modifiers.rawValue), event.time)
        return true
    }

    // MARK: Menus of pages

    func choose(_ options: [WebPage.Option], under rect: Rect, _ done: @escaping (Int?) -> Void) {
        var answer: Int?
        let items = options.enumerated().map { i, option in
            option.isGroup ? MenuItem(option.title, isEnabled: false, action: {}) : MenuItem(option.title, isEnabled: option.isEnabled, state: option.isChosen ? .on : .off) { answer = i }
        }
        open(Menu(items), under: rect, over: options.firstIndex(where: \.isChosen)) { Application.shared.loop.post { done(answer) } }
    }
    /// Opens a menu at something in the page, or with one of its items over it.
    public func open(_ menu: Menu, under rect: Rect, over item: Int? = nil, onClose: @escaping () -> Void = {}) {
        let anchor = View()
        anchor.frame = rect
        addSubview(anchor)
        let close = { anchor.removeFromSuperview(); onClose() }
        if let item { menu.open(over: anchor, item: item, textAt: 5, onClose: close) } else { menu.open(below: anchor, onClose: close) }
    }

    // MARK: Keyboard

    /// What our keys mean in a page, which knows only those of Linux.
    private static let commands: [(Key, Modifiers, String)] = [
        (.left, .command, "MoveToBeginningOfLine"), (.right, .command, "MoveToEndOfLine"), (.up, .command, "MoveToBeginningOfDocument"), (.down, .command, "MoveToEndOfDocument"),
        (.left, [.command, .shift], "MoveToBeginningOfLineAndModifySelection"), (.right, [.command, .shift], "MoveToEndOfLineAndModifySelection"),
        (.up, [.command, .shift], "MoveToBeginningOfDocumentAndModifySelection"), (.down, [.command, .shift], "MoveToEndOfDocumentAndModifySelection"),
        (.left, .option, "MoveWordLeft"), (.right, .option, "MoveWordRight"), (.left, [.option, .shift], "MoveWordLeftAndModifySelection"), (.right, [.option, .shift], "MoveWordRightAndModifySelection"),
        (.deleteBackward, .command, "DeleteToBeginningOfLine"), (.deleteBackward, .option, "DeleteWordBackward"), (.deleteForward, .option, "DeleteWordForward"),
    ]
    /// The page fills the screen, until Escape.
    public var isFullscreen = false
    open override func keyDown(_ event: KeyEvent) -> Bool {
        guard let page else { return false }
        if isFullscreen, event.key == .escape { page.leaveFullscreen(); return true }
        if takesText, let command = Self.commands.first(where: { $0.0 == event.key && $0.1 == event.modifiers }) { page.command(command.2); return true }
        // Composed from several keys; the last one alone would be another letter.
        if takesText, event.modifiers.isDisjoint(with: [.command, .control]), !event.characters.isEmpty, !Self.isPlain(event) { insertText(event.characters); return true }
        cw_page_key(page.handle, true, event.code, event.symbol, UInt32(event.modifiers.rawValue) | buttons, EventLoop.now)
        return true
    }
    open override func keyUp(_ event: KeyEvent) {
        guard let page else { return }
        cw_page_key(page.handle, false, event.code, event.symbol, UInt32(event.modifiers.rawValue) | buttons, EventLoop.now)
    }
    /// Whether the key alone types this.
    private static func isPlain(_ event: KeyEvent) -> Bool {
        guard let only = event.characters.unicodeScalars.first, event.characters.unicodeScalars.count == 1 else { return false }
        return cw_symbol_is(event.symbol, only.value)
    }

    open override func canPerform(_ command: EditCommand) -> Bool { page != nil && Self.names[command] != nil }
    open override func perform(_ command: EditCommand) { if let name = Self.names[command] { page?.command(name) } }
    private static let names: [EditCommand: String] = [.undo: "Undo", .redo: "Redo", .cut: "Cut", .copy: "Copy", .paste: "Paste", .selectAll: "SelectAll"]

    // MARK: Input methods

    private var kind = (false, false)
    func typingChanged() {
        guard let page else { return }
        let now = cw_page_typing(page.handle), new = (now.is_typing, now.is_secret)
        defer { kind = new }
        textInputMoved(isOther: new != kind)
    }
    private var typing: cw_typing? { page.map { cw_page_typing($0.handle) } }
    public var takesText: Bool { typing?.is_typing ?? false }
    public var isSecureEntry: Bool { typing?.is_secret ?? false }
    public func insertText(_ string: String) { if let page { cw_page_type(page.handle, string) } }
    public func setMarkedText(_ string: String, caret: Int?) {
        guard let page else { return }
        let before = caret.map { String(decoding: Array(string.utf16.prefix($0)), as: UTF16.self).unicodeScalars.count } ?? string.unicodeScalars.count
        cw_page_mark(page.handle, string.isEmpty ? nil : string, Int32(before))
    }
    public func deleteSurrounding(bytesBefore: Int, bytesAfter: Int) {
        guard let page, let t = typing, let raw = t.text else { return }
        let all = Array(String(cString: raw).utf8), caret = min(Int(t.caret), all.count)
        let before = String(decoding: all[max(0, caret - bytesBefore)..<caret], as: UTF8.self).unicodeScalars.count
        let after = String(decoding: all[caret..<min(all.count, caret + bytesAfter)], as: UTF8.self).unicodeScalars.count
        cw_page_delete_around(page.handle, Int32(before), Int32(after))
    }
    public var textForInputMethod: (text: String, caret: Int, anchor: Int)? {
        guard let t = typing, t.is_typing, !t.is_secret, let raw = t.text else { return nil }
        let text = String(cString: raw), all = Array(text.utf8)
        func place(_ bytes: UInt32) -> Int { String(decoding: all.prefix(Int(bytes)), as: UTF8.self).utf16.count }
        return (text, place(t.caret), place(t.anchor))
    }
    public var caretRect: Rect { typing.map { Rect($0.x, $0.y, $0.width, $0.height) } ?? Rect(0, 0, 0, 0) }

    open override var accessibility: Accessibility? { Accessibility(.group, label: page?.title ?? tr("Web Page")) }
}
