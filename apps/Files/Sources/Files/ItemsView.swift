import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One file in a view. In a list, folders can be unfolded, and what is in them
/// is one level deeper.
struct Item: Equatable {
    var file: FileEntry
    var level = 0
    var isExpanded = false
}

/// What the views ask of the window they are in.
protocol ItemsOwner: AnyObject {
    /// The selection changed, by the user or because files went away.
    func selectionChanged(in view: ItemsView)
    func open(_ files: [FileEntry], from view: ItemsView)
    /// To the folder around this one.
    func goUp(from view: ItemsView)
    func rename(_ file: FileEntry, to name: String)
    func menu(for files: [FileEntry], in view: ItemsView) -> Menu
    func quickPreview()
    /// Returns whether there was something to leave.
    func escape(in view: ItemsView) -> Bool
    func perform(_ command: EditCommand, in view: ItemsView)
    func canPerform(_ command: EditCommand, in view: ItemsView) -> Bool
    func title(of command: EditCommand, in view: ItemsView) -> String?
    /// Files were dropped on a folder.
    func drop(_ files: [String], into folder: String, _ operation: Drop.Operation)
    /// Files are held over a folder, which opens.
    func spring(into file: FileEntry, from view: ItemsView)
    /// The arrow to the side, where the view itself has no use for it.
    func sideKey(forward: Bool, in view: ItemsView) -> Bool
    /// The start of a path was typed. Returns whether it goes on elsewhere.
    func pathTyped(_ start: String) -> Bool
    /// The files are shown to choose from, not to work with.
    var isChoosing: Bool { get }
    var choosesSeveral: Bool { get }
    /// Others are shown faintly and cannot be selected.
    func canChoose(_ file: FileEntry) -> Bool
}

/// Files that can be selected, dragged, renamed and opened. Subclasses say where
/// each of them is and draw it.
class ItemsView: View {
    weak var owner: ItemsOwner?
    private(set) var items: [Item] = []
    /// The folder that new files go into.
    var folder = ""
    /// By path, so that it stays while the folder changes.
    private(set) var selection: Set<String> = []
    private var anchor: String?, lead: String?
    private var places: [String: Int] = [:]
    private var shown: [Int: ItemView] = [:]
    /// Cut off at the top and bottom of a list, or around icons.
    var contentInset: Double { 0 }
    /// Shown where there is nothing.
    var message = "" { didSet { if message != oldValue { setNeedsDisplay() } } }

    // MARK: For subclasses

    func rect(of index: Int) -> Rect { fatalError("not implemented") }
    /// The whole height of the content.
    var contentHeight: Double { 0 }
    /// The items in some part of the view.
    func indexes(in r: Rect) -> Range<Int> { 0..<0 }
    /// The parts of an item that the mouse takes hold of, in its own coordinates.
    func grips(of index: Int) -> [Rect] { [Rect(size: Size(rect(of: index).width, rect(of: index).height))] }
    func nameRect(of index: Int) -> Rect { rect(of: index) }
    func draw(_ index: Int, in view: ItemView, on canvas: Canvas) {}
    /// Where an arrow key goes from here.
    func neighbor(of index: Int, _ key: Key) -> Int? { nil }
    func unfold(_ index: Int, _ isExpanded: Bool, all: Bool) {}
    var canUnfold: Bool { false }
    var nameAlignment: TextAlignment { .leading }
    /// A frame around all of it while files are held over it.
    var framesDrops: Bool { true }
    /// Whether a file that is not selected yet can be taken from here.
    func canDrag(_ index: Int, at p: Point) -> Bool { true }

    // MARK: Content

    var scroller: ScrollView? { superview?.superview as? ScrollView }
    var visible: Rect { scroller?.visibleRect ?? bounds }
    func index(of path: String) -> Int? { places[path] }
    /// A pile on the desktop stands for its files.
    var selectedFiles: [FileEntry] { items.filter { selection.contains($0.file.path) }.flatMap { expand($0.file) } }
    /// The files that an item stands for: itself, or those of a pile.
    func expand(_ file: FileEntry) -> [FileEntry] { [file] }
    var selectedIndexes: [Int] { selection.compactMap { places[$0] }.sorted() }

