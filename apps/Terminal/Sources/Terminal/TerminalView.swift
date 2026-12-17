import CTerminal
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The lines of a terminal, as tall as all of them together. It lies in a
/// scroll view, at whose end the screen is that programs write to.
final class TerminalView: View, TextInputClient {
    let engine: Engine
    private(set) var font: GridFont
    private var colors = TerminalSettings.now.colors
    /// Keys that are typed go to the program; the window sees them first.
    var onInput: () -> Void = {}
    var onMenu: () -> Menu? = { nil }
    static let inset = 6.0

    private unowned(unsafe) var scroller: ScrollView!
    private var visible = Rect(0, 0, 0, 0)
    private var dropped: UInt64 = 0, history = 0, isSized = false
    /// The upper part of a split pane, as on the Mac: it shows the same terminal and scrolls by
    /// itself, but the size of the screen is that of the lower part.
    let isFollower: Bool

    init(_ engine: Engine, isFollower: Bool = false) {
        self.engine = engine
        self.isFollower = isFollower
        font = Self.makeFont(scale: 1)
        super.init()
    }
    func attach(to scroller: ScrollView) { self.scroller = scroller }
    var enclosingScroller: ScrollView { scroller }

    private static func makeFont(scale: Double) -> GridFont {
        let now = TerminalSettings.now
        return GridFont(family: now.font, size: now.size, scale: scale) ?? GridFont(family: "monospace", size: now.size, scale: scale)!
    }
    /// The room that a number of characters need.
    static func size(columns: Int, lines: Int, scale: Double) -> Size {
        let cell = makeFont(scale: scale).cell
        return Size((Double(columns) * cell.width + 2 * inset).rounded(.up), (Double(lines) * cell.height + 2 * inset).rounded(.up))
    }

    // MARK: Place

    private var cell: Size { font.cell }
    private func top(_ line: Int) -> Double { Self.inset + Double(line + history) * cell.height }
    private func rect(_ line: Int, _ columns: Range<Int>) -> Rect {
        Rect(Self.inset + Double(columns.lowerBound) * cell.width, top(line), Double(columns.count) * cell.width, cell.height)
    }
    /// The character at a point, or the closest one.
    private func place(_ p: Point) -> Engine.Place {
        let line = Int(((p.y - Self.inset) / cell.height).rounded(.down)) - history, x = (p.x - Self.inset) / cell.width
        if line < -history { return .init(line: -history, column: 0, after: false) }
        if line >= engine.lines { return .init(line: engine.lines - 1, column: engine.columns - 1, after: true) }
        let column = max(0, min(engine.columns - 1, Int(x.rounded(.down))))
        return .init(line: line, column: column, after: x - Double(column) > 0.5)
    }
    /// The screen with its edges: as high as the pane, except in the upper part of a split.
    private var screenHeight: Double { isFollower ? Double(engine.lines) * cell.height + 2 * Self.inset : scroller.bounds.height }
    private var endOffset: Double { max(0, Double(history) * cell.height + screenHeight - scroller.bounds.height) }
    var isAtEnd: Bool { scroller.offset.y >= endOffset - 1 }
    func scrollToEnd(animated: Bool = false) { scroller.scroll(to: Point(0, endOffset), animated: animated) }

    override func naturalSize(forWidth width: Double? = nil) -> Size {
        // The history is all that can be scrolled.
        Size(width ?? 100, Double(history) * cell.height + screenHeight)
    }

