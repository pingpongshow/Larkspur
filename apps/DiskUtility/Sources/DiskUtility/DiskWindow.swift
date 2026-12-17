import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class DiskWindow {
    private(set) static var current: DiskWindow?
    static func show(token: String? = nil) {
        if current == nil { current = DiskWindow() }
        current!.window.activate(token: token)
    }
    let window: Window
    private let side = SourceList<String>(), holder = DiskHolder(), new = ToolbarButton(.plus, tr("New Image")) {}, tree = DiskTree.shared
    /// The Mac's tools, for what is chosen.
    private let firstAid = ToolbarButton(.firstAid, tr("First Aid")) {}, partition = ToolbarButton(.pie, tr("Partition")) {}, erase = ToolbarButton(.eraser, tr("Erase", context: "tool")) {},
        restore = ToolbarButton(.restore, tr("Restore")) {}, mount = ToolbarButton(.eject, tr("Unmount")) {}
    private var observation: Observation?, isEmpty = true
    private(set) var selected: String?
    var node: DiskNode? { selected.flatMap(tree.find) }

    private init() {
        window = Window(title: tr("Disk Utility"), size: Size(880, 600), minimumSize: Size(660, 420), toolbar: Toolbar(trailing: [firstAid, partition, erase, restore, mount, new]), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: BelowToolbar(holder), length: 230, limits: 180...340)))
        side.accessibilityLabel = tr("Disks")
        side.onSelect = { [unowned self] id in selected = id; refresh() }
        side.menuOf = { [unowned self] id in select(id); return node.map { Menu(Actions.items($0, self)) } }
        new.menuOnPress = { Menu(Actions.imageItems()) }
        firstAid.action = { [unowned self] in if let node { Actions.check(node, self) } }
        erase.action = { [unowned self] in if let node { Actions.erase(node, self) } }
        restore.action = { [unowned self] in if let node { Actions.restore(node, self) } }
        partition.action = { [unowned self] in if let disk = selected.flatMap(tree.whole), let gap = Actions.largestGap(disk) { Actions.add(disk, gap, self) } }
        mount.action = { [unowned self] in if let node { Actions.mountOrUnmount(node, self) } }
        observation = tree.observe { [unowned self] in refresh() }
        Work.shared.onChange = { [weak self] in self?.refresh() }
        window.onClose = { [unowned self] in observation = nil; Work.shared.onChange = {}; Self.current = nil }
        refresh()
    }
    func select(_ id: String) { (selected, side.selected) = (id, id); refresh() }
    /// Shows what is there now.
    func refresh() {
        func entries(_ nodes: [DiskNode]) -> [SourceList<String>.Entry] {
            nodes.flatMap { disk -> [SourceList<String>.Entry] in
                func list(_ node: DiskNode, _ level: Int) -> [SourceList<String>.Entry] {
                    // What is inside an encrypted part stands for it.
                    [.init(node.id, node.name, node.symbol, level: min(level, 2))] + node.children.filter { !$0.isContainer }.flatMap { list($0, level + 1) }
                }
                return list(disk, 0)
            }
        }
        let all = tree.all
        side.groups = [(tr("Inside"), entries(all.filter { !$0.isExternal })), (tr("Plugged In"), entries(all.filter { $0.isExternal && $0.kind != .image })), (tr("Images"), entries(all.filter { $0.kind == .image }))]
        if selected.flatMap(tree.find) == nil { selected = all.first?.id; side.selected = selected }
        let disk = selected.flatMap(tree.whole)
        holder.show(node, of: disk, busy: disk.flatMap { disk in Work.shared.now[disk.id].map { ($0, Work.shared.part[disk.id] ?? tree.jobs.first { $0.progress != nil && !Set($0.objects).isDisjoint(with: disk.all.map(\.id)) }?.progress) } },
                    nothing: !tree.hasLooked ? "" : tree.exists ? tr("No disks were found.") : tr("The service for disks does not run."), self)
        window.title = node?.name ?? tr("Disk Utility")
        updateTools(disk)
        if isEmpty, node != nil { isEmpty = false; side.focus() }
        MainMenu.refresh()
    }
    private func updateTools(_ disk: DiskNode?) {
        let tools = node.map { Actions.tools($0, self) } ?? .init(), isBusy = disk.map { Work.shared.now[$0.id] != nil } ?? false
        firstAid.isEnabled = tools.canCheck && !isBusy
        erase.isEnabled = tools.canErase && !isBusy
        restore.isEnabled = tools.canErase && !isBusy
        partition.isEnabled = disk.flatMap(Actions.largestGap) != nil && !isBusy
        mount.isEnabled = tools.mount != nil && !isBusy
        mount.label = tools.mount == false ? tr("Mount") : tr("Unmount")
        mount.symbol = tools.mount == false ? .mountUp : .eject
    }
    /// Says why something could not be done, unless the user knows.
    func tell(_ title: String, _ failure: Work.Failure?) {
        guard let failure, !failure.isQuiet else { return }
        Alert(title, message: failure.message, style: .warning).show(on: window)
    }
}

