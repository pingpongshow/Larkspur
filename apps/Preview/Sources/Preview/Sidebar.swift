import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The rows of a list that are in view, for people who cannot see them.
private final class Faces {
    struct Row { var label: String, note: String?, isSelected: Bool }
    private final class Face: View {
        var index = 0, row: () -> (Row, Int)? = { nil }, press: () -> Void = {}
        override var accessibility: Accessibility? {
            guard let (row, count) = row() else { return nil }
            var element = Accessibility(.listItem, label: row.label)
            (element.description, element.isSelected, element.actions, element.position) = (row.note, row.isSelected, [.press], .init(index, count))
            return element
        }
        override func accessibilityPress() { press() }
    }
    private var shown: [Int: Face] = [:]
    func show(_ rows: Range<Int>, in list: View, place: (Int) -> Rect, row: @escaping (Int) -> (Row, Int)?, press: @escaping (Int) -> Void) {
        for (i, face) in shown where !rows.contains(i) { face.removeFromSuperview(); shown[i] = nil }
        for i in rows {
            let face = shown[i] ?? { let new = Face(); new.index = i; new.row = { row(i) }; new.press = { press(i) }; shown[i] = new; list.addSubview(new); return new }()
            if face.frame != place(i) { face.frame = place(i) }
        }
    }
    func focus(_ i: Int?) -> UInt64? { i.flatMap { shown[$0] }?.accessibilityID }
}

/// Small pages below each other, or the pictures of a window.
final class Strip: View {
    struct Item { var id: Int, label: String, size: Size, image: () -> Image? }
    var count: () -> Int = { 0 }, item: (Int) -> Item = { _ in Item(id: 0, label: "", size: Size(1, 1)) { nil } }
    var onOpen: (Int) -> Void = { _ in }, menu: (IndexSet) -> Menu? = { _ in nil }
    /// Puts items before another one, or at the end. Nil where the order is fixed.
    var onMove: ((IndexSet, Int) -> Void)?
    var onDelete: ((IndexSet) -> Void)?
    /// A double click or Return on one.
    var onActivate: ((Int) -> Void)?
    private(set) var selected = IndexSet([0])
    private var lead = 0, anchor = 0
    private var places: [Rect] = []
    private var pressed: Int?, start = Point(0, 0)
    private var target: Int? { didSet { setNeedsDisplay() } }
    private var isDragging = false { didSet { setNeedsDisplay() } }
    private static let label = 22.0, gap = 10.0
    /// All the pages large, side by side and in rows, in place of the document: the contact sheet.
    var isSheet = false { didSet { setNeedsLayout(); setNeedsDisplay() } }
    private var cells: [Rect] = []
    /// Places pages in the contact sheet are given room for.
    private static let sheetSide = 180.0