    func show(_ new: [Item]) {
        guard new != items else { return }
        let old = lead.flatMap { places[$0] }
        items = new
        places = Dictionary(new.enumerated().map { ($1.file.path, $0) }) { a, _ in a }
        for view in shown.values { view.removeFromSuperview() }
        shown = [:]
        if let renaming, places[renaming.path] == nil { endRenaming(keep: false) }
        let kept = selection.filter { places[$0] != nil }
        if kept != selection {
            selection = kept
            if let lead, places[lead] == nil {
                // Go on from where the last one was.
                self.lead = nil
                next = old.map { min($0, new.count - 1) }
            }
            if let anchor, places[anchor] == nil { self.anchor = lead }
            owner?.selectionChanged(in: self)
        }
        setNeedsLayout()
        setNeedsDisplay()
        base?.accessibilityNeedsUpdate()
    }
    /// Where the arrow keys start after the selected files went away.
    private var next: Int?

    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? bounds.width, contentHeight) }
    override func layout() {
        update()
        guard let path = scrollsTo, visible.width > 0, visible.height > 0 else { return }
        scrollsTo = nil
        if let i = index(of: path) { scroll(to: i, animated: false) }
    }
    override func visibleAreaChanged() { update() }
    private func update() {
        let range = indexes(in: visible).clamped(to: 0..<items.count)
        for (i, view) in shown where !range.contains(i) { view.removeFromSuperview(); shown[i] = nil }
        for i in range {
            let view = shown[i] ?? { let new = ItemView(self, i); shown[i] = new; addSubview(new); return new }()
            view.frame = rect(of: i)
        }
        if let renaming { place(renaming) }
    }
    func view(_ index: Int) -> ItemView? { shown[index] }
    func redraw(_ index: Int) { shown[index]?.setNeedsDisplay() }
    func redrawAll() { setNeedsDisplay() }
    func redrawFiles() { for view in shown.values { view.setNeedsDisplay() } }
    func scroll(to index: Int, animated: Bool = true) { scroller?.scrollToVisible(rect(of: index).insetBy(-contentInset), animated: animated) }
    /// To be seen once the layout is known, as the file may only just have come.
    private var scrollsTo: String?

    override func draw(_ canvas: Canvas) {
        if framesDrops, let dropTarget, dropTarget.index == nil, !items.isEmpty || !dropTarget.path.isEmpty {
            let r = Rect(visible.x, visible.y, visible.width, visible.height).insetBy(2)
            canvas.stroke(r, radius: 6, width: 2.5, theme.accent)
        }
        guard items.isEmpty, !message.isEmpty else { return }
        var cache = CachedText()
        cache.draw(message, in: Rect(visible.x + 20, visible.y, visible.width - 40, min(visible.height, 160)), font: Font(size: 13),
                   color: theme.secondaryText, alignment: .center, on: canvas)
    }

    // MARK: Selection

    func canChoose(_ index: Int) -> Bool { owner?.canChoose(items[index].file) ?? true }
    private var choosesSeveral: Bool { owner?.choosesSeveral ?? true }
    func select(_ paths: Set<String>, lead new: String? = nil, notify: Bool = true) {
        let paths = paths.filter { places[$0].map(canChoose) ?? false }
        (lead, next) = (new ?? paths.compactMap { places[$0] }.max().map { items[$0].file.path }, nil)
        anchor = lead
        apply(paths, notify: notify)
    }
    private func apply(_ wanted: Set<String>, notify: Bool = true) {
        var new = wanted
        if owner?.isChoosing == true {
            new = new.filter { places[$0].map(canChoose) ?? false }
            if !choosesSeveral, new.count > 1 { new = [lead.flatMap { new.contains($0) ? $0 : nil } ?? new.sorted()[0]] }
        }
        guard new != selection else { return }
        let changed = new.symmetricDifference(selection)
        selection = new
        for path in changed {
            guard let i = places[path] else { continue }
            // Rows join with the ones beside them.
            for near in [i - 1, i, i + 1] { redraw(near) }
        }
        base?.accessibilityNeedsUpdate()
        if notify { owner?.selectionChanged(in: self) }
    }
    private func select(only i: Int) { select([items[i].file.path], lead: items[i].file.path) }
    private func extend(to i: Int) {
        guard let anchor, let from = places[anchor] else { return select(only: i) }
        var new = selection
        if let lead, let old = places[lead] { for j in min(from, old)...max(from, old) { new.remove(items[j].file.path) } }
        for j in min(from, i)...max(from, i) { new.insert(items[j].file.path) }
        lead = items[i].file.path
        apply(new)
    }
    private func toggle(_ i: Int) {
        let path = items[i].file.path
        (anchor, lead) = (path, path)
        apply(selection.symmetricDifference([path]))
    }
    func reveal(_ paths: Set<String>, notify: Bool = true) {
        select(paths, notify: notify)
        guard let first = selectedIndexes.first else { return }
        scrollsTo = items[first].file.path
        setNeedsLayout()
    }
    func focus() { base?.focus(self) }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    override var takesFocusOnClick: Bool { true }

    private enum Press {
        /// On an item. `alone` selects only this one when the button goes up.
        case item(Int, at: Point, alone: Bool, mayRename: Bool)
        /// Around files, adding to or removing from what was selected.
        case frame(from: Point, before: Set<String>)
    }
    private var press: Press?
    private var frame_: Rect? { didSet { band.frame = frame_ ?? Rect(0, 0, 0, 0); band.isHidden = frame_ == nil } }
    private lazy var band: Band = { let new = Band(); new.isHidden = true; addSubview(new); return new }()
    private var dragPoint: Point?, autoscroll: EventLoop.Timer?
    private var renameSoon: EventLoop.Timer?

    func index(at p: Point) -> Int? {
        indexes(in: Rect(p.x, p.y, 1, 1)).clamped(to: 0..<items.count).first { i in
            let r = rect(of: i)
            return r.contains(p) && grips(of: i).contains { $0.offsetBy(r.x, r.y).contains(p) }
        }
    }

    override func mouseDown(_ event: MouseEvent) {
        renameSoon?.cancel()
        let p = event.location, m = event.modifiers
        guard let i = index(at: p) else {
            let before = m.isDisjoint(with: [.command, .shift]) ? [] : selection
            if before.isEmpty { select([]) }
            press = .frame(from: p, before: before)
            return
        }
        if canUnfold, items[i].file.isFolder, triangle(of: i).contains(p) { return unfold(i, !items[i].isExpanded, all: m.contains(.option)) }
        if event.clickCount == 2, m.isDisjoint(with: [.command, .shift]) {
            press = nil
            guard canChoose(i) else { return }
            if !selection.contains(items[i].file.path) { select(only: i) }
            owner?.open(selectedFiles, from: self)
            return
        }
        if m.contains(.command) { toggle(i); press = selection.contains(items[i].file.path) ? .item(i, at: p, alone: false, mayRename: false) : nil }
        else if m.contains(.shift) { extend(to: i); press = .item(i, at: p, alone: false, mayRename: false) }
        else {
            let was = selection.contains(items[i].file.path)
            if !was { select(only: i) }
            if !was, !canDrag(i, at: p) { press = .frame(from: p, before: []); return }
            press = .item(i, at: p, alone: was, mayRename: was && owner?.isChoosing != true && selection.count == 1 && isFocused && nameRect(of: i).contains(p))
        }
    }
    /// The triangle that unfolds a folder.
    func triangle(of index: Int) -> Rect { Rect(0, 0, 0, 0) }

    override func mouseDragged(_ event: MouseEvent) {
        let p = event.location
        switch press {
        case .item(let i, let start, _, _):
            guard abs(p.x - start.x) + abs(p.y - start.y) > 5, items.indices.contains(i) else { return }
            press = nil
            startDrag(from: i, at: start)
        case .frame:
            dragPoint = convertToWindow(p)
            extendFrame()
            let outside = p.y < visible.y || p.y > visible.y + visible.height
            if outside, autoscroll == nil {
                autoscroll = Application.shared.loop.schedule(after: 1 / 60, every: 1 / 60) { [weak self] in
                    guard let self, let dragPoint else { return }
                    let at = convertFromWindow(dragPoint).y, over = at < visible.y ? at - visible.y : at - visible.y - visible.height
                    if over != 0, let scroller { scroller.scroll(to: Point(scroller.offset.x, scroller.offset.y + max(-24, min(24, over / 4))), animated: false) }
                    extendFrame()
                }
            } else if !outside { autoscroll?.cancel(); autoscroll = nil }
        case nil: break
        }
    }
    private func extendFrame() {
        guard let dragPoint, case .frame(let from, let before) = press else { return }
        var p = convertFromWindow(dragPoint)
        p = Point(max(0, min(bounds.width, p.x)), max(0, min(max(bounds.height, visible.y + visible.height), p.y)))
        let r = Rect(min(from.x, p.x), min(from.y, p.y), abs(from.x - p.x), abs(from.y - p.y))
        guard frame_ != nil || r.width + r.height > 4 else { return }
        frame_ = r
        let hit = indexes(in: r).clamped(to: 0..<items.count).filter { i in
            let own = rect(of: i)
            return grips(of: i).contains { $0.offsetBy(own.x, own.y).intersects(r) }
        }.map { items[$0].file.path }
        (anchor, lead) = (hit.first, hit.last)
        apply(before.symmetricDifference(hit))
    }
    override func mouseUp(_ event: MouseEvent) {
        if case .item(let i, _, true, let mayRename) = press, items.indices.contains(i) {
            if mayRename {
                // Not if this was the first half of a double click.
                let path = items[i].file.path
                renameSoon = Application.shared.loop.schedule(after: 0.5) { [weak self] in
                    if let self, selection == [path] { beginRenaming() }
                }
            } else { select(only: i) }
        }
        endPress()
    }
    private func endPress() {
        (press, frame_, dragPoint) = (nil, nil, nil)
        autoscroll?.cancel()
        autoscroll = nil
    }

    override func menu(for event: MouseEvent) -> Menu? {
        renameSoon?.cancel()
        if let i = index(at: event.location) {
            if !selection.contains(items[i].file.path) { select(only: i) }
            focus()
            return owner?.menu(for: selectedFiles, in: self)
        }
        select([])
        return owner?.menu(for: [], in: self)
    }

    // MARK: Dragging out

    /// The files that are on their way, so that they can keep their places among
    /// each other.
    private(set) static var dragged: (view: ItemsView, from: Point, rects: [String: Rect])?
    private func startDrag(from i: Int, at start: Point) {
        renameSoon?.cancel()
        let files = selectedFiles.map(\.path)
        guard !files.isEmpty else { return }
        // What is selected around the mouse, as it lies there.
        let near = Rect(start.x - 220, start.y - 160, 440, 320)
        let seen = selectedIndexes.filter { shown[$0] != nil && rect(of: $0).intersects(near) }.prefix(30)
        let all = seen.reduce(Rect(start.x - 1, start.y - 1, 2, 2)) { $0.union(rect(of: $1)) }.intersection(near.insetBy(-60))
        let count = files.count
        Self.dragged = (self, start, Dictionary(selectedIndexes.map { (items[$0].file.path, rect(of: $0)) }) { a, _ in a })
        beginDrag(files: files, size: Size(all.width + 24, all.height + 12), grab: Point(start.x - all.x + 4, start.y - all.y + 8)) { [weak self] _ in
            Self.dragged = nil
            self?.endPress()
        } draw: { canvas in
            canvas.translated(4 - all.x, 8 - all.y) {
                canvas.faded(0.8) {
                    for i in seen {
                        let r = rect(of: i)
                        canvas.translated(r.x, r.y) { shown[i]!.drawDragged(canvas) }
                    }
                }
                guard count > 1 else { return }
                let text = TextLayout("\(count)", font: Font(size: 11, weight: 700), color: Color(1, 1, 1))
                let w = max(18, text.width + 11), r = Rect(min(start.x + 8, all.x + all.width + 18 - w), max(all.y - 6, start.y - 24), w, 18)
                canvas.fill(r, radius: 9, theme.destructive)
                canvas.draw(text, at: Point(r.x + (w - text.width) / 2, r.y + 9 - text.height / 2))
            }
        }
        endPress()
    }

    // MARK: Dropping here

    private(set) var dropTarget: (path: String, index: Int?)? {
        didSet {
            guard dropTarget?.path != oldValue?.path || dropTarget?.index != oldValue?.index else { return }
            for i in [dropTarget?.index, oldValue?.index] { if let i { redraw(i) } }
            setNeedsDisplay()
        }
    }
    private var springs: EventLoop.Timer?
    private var springPath: String?
    override var dropCanCopyOrMove: Bool { true }

    override func dropMoved(_ drop: Drop) -> Drop.Operation {
        guard drop.hasFiles else { return .none }
        let i = index(at: drop.location).flatMap { items[$0].file.isFolder && !items[$0].file.isBroken ? $0 : nil }
        // A file does not take others, but its folder does.
        let target = i.map { items[$0].file.path } ?? folder
        scrollWhileDropping(drop.location)
        guard !target.isEmpty else { dropTarget = nil; return .none }
        let operation = Self.operation(for: drop, into: target)
        dropTarget = operation == .none ? nil : (target, i)
        if springPath != (operation == .none ? nil : i.map { items[$0].file.path }) {
            springs?.cancel()
            springPath = operation == .none ? nil : i.map { items[$0].file.path }
            if let springPath {
                springs = Application.shared.loop.schedule(after: 0.9) { [weak self] in
                    guard let self, let i = places[springPath] else { return }
                    dropTarget = nil
                    owner?.spring(into: items[i].file, from: self)
                }
            }
        }
        return operation
    }
    /// What happens unless the user holds a key: files stay on their disk by
    /// moving, and are copied to another one.
    static func operation(for drop: Drop, into folder: String) -> Drop.Operation {
        let folder = AppsFolder.target(folder)
        guard access(folder, W_OK) == 0 || folder == AppsFolder.own else { return .none }
        guard let files = drop.files else { return .copy } // Not known yet.
        guard let first = files.first else { return .none }
        // A folder does not go into itself.
        if files.contains(where: { (folder + "/").hasPrefix($0 + "/") }) { return .none }
        if Trash.shared.contains(folder) { return .move }
        if files.allSatisfy({ ($0 as NSString).deletingLastPathComponent == folder }) {
            return Application.shared.modifiers.contains(.option) ? .copy : .none
        }
        // Apps of the system stay where they are; there is a link to them then.
        if files.contains(where: AppsFolder.isEntry) { return .copy }
        return FileWork.sameDisk(first, folder + "/x") ? .move : .copy
    }
    private func scrollWhileDropping(_ p: Point) {
        let edge = 28.0, r = visible
        let over = p.y < r.y + edge ? p.y - r.y - edge : p.y > r.y + r.height - edge ? p.y - r.y - r.height + edge : 0
        dragPoint = convertToWindow(p)
        if over == 0 { autoscroll?.cancel(); autoscroll = nil } else if autoscroll == nil {
            autoscroll = Application.shared.loop.schedule(after: 1 / 60, every: 1 / 60) { [weak self] in
                guard let self, let dragPoint, let scroller else { return }
                let p = convertFromWindow(dragPoint), r = visible
                let over = p.y < r.y + edge ? p.y - r.y - edge : p.y > r.y + r.height - edge ? p.y - r.y - r.height + edge : 0
                scroller.scroll(to: Point(scroller.offset.x, scroller.offset.y + max(-14, min(14, over / 2))), animated: false)
            }
        }
    }
    override func dropExited() {
        dropTarget = nil
        springs?.cancel()
        (springPath, dragPoint) = (nil, nil)
        autoscroll?.cancel()
        autoscroll = nil
    }
    override func dropped(_ files: [String], _ drop: Drop) {
        let i = index(at: drop.location).flatMap { items[$0].file.isFolder ? $0 : nil }
        let target = i.map { items[$0].file.path } ?? folder
        guard !target.isEmpty else { return }
        owner?.drop(files, into: target, drop.operation)
    }

    // MARK: Renaming

    private(set) var renaming: (path: String, field: TextField)?
    func beginRenaming() {
        renameSoon?.cancel()
        guard selection.count == 1, let path = selection.first, let i = places[path], renaming == nil, owner != nil, path != "/", !items[i].file.isDisk, !items[i].file.isStack, !items[i].file.isStack, !items[i].file.isInstalled else { return }
        scroll(to: i)
        let file = items[i].file, field = TextField(file.title)
        field.accessibilityLabel = tr("Name")
        field.onSubmit = { [unowned self] _ in endRenaming(keep: true); return true }
        field.onCancel = { [unowned self] in endRenaming(keep: false); return true }
        // A click anywhere else takes the new name.
        field.onLeave = { [unowned self] in endRenaming(keep: true, focus: false) }
        field.onChange = { [unowned self] _ in if let renaming { place(renaming) } }
        renaming = (path, field)
        addSubview(field)
        place(renaming!)
        base?.focus(field)
        let ending = file.hasSize ? (file.name as NSString).pathExtension : ""
        field.select(0..<(file.title.utf16.count - (ending.isEmpty ? 0 : ending.utf16.count + 1)))
        redraw(i)
    }
    private func place(_ renaming: (path: String, field: TextField)) {
        guard let i = places[renaming.path] else { return }
        let name = nameRect(of: i), needed = TextLayout(renaming.field.text, font: Font(size: 13), color: theme.text).width + 24
        let room = nameAlignment == .center ? min(bounds.width - 8, 320) : max(80, bounds.width - name.x - 4)
        let width = max(min(needed, room), min(name.width, room), 60), height = 24.0
        var x = nameAlignment == .center ? name.x + (name.width - width) / 2 : name.x - 4
        x = max(2, min(bounds.width - width - 2, x))
        renaming.field.frame = Rect(x.rounded(), nameAlignment == .center ? name.y - 2 : (name.y + (name.height - height) / 2).rounded(), width.rounded(), height)
    }
    private func endRenaming(keep: Bool, focus: Bool = true) {
        guard let (path, field) = renaming else { return }
        renaming = nil
        let name = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        field.onLeave = {}
        if focus, field.isFocused { self.focus() }
        field.removeFromSuperview()
        if let i = places[path] {
            redraw(i)
            if keep, !name.isEmpty, name != items[i].file.title { owner?.rename(items[i].file, to: name) }
        }
    }

    // MARK: Keyboard

    override var acceptsFocus: Bool { true }
    override func focusChanged() { redrawAll() }
    override func windowActivityChanged() { redrawAll() }
    var hasKeyboard: Bool { isFocused && base?.isKey == true || renaming != nil }
    private var typed = (text: "", time: 0.0)

    override func keyDown(_ event: KeyEvent) -> Bool {
        let shift = event.modifiers.contains(.shift), others = event.modifiers.subtracting(.shift)
        func go(_ i: Int?) -> Bool {
            guard let i, items.indices.contains(i) else { return true }
            if shift, anchor != nil { extend(to: i) } else { select(only: i) }
            scroll(to: i)
            return true
        }
        let current = lead.flatMap { places[$0] }
        switch (event.key, others) {
        case (.up, []), (.down, []), (.left, []), (.right, []):
            let isSide = event.key == .left || event.key == .right, forward = (event.key == .right) != Theme.isRightToLeft
            if isSide, canUnfold {
                guard let current else { return true }
                if items[current].file.isFolder, items[current].isExpanded != forward { unfold(current, forward, all: false) }
                else if !forward, let parent = items[..<current].lastIndex(where: { $0.level < items[current].level }) { return go(parent) }
                return true
            }
            if isSide, owner?.sideKey(forward: forward, in: self) == true { return true }
            guard !items.isEmpty else { return true }
            guard let current else {
                defer { next = nil }
                return go(next ?? (event.key == .up || event.key == .left ? items.count - 1 : 0))
            }
            return go(neighbor(of: current, event.key))
        case (.right, .option) where canUnfold, (.left, .option) where canUnfold:
            for i in selectedIndexes.reversed() where items[i].file.isFolder { unfold(i, (event.key == .right) != Theme.isRightToLeft, all: true) }
            return true
        case (.home, []), (.up, .option): return items.isEmpty ? true : go(0)
        case (.end, []), (.down, .option): return items.isEmpty ? true : go(items.count - 1)
        case (.pageDown, []), (.pageUp, []):
            guard !items.isEmpty else { return true }
            let from = rect(of: current ?? 0), step = max(20, visible.height - from.height) * (event.key == .pageDown ? 1 : -1)
            let goal = Rect(from.x + from.width / 2, max(0, min(contentHeight - 1, from.y + from.height / 2 + step)), 1, 1)
            return go(indexes(in: goal).clamped(to: 0..<items.count).first ?? (step > 0 ? items.count - 1 : 0))
        case (.down, .command): if !selection.isEmpty { owner?.open(selectedFiles, from: self) }; return true
        case (.up, .command): owner?.goUp(from: self); return true
        // The button of the window is meant then.
        case (.returnKey, []) where owner?.isChoosing == true: return false
        case (.returnKey, []): if !event.isRepeat { beginRenaming() }; return true
        case (.space, []) where typed.text.isEmpty || EventLoop.now - typed.time > 1: if !event.isRepeat { owner?.quickPreview() }; return true
        case (.escape, []): return owner?.escape(in: self) ?? false
        case (.escape, _), (.tab, _): return false
        default:
            guard others.isEmpty, !event.characters.isEmpty else { return false }
            let now = EventLoop.now
            if ["/", "~"].contains(event.characters), typed.text.isEmpty || now - typed.time > 1, owner?.pathTyped(event.characters) == true { return true }
            typed = (now - typed.time < 1 ? typed.text + event.characters : event.characters, now)
            if let match = match(typed.text) { select(only: match); scroll(to: match) }
            return true
        }
    }
    /// The first name that begins like this, or else the one that follows in the
    /// alphabet.
    private func match(_ text: String) -> Int? {
        if let i = items.firstIndex(where: { $0.file.title.range(of: text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }) { return i }
        return items.indices.filter { items[$0].file.title.localizedStandardCompare(text) == .orderedDescending }
            .min { items[$0].file.title.localizedStandardCompare(items[$1].file.title) == .orderedAscending }
    }

    override func canPerform(_ command: EditCommand) -> Bool {
        command == .selectAll ? !items.isEmpty : owner?.canPerform(command, in: self) ?? false
    }
    override func title(of command: EditCommand) -> String? { owner?.title(of: command, in: self) }
    override func perform(_ command: EditCommand) {
        if command != .selectAll { owner?.perform(command, in: self); return }
        guard !items.isEmpty else { return }
        (anchor, lead) = (items[0].file.path, items.last!.file.path)
        apply(Set(items.map(\.file.path)))
    }

    // MARK: Accessibility

    override var accessibility: Accessibility? {
        var element = Accessibility(.list, label: accessibilityLabel ?? tr("Files"))
        element.allowsMultipleSelection = true
        return element
    }
    override var accessibilityFocus: UInt64 { lead.flatMap { places[$0] }.flatMap { shown[$0] }?.accessibilityID ?? accessibilityID }
}