    /// Fits the screen to the window, with the font for the display it is on.
    func fit() {
        guard scroller.bounds.width > 0, scroller.bounds.height > 0 else { return }
        if font.scale != pixelScale { font = Self.makeFont(scale: pixelScale); isSized = false }
        if isFollower {
            // Only the lower part sizes the screen.
            let size = (engine.columns, engine.lines, scroller.bounds.height)
            guard !isSized || size != followed else { return }
            let wasAtEnd = isAtEnd || !isSized
            (followed, isSized, history) = (size, true, -1)
            return contentsChanged(keepEnd: wasAtEnd)
        }
        let columns = max(2, Int((scroller.bounds.width - 2 * Self.inset) / cell.width)), lines = max(1, Int((scroller.bounds.height - 2 * Self.inset) / cell.height))
        guard columns != engine.columns || lines != engine.lines || !isSized else { return }
        let wasAtEnd = isAtEnd
        isSized = true
        engine.resize(columns: columns, lines: lines, cell: (Int((cell.width * pixelScale).rounded()), Int((cell.height * pixelScale).rounded())))
        contentsChanged(keepEnd: wasAtEnd)
    }
    private var followed = (0, 0, 0.0)
    func settingsChanged() {
        colors = TerminalSettings.now.colors
        if isFollower {
            let wasAtEnd = isAtEnd
            font = Self.makeFont(scale: pixelScale)
            isSized = false
            fit()
            contentsChanged(keepEnd: wasAtEnd)
            setNeedsDisplay()
            return restartBlinking()
        }
        engine.setColors(colors.palette)
        engine.setCursor(TerminalSettings.now.cursor.shape, blinks: TerminalSettings.now.blinks)
        engine.setHistory(TerminalSettings.now.history)
        let wasAtEnd = isAtEnd
        font = Self.makeFont(scale: pixelScale)
        isSized = false
        fit()
        contentsChanged(keepEnd: wasAtEnd)
        setNeedsDisplay()
        restartBlinking()
    }
    override func themeChanged() { if TerminalSettings.now.colors.background != colors.background { settingsChanged() } }

    /// Call after the engine has read something.
    func update() {
        if isFollower, (engine.columns, engine.lines) != (followed.0, followed.1) { isSized = false; fit() }
        contentsChanged(keepEnd: isAtEnd)
    }
    private var cursorShown = (line: 0, column: 0)
    private func contentsChanged(keepEnd: Bool) {
        // The lower part takes what changed; the upper one draws all it shows.
        let state = engine.state, changes = isFollower ? Engine.Changes.all : engine.takeChanges()
        if engine.history != history || state.dropped != dropped {
            // What somebody reads further up stays where it is.
            let shift = -Double(state.dropped - dropped) * cell.height
            (history, dropped) = (engine.history, state.dropped)
            scroller.documentChanged(height: Double(history) * cell.height + screenHeight, shift: keepEnd ? 0 : shift)
            if keepEnd { scrollToEnd() }
            viewChanged()
            setNeedsDisplay()
        }
        let cursor = (line: Int(state.cursor_line), column: Int(state.cursor_column))
        if cursor != cursorShown {
            setNeedsDisplay(rect(cursorShown.line, 0..<engine.columns))
            setNeedsDisplay(rect(cursor.line, 0..<engine.columns))
            cursorShown = cursor
            isCursorOn = true
            caretMoved()
        }
        switch changes {
        case .none: break
        case .lines(let lines): for line in lines { setNeedsDisplay(rect(line, 0..<engine.columns).insetBy(-Self.inset, 0)) }
        case .all: setNeedsDisplay()
        }
        if let hovered, engine.link(at: hovered.first) != hovered { self.hovered = nil }
        if engine.state.cursor_blinks != (blink != nil) { restartBlinking() }
        accessibilityChanged()
    }
    override func visibleAreaChanged() {
        visible = scroller.visibleRect
        viewChanged()
    }
    private var visibleLines: Range<Int> {
        let first = Int(((visible.y - Self.inset) / cell.height).rounded(.down)) - history
        let last = Int(((visible.y + visible.height - Self.inset) / cell.height).rounded(.up)) - history
        let start = max(-history, min(engine.lines, first))
        return start..<max(start, min(engine.lines, last))
    }
    private func viewChanged() {
        let lines = visibleLines
        guard let last = lines.last, !isFollower else { return }
        engine.setView(lines.lowerBound...last)
        // Matches of a search are only marked where they can be seen.
        if case .all = engine.takeChanges() { setNeedsDisplay() }
    }

    // MARK: Drawing

    private static func color(_ c: UInt32) -> Color { Color(hex: c & 0xffffff) }
    private var isActive: Bool { isFocused && window?.isKey == true }