extension DiskNode {
    var symbol: Symbol {
        switch kind {
        case .drive: isExternal ? .stick : .drive
        case .image: .document
        case .part: isEncrypted ? .lock : .part
        case .unlocked: .part
        }
    }
    var kindText: String {
        switch kind {
        case .drive: isExternal ? tr("Disk that is plugged in") : tr("Disk inside the computer")
        case .image: tr("Disk image")
        case .part: isContainer ? tr("Room for more parts") : tr("Part \(number)")
        case .unlocked: tr("Inside of an encrypted part")
        }
    }
    var subtitle: String {
        [FileSize.text(size), isWhole && !table.isEmpty ? table == "gpt" ? tr("GUID partition table") : table == "dos" ? tr("MBR partition table") : table : Format.title(format, version), kindText].joined(separator: " · ")
    }
    /// Used and free, of one that is open.
    var usage: (used: Int64, free: Int64)? {
        guard let place = mounts.first else { return nil }
        var info = statvfs()
        guard statvfs(place, &info) == 0, info.f_blocks > 0 else { return nil }
        let unit = Int64(info.f_frsize)
        return (Int64(info.f_blocks - info.f_bfree) * unit, Int64(info.f_bavail) * unit)
    }
}
extension Symbol {
    static let drive = Symbol(path: "M4.6 4.4 H15.4 L17 11.4 V15.6 H3 V11.4 Z M3 11.4 H17 M13.6 13.5 H14.4")
    static let stick = Symbol(path: "M6.4 8 H13.600 V15.600 A1.6 1.6 0 0 1 12 17.200 H8 A1.6 1.6 0 0 1 6.400 15.600 Z M7.800 8 V3 H12.200 V8 M9.400 5.200 V5.800 M10.600 5.200 V5.800")
    static let part = Symbol(path: "M4 5.600 C4 2.800 16 2.800 16 5.600 V14.400 C16 17.200 4 17.200 4 14.400 Z M4 5.600 C4 8.400 16 8.400 16 5.600 M4 10 C4 12.800 16 12.800 16 10")
}