/// One file on the screen.
final class ItemView: View {
    unowned let list: ItemsView
    let index: Int
    private var image: Image?
    /// Text is laid out once for each column.
    var texts: [CachedText] = []
    var facts: [RowsView.Column: String] = [:]
    var name: (text: String, width: Double, layout: TextLayout, color: Color)?
    private(set) var isDragged = false

    init(_ list: ItemsView, _ index: Int) { self.list = list; self.index = index; super.init() }
    var item: Item { list.items[index] }
    var isSelected: Bool { list.selection.contains(item.file.path) && !isDragged }
    var isTarget: Bool { list.dropTarget?.index == index }
    var isRenamed: Bool { list.renaming?.path == item.file.path }

    /// Its picture, which may take a moment.
    func icon(points: Double) -> Image? {
        let pixels = max(16, Int((points * (base?.scale ?? 1)).rounded()))
        if let image, max(image.width, image.height) >= pixels { return image }
        image = Icons.shared.image(item.file.subject, pixels: pixels) { [weak self] new in self?.image = new; self?.setNeedsDisplay() } ?? image
        return image
    }
    override var drawingOutset: Double { 2 }
    override func draw(_ canvas: Canvas) {
        if list.canChoose(index) { list.draw(index, in: self, on: canvas) } else { canvas.faded(0.4) { list.draw(index, in: self, on: canvas) } }
    }
    func drawDragged(_ canvas: Canvas) {
        isDragged = true
        list.draw(index, in: self, on: canvas)
        isDragged = false
    }

    override var accessibility: Accessibility? {
        let file = item.file
        var element = Accessibility(.listItem, label: ([file.title, file.kind] + file.tags).joined(separator: ", "))
        element.isSelected = isSelected
        element.position = .init(index, list.items.count)
        if list.canUnfold, file.isFolder { element.isExpanded = item.isExpanded }
        element.isEnabled = list.canChoose(index)
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { list.reveal([item.file.path]) }
}

/// The frame that the mouse draws around files.
private final class Band: View {
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.text.opacity(0.10))
        canvas.stroke(bounds.insetBy(0.5), width: 1, theme.text.opacity(0.28))
    }
}