    override func draw(_ canvas: Canvas) {
        // The window went to a screen with other pixels.
        if font.scale != pixelScale { Application.shared.loop.post { [weak self] in self?.fit() } }
        for line in visibleLines { draw(line, canvas) }
        if let shownMark, visibleLines.contains(line(of: shownMark)) {
            let r = rect(line(of: shownMark), 0..<engine.columns).insetBy(-4, -1)
            canvas.fill(r, radius: 4, theme.accent.opacity(0.16))
            canvas.stroke(r, radius: 4, width: 1.5, theme.accent.opacity(0.7))
        }
        drawCursor(canvas)
        if !marked.text.isEmpty { drawMarked(canvas) }
    }

    private func draw(_ line: Int, _ canvas: Canvas) {
        let cells = engine.line(line), y = top(line)
        var glyphs: [GridGlyph] = [], run = (start: 0, color: UInt32(0))
        func fill(upTo end: Int) {
            if run.color != 0, end > run.start { canvas.fill(rect(line, run.start..<end), Self.color(run.color)) }
        }
        let selection = colors.selection | 0xff00_0000
        for (i, cell) in cells.enumerated() {
            let flags = Int(cell.flags)
            var background = cell.background, ink = cell.color
            if flags & Int(LT_CURRENT_MATCH) != 0 { (background, ink) = (0xffff9f2e, 0xff000000) }
            else if flags & Int(LT_MATCH) != 0 { (background, ink) = (0xffffe27a, 0xff000000) }
            if flags & Int(LT_SELECTED) != 0 { background = isActive ? selection : Self.mixed(colors.selection, colors.background) }
            if background != run.color { fill(upTo: i); run = (i, background) }
            if cell.character != 0 {
                var glyph = GridGlyph(cell.character, column: i, color: Self.color(ink))
                glyph.isBold = flags & Int(LT_BOLD) != 0
                glyph.isItalic = flags & Int(LT_ITALIC) != 0
                glyph.isWide = flags & Int(LT_WIDE) != 0
                if flags & Int(LT_COMBINING) != 0 { glyph.extra = engine.combining(line, i) }
                glyphs.append(glyph)
            }
        }
        fill(upTo: cells.count)
        canvas.draw(glyphs, font: font, at: Point(Self.inset, y))
        drawLines(cells, line, canvas)
    }
    private static func mixed(_ a: UInt32, _ b: UInt32) -> UInt32 {
        let half = { (s: UInt32) in ((a >> s & 255) + (b >> s & 255)) / 2 << s }
        return 0xff00_0000 | half(16) | half(8) | half(0)
    }

    /// Below and through the letters.
    private func drawLines(_ cells: ArraySlice<lt_cell>, _ line: Int, _ canvas: Canvas) {
        let all = Int(LT_UNDERLINE | LT_DOUBLE_UNDERLINE | LT_CURLY_UNDERLINE | LT_DOTTED_UNDERLINE | LT_DASHED_UNDERLINE | LT_STRIKE | LT_LINK)
        let link = hovered.flatMap { l in (l.first.line...l.last.line).contains(line) ? l : nil }
        guard link != nil || cells.contains(where: { Int($0.flags) & all != 0 }) else { return }
        let thick = font.lineWidth, y = top(line) + font.underline
        var i = cells.startIndex
        while i < cells.endIndex {
            let cell = cells[i], flags = Int(cell.flags) & all, isLink = link?.contains(line: line, column: i) == true
            var end = i + 1
            while end < cells.endIndex, Int(cells[end].flags) & all == flags, cells[end].underline == cell.underline, (link?.contains(line: line, column: end) == true) == isLink { end += 1 }
            defer { i = end }
            guard flags != 0 || isLink else { continue }
            let r = rect(line, i..<end), color = Self.color(cell.underline)
            if flags & Int(LT_STRIKE) != 0 { canvas.fill(snap(Rect(r.x, r.y + font.baseline * 0.68, r.width, thick)), Self.color(cell.color)) }
            if isLink || flags & Int(LT_UNDERLINE) != 0 { canvas.fill(Rect(r.x, y, r.width, thick), color) }
            else if flags & Int(LT_DOUBLE_UNDERLINE) != 0 {
                canvas.fill(Rect(r.x, y - thick, r.width, thick), color)
                canvas.fill(Rect(r.x, min(y + thick, r.y + r.height - thick), r.width, thick), color)
            } else if flags & Int(LT_CURLY_UNDERLINE) != 0 {
                // Each cell holds one wave, so that neighbours fit together.
                let high = min(2.2, r.y + r.height - y - thick / 2), step = self.cell.width / 2
                var path = "M\(r.x) \(y)"
                for n in 0..<(end - i) * 2 {
                    let x = r.x + Double(n) * step, peak = n % 2 == 0 ? y - high : y + high
                    path += " Q\(x + step / 2) \(peak) \(x + step) \(y)"
                }
                canvas.clipped(to: r) { canvas.stroke(Shape(path), width: thick, color) }
            } else if flags & Int(LT_DOTTED_UNDERLINE | LT_DASHED_UNDERLINE) != 0 {
                let long = flags & Int(LT_DASHED_UNDERLINE) != 0 ? self.cell.width * 0.6 : thick, step = flags & Int(LT_DASHED_UNDERLINE) != 0 ? self.cell.width : thick * 2
                for x in stride(from: r.x, to: r.x + r.width - 0.01, by: step) { canvas.fill(Rect(x, y, long, thick), color) }
            }
        }
    }
    private func snap(_ r: Rect) -> Rect { Rect(r.x, (r.y * pixelScale).rounded() / pixelScale, r.width, r.height) }