/// The page of a disk, and what goes on with it.
final class DiskHolder: View {
    private var page: View?, shown: (node: DiskNode, disk: DiskNode, isBusy: Bool)?
    private let words = Label("", font: Font(size: 14), isSecondary: true, alignment: .center, maxLines: 3), strip = BusyStrip()
    init() { super.init(); addSubview(words); addSubview(strip); strip.isHidden = true }
    func show(_ node: DiskNode?, of disk: DiskNode?, busy: (String, Double?)?, nothing: String, _ owner: DiskWindow) {
        words.text = node == nil ? nothing : ""
        if strip.isHidden != (busy == nil) { strip.isHidden = busy == nil; setNeedsLayout() }
        if let busy { strip.show(busy.0, busy.1) }
        guard let node, let disk else { page?.removeFromSuperview(); (page, shown) = (nil, nil); return }
        if let shown, shown.node == node, shown.disk == disk, shown.isBusy == (busy != nil) { return }
        let offset = shown?.node.id == node.id ? (page as? ScrollView)?.offset : nil
        shown = (node, disk, busy != nil)
        page?.removeFromSuperview()
        let scroller = ScrollView(Stack(.vertical, spacing: 18, insets: Insets(top: 20, left: 24, bottom: 24, right: 24), alignment: .fill, Self.views(node, disk, busy != nil, owner)))
        scroller.background = { $0.windowBackground }
        page = scroller
        addSubview(scroller)
        arrangeSubviews([words, scroller, strip])
        layout()
        if let offset { scroller.scroll(to: offset, animated: false) }
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let foot = strip.isHidden ? 0 : 46.0
        page?.frame = Rect(0, 0, bounds.width, max(0, bounds.height - foot))
        strip.frame = Rect(0, bounds.height - 46, bounds.width, 46)
        words.frame = Rect(30, bounds.height * 0.42, bounds.width - 60, 60)
    }

    private static func views(_ node: DiskNode, _ disk: DiskNode, _ isBusy: Bool, _ owner: DiskWindow) -> [View] {
        var out: [View] = [DiskHead(node)]
        let buttons = Actions.buttons(node, owner)
        buttons.forEach { $0.isEnabled = $0.isEnabled && !isBusy }
        if !buttons.isEmpty { out.append(Flow(buttons)) }
        if node.isProtected { out.append(Note(node.isWhole ? tr("Larkspur runs from this disk, so it can’t be erased here. Parts that Larkspur does not need can.") : tr("Larkspur needs this to run, so it can’t be changed here."))) }
        if node.isWhole, !node.table.isEmpty {
            out.append(PartMap(node) { owner.select($0) })
            var rows: [View] = []
            let gaps = node.gaps.map { gap -> (Int64, View) in
                let add = Button(tr("Add…")) { Actions.add(node, gap, owner) }
                (add.accessibilityLabel, add.isEnabled) = (tr("Add a Part"), !isBusy && !node.isReadOnly)
                return (gap.offset, Row(tr("Free Space"), note: FileSize.text(gap.size), add))
            }
            let parts = node.children.filter { !$0.isContainer }.map { part -> (Int64, View) in (part.offset, LinkRow(part.name, value: "\(FileSize.text(part.size)) · \(Format.title(part.format, part.version))") { owner.select(part.id) }) }
            rows = (parts + gaps).sorted { $0.0 < $1.0 }.map(\.1)
            if !rows.isEmpty { out.append(Card(rows)) }
        } else if let usage = node.usage { out.append(UsageBar(node.size, usage.used, usage.free)) }
        var facts: [(String, String)] = node.facts
        if !node.mounts.isEmpty { facts.append((tr("Where"), node.mounts.joined(separator: ", "))) }
        facts += [(tr("Device"), node.device), (tr("Size"), tr("\(FileSize.text(node.size)) (\(node.size.formatted()) bytes)"))]
        if node.isReadOnly { facts.append((tr("Can be changed"), tr("No, it can only be read"))) }
        if !node.uuid.isEmpty { facts.append((tr("Number"), node.uuid)) }
        out.append(Card(facts.map { name, value in let label = Label(value, font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 2); return Row(name, label) }))
        return out
    }
}

/// Its picture, name and kind.
private final class DiskHead: View {
    private let node: DiskNode, title: Label, note: Label
    init(_ node: DiskNode) {
        self.node = node
        title = Label(node.name, font: Font(size: 20, weight: 600))
        title.isHeading = true
        note = Label(node.subtitle, font: Font(size: 12.5), isSecondary: true, maxLines: 2)
        super.init()
        addSubview(title); addSubview(note)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 60) }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width - 74
        title.frame = Rect(rtl ? 0 : 74, 8, w, 26)
        note.frame = Rect(rtl ? 0 : 74, 35, w, note.naturalSize(forWidth: w).height)
    }
    override func draw(_ canvas: Canvas) {
        let r = Rect(Theme.isRightToLeft ? bounds.width - 60 : 0, 0, 60, 60), scale = window?.scale ?? 1, pixels = Int((60 * scale).rounded())
        if let image = Icons.shared.image(node.isExternal ? .disk : .innerDisk, pixels: pixels, ready: { [weak self] _ in self?.setNeedsDisplay() }) { canvas.draw(image, in: r) } else { canvas.draw(node.symbol, in: r, size: 50, weight: 1.2, theme.accent) }
    }
}