    func reload() {
        let count = count()
        selected = selected.filteredIndexSet { $0 < count }
        if selected.isEmpty, count > 0 { selected = [min(lead, count - 1)] }
        (lead, anchor) = (min(lead, max(0, count - 1)), min(anchor, max(0, count - 1)))
        setNeedsLayout()
        setNeedsDisplay()
        accessibilityChanged()
    }
    /// Follows what is shown beside.
    func show(_ i: Int) {
        guard !selected.contains(i) || lead != i else { return }
        if !selected.contains(i) { selected = [i]; anchor = i }
        lead = i
        setNeedsDisplay()
        if places.indices.contains(i) { scrollToVisible(places[i].insetBy(0, -8)) }
        accessibilityChanged()
    }
    private func arrange(_ width: Double) -> ([Rect], Double) {
        if isSheet {
            let (all, height) = sheet(width)
            return (all.map(\.page), height)
        }
        let room = max(40, min(220, width - 44))
        var y = Self.gap, out: [Rect] = []
        for i in 0..<count() {
            let size = item(i).size, fit = min(room / size.width, room * 1.4 / size.height), w = (size.width * fit).rounded(), h = max(8, (size.height * fit).rounded())
            out.append(Rect(((width - w) / 2).rounded(), y, w, h))
            y += h + Self.label + Self.gap
        }
        return (out, y)
    }
    /// Cells in rows, each page as large as fits in its cell, in the order of the language.
    private func sheet(_ width: Double) -> ([(page: Rect, cell: Rect)], Double) {
        let side = Self.sheetSide, columns = max(1, Int((width - Self.gap) / (side + Self.gap))), w = ((width - Self.gap) / Double(columns) - Self.gap).rounded(.down)
        let room = w - 24, rtl = Theme.isRightToLeft
        var out: [(Rect, Rect)] = [], y = Self.gap
        let total = count()
        for start in stride(from: 0, to: total, by: columns) {
            let row = start..<min(total, start + columns)
            let heights = row.map { i -> Double in let s = item(i).size; return max(8, (s.height * min(room / s.width, room * 1.3 / s.height)).rounded()) }
            let tall = heights.max() ?? 0
            for (n, i) in row.enumerated() {
                let s = item(i).size, fit = min(room / s.width, room * 1.3 / s.height), pw = (s.width * fit).rounded(), ph = heights[n]
                let column = rtl ? columns - 1 - n : n, x = Self.gap + Double(column) * (w + Self.gap)
                let cell = Rect(x, y - 4, w, tall + Self.label + 12)
                out.append((Rect((x + (w - pw) / 2).rounded(), y + tall - ph + 4, pw, ph), cell))
            }
            y += tall + Self.label + 12 + Self.gap
        }
        return (out, y)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let width = width ?? 160; return Size(width, arrange(width).1) }
    override func layout() {
        if isSheet { let all = sheet(bounds.width).0; (places, cells) = (all.map(\.page), all.map(\.cell)) } else { (places, cells) = (arrange(bounds.width).0, []) }
        setNeedsDisplay()
        showFaces()
    }
    override func visibleAreaChanged() { setNeedsDisplay(); showFaces() }
    private let faces = Faces()
    private func showFaces() {
        let area = (superview?.superview as? ScrollView)?.visibleRect ?? bounds, first = places.firstIndex { $0.y + $0.height + Self.label > area.y } ?? 0, last = places.lastIndex { $0.y < area.y + area.height } ?? -1
        faces.show(first..<max(first, last + 1), in: self, place: { [unowned self] in cell($0) }, row: { [unowned self] i in
            let count = count()
            return i < count ? (.init(label: item(i).label, note: nil, isSelected: selected.contains(i)), count) : nil
        }, press: { [unowned self] i in anchor = i; select([i], lead: i) })
    }
    override var accessibilityFocus: UInt64 { faces.focus(lead) ?? accessibilityID }
    private func cell(_ i: Int) -> Rect {
        if isSheet, cells.indices.contains(i) { return cells[i] }
        let r = places[i]
        return Rect(8, r.y - Self.gap / 2, bounds.width - 16, r.height + Self.label + Self.gap - 2)
    }

    override func draw(_ canvas: Canvas) {
        let visible = (superview?.superview as? ScrollView)?.visibleRect ?? bounds, isActive = isFocused && window?.isActive == true
        for i in places.indices where places[i].insetBy(0, -40).intersects(visible) && i < count() {
            let r = places[i], item = item(i), isOn = selected.contains(i)
            if isOn { canvas.fill(r.insetBy(-5), radius: 6, isActive ? theme.accent : theme.text.opacity(0.22)) }
            canvas.shadow(r.offsetBy(0, 0.5), radius: 1, blur: 2, Color(0, 0, 0, 0.3))
            if let image = item.image() { canvas.draw(image, in: r, radius: 1.5) } else { canvas.fill(r, radius: 1.5, Color(1, 1, 1)) }
            var text = CachedText()
            let under = isSheet ? cell(i).insetBy(4, 0) : Rect(10, 0, bounds.width - 20, 0)
            text.draw(item.label, in: Rect(under.x, r.y + r.height + 6, under.width, 16), font: Font(size: 11, weight: isOn ? 600 : 400), color: isOn ? theme.text : theme.secondaryText, alignment: .center, on: canvas)
        }
        if isDragging, let target, !places.isEmpty, isSheet {
            // A bar before the cell it goes before.
            let r = cell(min(target, places.count - 1)), after = target >= places.count, rtl = Theme.isRightToLeft
            let x = (after != rtl) ? r.x + r.width + Self.gap / 2 - 1.5 : r.x - Self.gap / 2 - 1.5
            canvas.fill(Rect(x, r.y + 4, 3, r.height - 8), radius: 1.5, theme.accent)
        } else if isDragging, let target, !places.isEmpty {
            let y = target < places.count ? places[target].y - Self.gap / 2 - 1 : places.last!.y + places.last!.height + Self.label
            canvas.fill(Rect(14, y - 1, bounds.width - 28, 3), radius: 1.5, theme.accent)
        }
    }