    private func drawCursor(_ canvas: Canvas) {
        let state = engine.state, line = Int(state.cursor_line), column = Int(state.cursor_column)
        guard state.cursor_shape != LT_CURSOR_HIDDEN.rawValue, marked.text.isEmpty, line < engine.lines, column < engine.columns, isRunning else { return }
        let cells = engine.line(line), below = cells[cells.startIndex + column], isWide = Int(below.flags) & Int(LT_WIDE) != 0
        let r = rect(line, column..<column + (isWide ? 2 : 1)), color = Self.color(state.cursor_color != 0 ? state.cursor_color : colors.cursor), thick = max(1, font.lineWidth)
        guard isActive else { return canvas.stroke(r, width: thick, color) }
        guard isCursorOn || !state.cursor_blinks else { return }
        switch state.cursor_shape {
        case Int32(LT_CURSOR_BAR.rawValue): canvas.fill(Rect(r.x, r.y, thick * 2, r.height), color)
        case Int32(LT_CURSOR_UNDERLINE.rawValue): canvas.fill(Rect(r.x, r.y + r.height - thick * 2, r.width, thick * 2), color)
        case Int32(LT_CURSOR_HOLLOW.rawValue): canvas.stroke(r, width: thick, color)
        default:
            canvas.fill(r, color)
            guard below.character != 0 else { return }
            var glyph = GridGlyph(below.character, column: column, color: Self.color(colors.background))
            (glyph.isBold, glyph.isItalic, glyph.isWide) = (Int(below.flags) & Int(LT_BOLD) != 0, Int(below.flags) & Int(LT_ITALIC) != 0, isWide)
            if Int(below.flags) & Int(LT_COMBINING) != 0 { glyph.extra = engine.combining(line, column) }
            canvas.draw([glyph], font: font, at: Point(Self.inset, r.y))
        }
    }

    /// Whether the cursor can be typed at.
    var isRunning = true { didSet { setNeedsDisplay(); restartBlinking() } }
    private var isCursorOn = true
    private var blink: EventLoop.Timer?, restUntil = 0.0
    private func restartBlinking() {
        blink?.cancel()
        blink = nil
        isCursorOn = true
        setNeedsDisplay(rect(Int(engine.state.cursor_line), 0..<engine.columns))
        guard isActive, isRunning, engine.state.cursor_blinks else { return }
        // It stays on after a while, and lets the computer rest.
        let end = EventLoop.now + 60
        blink = Application.shared.loop.schedule(after: 0.55, every: 0.55) { [weak self] in
            guard let self, blink != nil else { return }
            isCursorOn.toggle()
            setNeedsDisplay(rect(Int(engine.state.cursor_line), 0..<engine.columns))
            if isCursorOn, EventLoop.now > end { blink?.cancel() }
        }
    }
    override func focusChanged() { activityChanged() }
    override func windowActivityChanged() { activityChanged() }
    private var wasActive = false
    private func activityChanged() {
        setNeedsDisplay()
        guard isActive != wasActive else { return }
        wasActive = isActive
        restartBlinking()
        if engine.has(Int(LT_MODE_FOCUS)) { engine.write(isActive ? "\u{1b}[I" : "\u{1b}[O") }
        if !isActive { hovered = nil }
    }