/// Buttons side by side, in as many lines as they need.
private final class Flow: View {
    private let items: [View]
    init(_ items: [View]) { self.items = items; super.init(); items.forEach(addSubview) }
    private func arrange(_ width: Double, _ places: Bool) -> Double {
        var x = 0.0, y = 0.0, high = 0.0
        for item in items {
            let size = item.naturalSize()
            if x > 0, x + size.width > width { (x, y) = (0, y + high + 8) }
            if places { item.frame = Rect(Theme.isRightToLeft ? width - x - size.width : x, y, size.width, size.height) }
            (x, high) = (x + size.width + 8, size.height)
        }
        return y + high
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, arrange(width ?? 500, false)) }
    override func layout() { _ = arrange(bounds.width, true) }
}

private let partColors: [UInt32] = [0x4C8DF6, 0xF2994A, 0x35B37E, 0xA06CD5, 0xE5576B, 0x2BB3C0, 0xE0B13A]

/// The parts of a disk, as wide as they are large. A click goes to one.
private final class PartMap: View {
    private let disk: DiskNode, open: (String) -> Void, pieces: [(id: String?, name: String, size: Int64, color: Color?)]
    private var texts: [CachedText] = []
    private var hovered: Int? { didSet { if hovered != oldValue { setNeedsDisplay() } } }
    init(_ disk: DiskNode, _ open: @escaping (String) -> Void) {
        (self.disk, self.open) = (disk, open)
        let parts = disk.children.filter { !$0.isContainer }.enumerated().map { i, part in (part.offset, (Optional(part.id), part.name, part.size, Optional(Color(hex: partColors[i % partColors.count])))) }
        let gaps = disk.gaps.map { ($0.offset, (String?.none, tr("Free"), $0.size, Color?.none)) }
        pieces = (parts + gaps).sorted { $0.0 < $1.0 }.map(\.1)
        texts = pieces.flatMap { _ in [CachedText(), CachedText()] }
        super.init()
    }
    /// Small ones are wide enough to be seen and hit.
    private func places() -> [Rect] {
        let gap = 2.0, least = 14.0, room = bounds.width - gap * Double(max(0, pieces.count - 1)), whole = Double(pieces.reduce(0) { $0 + $1.size })
        guard whole > 0, room > 0 else { return [] }
        let wanted = pieces.map { max(least, room * Double($0.size) / whole) }, extra = wanted.reduce(0, +) - room, large = wanted.filter { $0 > 2 * least }.reduce(0, +)
        var x = 0.0
        return wanted.map { w in
            let w = w > 2 * least && large > 0 ? w - extra * w / large : w
            defer { x += w + gap }
            return Rect(Theme.isRightToLeft ? bounds.width - x - w : x, 0, w, bounds.height)
        }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, 54) }
    override func draw(_ canvas: Canvas) {
        canvas.clipped(to: bounds, radius: 10) {
            for (i, (piece, r)) in zip(pieces, places()).enumerated() {
                canvas.fill(r, piece.color.map { hovered == i ? $0.mixed(with: Color(1, 1, 1), 0.12) : $0 } ?? theme.text.opacity(0.09))
                guard r.width > 60 else { continue }
                let color = piece.color == nil ? theme.secondaryText : Color(1, 1, 1)
                texts[i * 2].draw(piece.name, in: Rect(r.x + 10, 10, r.width - 20, 17), font: Font(size: 12.5, weight: 600), color: color, on: canvas)
                texts[i * 2 + 1].draw(FileSize.text(piece.size), in: Rect(r.x + 10, 28, r.width - 20, 15), font: Font(size: 11), color: color.opacity(0.9), on: canvas)
            }
        }
    }
    private func piece(_ p: Point) -> Int? { places().firstIndex { $0.contains(p) }.flatMap { pieces[$0].id == nil ? nil : $0 } }
    override func mouseMoved(_ event: MouseEvent) { hovered = piece(event.location) }
    override func mouseExited() { hovered = nil }
    override func mouseDown(_ event: MouseEvent) { if let i = piece(event.location), let id = pieces[i].id { open(id) } }
    override var accessibility: Accessibility? { Accessibility(.label, label: tr("Parts", context: "disk"), value: pieces.map { "\($0.name), \(FileSize.text($0.size))" }.joined(separator: "; ")) }
}