    private func select(_ new: IndexSet, lead i: Int, opens: Bool = true) {
        (selected, lead) = (new, i)
        setNeedsDisplay()
        accessibilityChanged()
        if places.indices.contains(i) { scrollToVisible(cell(i)) }
        if opens { onOpen(i) }
    }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    override func focusChanged() { setNeedsDisplay() }
    override func windowActivityChanged() { setNeedsDisplay() }
    private func index(at p: Point) -> Int? { places.indices.first { cell($0).contains(p) } }
    override func mouseDown(_ event: MouseEvent) {
        (pressed, start) = (index(at: event.location), event.location)
        guard let i = pressed else { return }
        if event.clickCount == 2, let onActivate { pressed = nil; return onActivate(i) }
        if event.modifiers.contains(.command) {
            var new = selected
            if new.contains(i), new.count > 1 { new.remove(i) } else { new.insert(i) }
            anchor = i
            select(new, lead: i, opens: new.contains(i))
        } else if event.modifiers.contains(.shift) { select(IndexSet(min(anchor, i)...max(anchor, i)), lead: i) }
        else if !selected.contains(i) { anchor = i; select([i], lead: i) }
        else { onOpen(i) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard onMove != nil, pressed != nil, hypot(event.location.x - start.x, event.location.y - start.y) > 5 || isDragging else { return }
        if isSheet {
            // The cell under the pointer, before or after it by which half.
            let p = event.location, rtl = Theme.isRightToLeft
            if let i = places.indices.first(where: { cell($0).insetBy(-Self.gap / 2).contains(p) }) {
                let c = cell(i), before = (p.x < c.x + c.width / 2) != rtl
                target = before ? i : i + 1
            }
        } else { target = places.indices.first { event.location.y < places[$0].y + places[$0].height / 2 } ?? places.count }
        isDragging = true
        if let scroller = superview?.superview as? ScrollView {
            let area = scroller.visibleRect
            if event.location.y < area.y + 30 { scroller.scroll(to: Point(0, area.y - 16), animated: false) } else if event.location.y > area.y + area.height - 30 { scroller.scroll(to: Point(0, area.y + 16), animated: false) }
        }
    }
    override func mouseUp(_ event: MouseEvent) {
        if isDragging, let target {
            isDragging = false
            let moved = selected, at = target - moved.count { $0 < target }
            onMove?(moved, target)
            select(IndexSet(at..<at + moved.count), lead: at)
            anchor = at
        } else if let i = pressed, event.modifiers.isEmpty, selected.count > 1 { anchor = i; select([i], lead: i) }
        (pressed, target) = (nil, nil)
    }
    override func menu(for event: MouseEvent) -> Menu? {
        guard let i = index(at: event.location) else { return nil }
        if !selected.contains(i) { anchor = i; select([i], lead: i) }
        return menu(selected)
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        let count = count(), shift = event.modifiers == .shift
        func go(_ i: Int) -> Bool {
            let i = max(0, min(count - 1, i))
            if shift { select(IndexSet(min(anchor, i)...max(anchor, i)), lead: i) } else { anchor = i; select([i], lead: i) }
            return true
        }
        guard count > 0, event.modifiers.isEmpty || shift else { return false }
        switch event.key {
        case .up where isSheet: return go(lead - columns)
        case .down where isSheet: return go(lead + columns)
        case .left: return go(lead + (Theme.isRightToLeft && isSheet ? 1 : -1))
        case .right: return go(lead + (Theme.isRightToLeft && isSheet ? -1 : 1))
        case .up: return go(lead - 1)
        case .down: return go(lead + 1)
        case .home: return go(0)
        case .end: return go(count - 1)
        case .pageUp: return go(lead - 5)
        case .pageDown: return go(lead + 5)
        case .deleteBackward, .deleteForward: guard canPerform(.delete) else { return false }; perform(.delete); return true
        case .returnKey: guard let onActivate else { return false }; onActivate(lead); return true
        default: return false
        }
    }
    private var columns: Int { max(1, cells.prefix { abs($0.y - (cells.first?.y ?? 0)) < 1 }.count) }
    override func canPerform(_ command: EditCommand) -> Bool { command == .selectAll || command == .delete && onDelete != nil && selected.count < count() }
    override func perform(_ command: EditCommand) {
        if command == .selectAll { (selected, anchor) = (IndexSet(0..<count()), 0); setNeedsDisplay(); accessibilityChanged() }
        if command == .delete { onDelete?(selected) }
    }
    override var accessibility: Accessibility? {
        var element = Accessibility(.list, label: accessibilityLabel ?? tr("Pages"))
        element.allowsMultipleSelection = true
        return element
    }
}

/// Places in a document with a word about each: its contents, or what was found.
final class PlaceList: View {
    struct Line { var text: String, note: String, level: Int }
    var lines: [Line] = [] { didSet { lead = nil; setNeedsLayout(); setNeedsDisplay() } }
    var empty = "", onOpen: (Int) -> Void = { _ in }
    /// What can be done with a line, such as removing a bookmark.
    var menu: (Int) -> Menu? = { _ in nil }
    var onDelete: ((Int) -> Void)?
    private(set) var lead: Int?
    private static let row = 26.0