    // MARK: Keys

    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }

    override func keyDown(_ event: KeyEvent) -> Bool {
        // These belong to the menus.
        if event.key == .tab, event.modifiers.contains(.control) { return false }
        if scrolls(event) { return true }
        guard isRunning else { return false }
        guard let code = Keys.code(event, modes: Int(engine.state.modes)) else { return false }
        // Each command that is given is marked, as on the Mac.
        if event.key == .returnKey, event.modifiers.isEmpty, !engine.isFullScreen { mark() }
        send(code)
        return true
    }
    override func keyUp(_ event: KeyEvent) {
        guard isRunning, engine.has(Int(LT_MODE_KEYS_EVENTS)), let code = Keys.code(event, modes: Int(engine.state.modes), phase: .release) else { return }
        engine.write(code)
    }
    /// Keys that move through the history, unless a program fills the screen or
    /// Shift sends them on.
    private func scrolls(_ event: KeyEvent) -> Bool {
        let step: Double
        switch (event.key, event.modifiers) {
        case (.up, .command): jump(up: true); return true
        case (.down, .command): jump(up: false); return true
        case (.home, .command): step = -.greatestFiniteMagnitude
        case (.end, .command): step = .greatestFiniteMagnitude
        case (.pageUp, []), (.pageUp, .shift), (.pageDown, []), (.pageDown, .shift), (.home, .shift), (.end, .shift), (.home, []), (.end, []):
            // Home and End go to the ends of the line, as everywhere else here.
            if event.key == .home || event.key == .end { guard event.modifiers == .shift, !engine.isFullScreen else { return false } }
            else if engine.isFullScreen != (event.modifiers == .shift) { return false }
            step = event.key == .pageUp ? -visible.height * 0.9 : event.key == .pageDown ? visible.height * 0.9 : event.key == .home ? -.greatestFiniteMagnitude : .greatestFiniteMagnitude
        default: return false
        }
        scroller.scroll(to: Point(0, step.magnitude > 1e9 ? (step < 0 ? 0 : endOffset) : scroller.offset.y + step))
        return true
    }
    // MARK: Marks

    /// The lines where commands were given, counted from the first line there ever was.
    private var marks: [Int] = []
    private var shownMark: Int? { didSet { if shownMark != oldValue { setNeedsDisplay() } } }
    private var unshow: EventLoop.Timer?
    private func absolute(_ line: Int) -> Int { Int(engine.state.dropped) + engine.history + line }
    private func line(of mark: Int) -> Int { mark - Int(engine.state.dropped) - engine.history }
    private func mark() {
        let at = absolute(Int(engine.state.cursor_line))
        // Those that went out of the history, or were cleared, are forgotten.
        marks.removeAll { line(of: $0) < -engine.history || $0 >= at }
        marks.append(at)
    }
    var hasMarks: Bool { marks.contains { line(of: $0) >= -engine.history } }
    /// Brings the command before (or after) the one shown, or the place one is at, to the top.
    func jump(up: Bool) {
        marks.removeAll { line(of: $0) < -engine.history }
        let from = shownMark.map(line(of:)) ?? (isAtEnd ? Int(engine.state.cursor_line) : visibleLines.lowerBound)
        guard let found = up ? marks.last(where: { line(of: $0) < from }) : marks.first(where: { line(of: $0) > from }) else {
            if !up { shownMark = nil; scrollToEnd(animated: true) } else { Sound.alert() }
            return
        }
        shownMark = found
        // Flush with the top, but for the outline around it.
        let y = top(line(of: found)) - 2
        scroller.scroll(to: Point(0, min(max(0, y), endOffset)), animated: true)
        unshow?.cancel()
        unshow = Application.shared.loop.schedule(after: 1.6) { [weak self] in self?.shownMark = nil }
    }
    /// From the command shown (or the last one) to the line before the next, to copy what it wrote.
    func selectBetweenMarks() {
        let from = shownMark.map(line(of:)) ?? marks.last.map(line(of:)) ?? Int(engine.state.cursor_line)
        guard from >= -engine.history else { return Sound.alert() }
        let next = marks.map(line(of:)).first { $0 > from }.map { $0 - 1 } ?? max(from, Int(engine.state.cursor_line) - 1)
        engine.select(LT_SELECT_LINES, from: .init(line: from, column: 0, after: false))
        engine.select(to: .init(line: max(from, next), column: engine.columns - 1, after: true))
        update()
        setNeedsDisplay()
    }

    /// Typing shows the place where it appears.
    private func send(_ text: String) {
        engine.write(text)
        onInput()
        if engine.hasSelection { engine.selectNone(); update() }
        if !isAtEnd { scrollToEnd(animated: true) }
        isCursorOn = true
        restartBlinking()
    }

    // MARK: Input methods

    private var marked = (text: "", caret: 0)
    func insertText(_ string: String) { if isRunning { send(string) } }
    func setMarkedText(_ string: String, caret: Int?) {
        guard string != marked.text || caret != marked.caret else { return }
        marked = (string, caret ?? string.utf16.count)
        setNeedsDisplay()
    }
    func deleteSurrounding(bytesBefore: Int, bytesAfter: Int) {}
    var textForInputMethod: (text: String, caret: Int, anchor: Int)? { nil }
    var isSecureEntry: Bool { false }
    var caretRect: Rect { rect(Int(engine.state.cursor_line), Int(engine.state.cursor_column)..<Int(engine.state.cursor_column) + 1) }
    private func drawMarked(_ canvas: Canvas) {
        let at = caretRect, text = TextLayout(marked.text, font: Font(size: font.size, family: font.family), color: Self.color(colors.text), maxLines: 1)
        let width = text.width, x = max(Self.inset, min(at.x, bounds.width - Self.inset - width))
        canvas.fill(Rect(x, at.y, width, at.height), Self.color(colors.background))
        canvas.draw(text, at: Point(x, at.y + (at.height - text.height) / 2))
        canvas.fill(Rect(x, at.y + font.underline, width, font.lineWidth), Self.color(colors.text))
    }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape { hovered != nil ? .pointingHand : engine.takesMouse ? .arrow : .text }
    /// The address under the mouse, while Command is held.
    private var hovered: Engine.Link? { didSet { if hovered != oldValue { setNeedsDisplay(); cursorChanged() } } }
    private var pointer: Point?
    private enum Drag { case selecting, reporting, link }
    private var drag: Drag?
    private var dragged = Point(0, 0), pulling: EventLoop.Timer?, reported: Engine.Place?

    private func reports(_ m: Modifiers) -> Bool { engine.takesMouse && isRunning && !m.contains(.option) && !m.contains(.command) }
    /// Returns whether the program takes it.
    @discardableResult
    private func report(_ mouse: Keys.Mouse, at p: Point, _ m: Modifiers) -> Bool {
        let at = place(p)
        guard let code = Keys.code(mouse, line: max(0, at.line), column: at.column, m, modes: Int(engine.state.modes)) else { return false }
        engine.write(code)
        return true
    }

    override func mouseDown(_ event: MouseEvent) {
        if event.modifiers.contains(.command), let link = engine.link(at: place(event.location)) {
            drag = .link
            hovered = link
            return
        }
        if reports(event.modifiers) {
            drag = .reporting
            reported = place(event.location)
            report(.press(0), at: event.location, event.modifiers)
            return
        }
        drag = .selecting
        dragged = event.location
        let at = place(event.location)
        if event.modifiers.contains(.shift), engine.hasSelection { engine.select(to: at) } else {
            let kind = switch event.clickCount { case 2: LT_SELECT_WORDS; case 3...: LT_SELECT_LINES; default: event.modifiers.contains(.option) && !engine.takesMouse ? LT_SELECT_BLOCK : LT_SELECT_CHARACTERS }
            engine.select(kind, from: at)
        }
        update()
    }
    override func mouseDragged(_ event: MouseEvent) {
        switch drag {
        case .selecting:
            dragged = event.location
            select()
            let outside = event.location.y < visible.y || event.location.y > visible.y + visible.height
            if !outside { pulling?.cancel(); pulling = nil } else if pulling == nil {
                pulling = Application.shared.loop.schedule(after: 0.05, every: 0.05) { [weak self] in self?.pull() }
            }
        case .reporting:
            let at = place(event.location)
            if at.line != reported?.line || at.column != reported?.column { reported = at; report(.drag(0), at: event.location, event.modifiers) }
        default: break
        }
    }
    private func select() { engine.select(to: place(dragged)); update() }
    /// Held above or below the window, the selection goes on there.
    private func pull() {
        guard drag == .selecting else { pulling?.cancel(); pulling = nil; return }
        let beyond = dragged.y < visible.y ? dragged.y - visible.y : max(0, dragged.y - visible.y - visible.height)
        guard beyond != 0 else { return }
        let before = scroller.offset.y
        scroller.scroll(to: Point(0, before + (beyond < 0 ? -1 : 1) * cell.height * max(1, min(8, (abs(beyond) / 16).rounded()))), animated: false)
        dragged.y += scroller.offset.y - before
        select()
    }
    override func mouseUp(_ event: MouseEvent) {
        defer { drag = nil; pulling?.cancel(); pulling = nil }
        switch drag {
        case .reporting: report(.release(0), at: event.location, event.modifiers)
        case .link: if let link = hovered, link == engine.link(at: place(event.location)) { open(link) }
        case .selecting: if !engine.hasSelection { engine.selectNone(); update() }
        case nil: break
        }
    }
    func open(_ link: Engine.Link) {
        Launcher.openFiles([link.address])
        hovered = nil
    }
    override func mouseMoved(_ event: MouseEvent) {
        pointer = event.location
        updateLink(event.modifiers)
        guard reports(event.modifiers) else { return }
        let at = place(event.location)
        if at.line != reported?.line || at.column != reported?.column { reported = at; report(.move, at: event.location, event.modifiers) }
    }
    override func mouseInside(_ isInside: Bool) { if !isInside { pointer = nil; hovered = nil } }
    /// Command was pressed or let go, or the mouse moved.
    func updateLink(_ modifiers: Modifiers) {
        guard drag == nil else { return }
        hovered = modifiers.contains(.command) ? pointer.flatMap { engine.link(at: place($0)) } : nil
    }
    override func menu(for event: MouseEvent) -> Menu? {
        if reports(event.modifiers), !event.modifiers.contains(.control) {
            if report(.press(2), at: event.location, event.modifiers) { report(.release(2), at: event.location, event.modifiers); return nil }
        }
        // As with a word in a text.
        if !engine.hasSelection { engine.select(LT_SELECT_WORDS, from: place(event.location)); update() }
        let menu = onMenu()
        if let link = engine.link(at: place(event.location)) {
            menu?.items.insert(contentsOf: [
                MenuItem(tr("Open Link")) { [weak self] in self?.open(link) },
                MenuItem(tr("Copy Link")) { Clipboard.shared.copy(link.address) },
                .separator,
            ], at: 0)
        }
        return menu
    }

    private var turned = 0.0
    /// Programs that fill the screen scroll by themselves.
    override func scroll(_ event: ScrollEvent) -> Bool {
        let mouse = reports(event.modifiers)
        guard mouse || engine.isFullScreen && engine.has(Int(LT_MODE_ALTERNATE_SCROLL)) && isRunning else { return false }
        if event.phase == .began || event.phase == .wheel { turned = event.phase == .began ? 0 : turned }
        turned += event.phase == .wheel ? event.delta.y * 3 : event.delta.y / cell.height
        let lines = Int(turned.rounded(.towardZero))
        turned -= Double(lines)
        for _ in 0..<min(abs(lines), 50) {
            if mouse { report(.wheel(up: lines < 0), at: event.location, event.modifiers) }
            else { engine.write((engine.has(Int(LT_MODE_APP_CURSOR)) ? "\u{1b}O" : "\u{1b}[") + (lines < 0 ? "A" : "B")) }
        }
        return true
    }

    // MARK: Files dropped on it

    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles && isRunning ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { paste(files.map(Keys.quoted).joined(separator: " ") + " ") }

    // MARK: The Edit menu

    override func canPerform(_ command: EditCommand) -> Bool {
        switch command {
        case .copy: engine.hasSelection
        case .paste: isRunning && (Clipboard.shared.hasText || Clipboard.shared.hasFiles)
        case .selectAll: true
        default: false
        }
    }
    override func perform(_ command: EditCommand) {
        switch command {
        case .copy: if let text = engine.selectedText { Clipboard.shared.copy(text) }
        case .paste:
            if Clipboard.shared.hasFiles {
                Clipboard.shared.readFiles { [weak self] in if let files = $0?.paths { self?.paste(files.map(Keys.quoted).joined(separator: " ")) } }
            } else { Clipboard.shared.readText { [weak self] in if let text = $0 { self?.paste(text) } } }
        case .selectAll: engine.selectAll(); update()
        default: break
        }
    }
    func paste(_ text: String) {
        guard isRunning, !text.isEmpty else { return }
        send(Keys.pasted(text, modes: Int(engine.state.modes)))
    }

    // MARK: Searching

    /// Returns whether there is any.
    func find(_ text: String) -> Bool { show(engine.find(text)) }
    func findNext(up: Bool) -> Bool { show(engine.findNext(up: up)) }
    private func show(_ found: Bool) -> Bool {
        if let lines = engine.found {
            let r = rect(lines.lowerBound, 0..<1)
            if r.y < visible.y + cell.height * 2 || r.y + r.height > visible.y + visible.height - cell.height { scroller.scroll(to: Point(0, r.y - visible.height / 3)) }
        }
        setNeedsDisplay()
        return found
    }

    // MARK: Accessibility

    override var accessibility: Accessibility? {
        var element = Accessibility(.terminal, label: accessibilityLabel ?? tr("Terminal"))
        let shown = visibleLines, caret = (line: Int(engine.state.cursor_line), column: Int(engine.state.cursor_column))
        var lines: [Accessibility.Text.Line] = [], count = 0, caretAt: Int?
        for line in shown {
            var characters: [Accessibility.Text.Character] = [], wasSpace = true, blank = 0, isWide = false
            func add(_ text: String, _ column: Int, _ width: Int) {
                characters.append(.init(string: text, x: Self.inset + Double(column) * cell.width, width: Double(width) * cell.width, startsWord: wasSpace && text != " "))
                wasSpace = text == " "
            }
            for (i, c) in engine.line(line).enumerated() {
                if (line, i) == caret { caretAt = count + characters.count + blank }
                guard c.character != 0, let scalar = Unicode.Scalar(c.character) else {
                    // The second half of a wide letter is no space.
                    if i == 0 || !isWide { blank += 1 }
                    isWide = false
                    continue
                }
                isWide = Int(c.flags) & Int(LT_WIDE) != 0
                for n in 0..<blank { add(" ", i - blank + n, 1) }
                blank = 0
                add(String(scalar) + String(String.UnicodeScalarView(Int(c.flags) & Int(LT_COMBINING) != 0 ? engine.combining(line, i).compactMap(Unicode.Scalar.init) : [])), i, Int(c.flags) & Int(LT_WIDE) != 0 ? 2 : 1)
            }
            // Spaces that were typed before the cursor are there to read.
            if line == caret.line { for n in characters.count..<max(characters.count, min(caret.column, engine.columns)) { add(" ", n, 1) } }
            if line != shown.last { add("\n", min(characters.count, engine.columns), 0) }
            if let at = caretAt, at > count + characters.count { caretAt = count + characters.count }
            lines.append(.init(characters: characters, isRightToLeft: false, y: top(line), height: cell.height))
            count += characters.count
        }
        if lines.isEmpty { lines = [.init(characters: [], isRightToLeft: false, y: 0, height: cell.height)] }
        element.text = .init(lines: lines, anchor: min(caretAt ?? count, count), caret: min(caretAt ?? count, count))
        return element
    }
    override func accessibilityEdit(_ edit: AccessibilityTextEdit) {
        if case .replaceSelection(let text) = edit, isRunning { send(Keys.pasted(text, modes: Int(engine.state.modes))) }
    }
}