/// How full something is.
private final class UsageBar: View {
    private let size: Int64, used: Int64, free: Int64
    private var texts = [CachedText(), CachedText()]
    init(_ size: Int64, _ used: Int64, _ free: Int64) { (self.size, self.used, self.free) = (size, used, free); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, 48) }
    override func draw(_ canvas: Canvas) {
        let part = max(0, min(1, Double(used) / Double(max(1, used + free)))), w = bounds.width, filled = part > 0 ? max(4, w * part) : 0, rtl = Theme.isRightToLeft
        canvas.clipped(to: Rect(0, 0, w, 22), radius: 7) {
            canvas.fill(Rect(0, 0, w, 22), theme.text.opacity(0.09))
            canvas.fill(Rect(rtl ? w - filled : 0, 0, filled, 22), part > 0.92 ? Color(hex: 0xE5576B) : Color(hex: partColors[0]))
        }
        texts[0].draw(tr("\(FileSize.text(used)) used"), in: Rect(rtl ? w / 2 : 0, 29, w / 2, 17), font: Font(size: 12.5), color: theme.text, on: canvas)
        texts[1].draw(tr("\(FileSize.text(free)) free"), in: Rect(rtl ? 0 : w / 2, 29, w / 2, 17), font: Font(size: 12.5), color: theme.secondaryText, alignment: .trailing, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.label, label: tr("Use"), value: tr("\(FileSize.text(used)) used, \(FileSize.text(free)) free")) }
}

/// At the bottom, while something is done.
private final class BusyStrip: View {
    private let label = Label("", font: Font(size: 12.5)), bar = ProgressBar()
    init() { super.init(); addSubview(label); addSubview(bar) }
    func show(_ text: String, _ value: Double?) { (label.text, bar.value) = (text + (value.map { " " + tr("\(Int(($0 * 100).rounded(.down)))%") } ?? ""), value) }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground); canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator) }
    override func layout() {
        let w = (bounds.width - 64) / 2, rtl = Theme.isRightToLeft
        label.frame = Rect(rtl ? w + 40 : 24, 14, w, 18)
        bar.frame = Rect(rtl ? 24 : w + 40, 20, w, 6)
    }
}

extension Symbol {
    static let firstAid = Symbol(path: "M2.6 10.6 H6.2 L8.2 5.6 L11.4 15 L13.4 10.6 H17.4")
    static let pie = Symbol(path: "M9 4 A6.6 6.6 0 1 0 15.6 10.6 H9 Z M11.2 2.6 A6.4 6.4 0 0 1 17.4 8.8 H11.2 Z")
    static let eraser = Symbol(path: "M3.8 12.8 L10.4 6.2 L15.2 11 L10.6 15.6 H6.6 Z M7.2 9.4 L12 14.2 M10.6 15.6 H16.6")
    static let restore = Symbol(path: "M4.6 10 A5.4 5.4 0 1 0 6.4 6 M3.8 3.4 V6.6 H7")
    static let mountUp = Symbol(path: "M10 15.6 V5.2 M5.8 9.2 L10 5 L14.2 9.2 M4 16 H16")
}