    func show(_ i: Int?) {
        guard i != lead else { return }
        lead = i
        setNeedsDisplay()
        accessibilityChanged()
        if let i { scrollToVisible(Rect(0, Double(i) * Self.row, bounds.width, Self.row)) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 160, Double(lines.count) * Self.row + 12) }
    override func layout() { showFaces() }
    override func visibleAreaChanged() { setNeedsDisplay(); showFaces() }
    private let faces = Faces()
    private func showFaces() {
        let area = (superview?.superview as? ScrollView)?.visibleRect ?? bounds, first = max(0, min(lines.count, Int((area.y - 6) / Self.row))), last = min(lines.count, Int((area.y + area.height - 6) / Self.row) + 1)
        faces.show(first..<max(first, last), in: self, place: { [unowned self] i in Rect(8, Double(i) * Self.row + 6, bounds.width - 16, Self.row) }, row: { [unowned self] i in
            lines.indices.contains(i) ? (.init(label: lines[i].text, note: lines[i].note.isEmpty ? nil : tr("Page \(lines[i].note)"), isSelected: i == lead), lines.count) : nil
        }, press: { [unowned self] i in show(i); onOpen(i) })
    }
    override var accessibilityFocus: UInt64 { faces.focus(lead) ?? accessibilityID }
    override func draw(_ canvas: Canvas) {
        guard !lines.isEmpty else {
            let text = TextLayout(empty, font: Font(size: 12), color: theme.secondaryText, alignment: .center, maxLines: 3, maxWidth: bounds.width - 24)
            return canvas.draw(text, at: Point(12, 24))
        }
        let visible = (superview?.superview as? ScrollView)?.visibleRect ?? bounds
        let first = max(0, Int(visible.y / Self.row)), last = min(lines.count, Int((visible.y + visible.height) / Self.row) + 1)
        guard first < last else { return }
        for i in first..<last {
            let line = lines[i], r = Rect(8, Double(i) * Self.row + 6, bounds.width - 16, Self.row), isOn = i == lead, isStrong = isOn && isFocused && window?.isActive == true
            if isOn { canvas.fill(r.insetBy(0, 1), radius: 5, isStrong ? theme.accent : theme.inactiveSelection) }
            let ink = isStrong ? theme.onAccent : theme.text
            let note = TextLayout(line.note, font: Font(size: 11), color: isStrong ? theme.onAccent.opacity(0.8) : theme.secondaryText), indent = min(Double(line.level) * 12, r.width * 0.4)
            let text = TextLayout(control: line.text, font: Font(size: 12, weight: line.level == 0 && lines.contains { $0.level > 0 } ? 600 : 400), color: ink, maxWidth: max(20, r.width - 22 - indent - note.width))
            let rtl = Theme.isRightToLeft
            canvas.draw(text, at: Point(rtl ? r.x + r.width - 8 - indent - text.width : r.x + 8 + indent, r.y + (r.height - text.height) / 2))
            canvas.draw(note, at: Point(rtl ? r.x + 8 : r.x + r.width - 8 - note.width, r.y + (r.height - note.height) / 2))
        }
    }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { !lines.isEmpty }
    override var takesFocusOnClick: Bool { true }
    override func focusChanged() { if isFocused, lead == nil { lead = 0 }; setNeedsDisplay() }
    override func mouseDown(_ event: MouseEvent) {
        let i = Int((event.location.y - 6) / Self.row)
        if lines.indices.contains(i) { show(i); onOpen(i) }
    }
    override func menu(for event: MouseEvent) -> Menu? {
        let i = Int((event.location.y - 6) / Self.row)
        guard lines.indices.contains(i) else { return nil }
        show(i)
        return menu(i)
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == .deleteBackward || event.key == .deleteForward, let lead, let onDelete { onDelete(lead); return true }
        guard event.modifiers.isEmpty, event.key == .up || event.key == .down, !lines.isEmpty else { return false }
        let i = max(0, min(lines.count - 1, (lead ?? -1) + (event.key == .up ? -1 : 1)))
        show(i)
        onOpen(i)
        return true
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: accessibilityLabel, value: lines.isEmpty ? empty : nil) }
}
