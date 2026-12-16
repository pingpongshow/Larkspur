import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Below the list: how the whole computer does, with what the tab is about.
final class Summary: View {
    var tab = Tab.cpu { didSet { if tab != oldValue { build() } } }
    private let monitor = Monitor.shared
    private var left: Facts?, right: Facts?, graph: Graph!, title = Label("", font: Font(size: 10.5, weight: 600), isSecondary: true, alignment: .center)
    static let height = 108.0

    init(_ tab: Tab) { self.tab = tab; super.init(); build() }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        (left, right) = (Facts(), Facts())
        graph = Graph(heading) { [unowned self] in (left?.spoken ?? "") + " " + (right?.spoken ?? "") }
        title.text = heading.uppercased()
        for view in [left!, graph!, right!, title] as [View] { addSubview(view) }
        update()
        setNeedsLayout()
        setNeedsDisplay()
    }
    private var heading: String {
        switch tab { case .cpu: tr("CPU Load"); case .memory: tr("Memory Pressure"); case .energy: tr("Energy Impact"); case .disk: tr("Data per Second"); case .network: tr("Data per Second") }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator)
    }
    override func layout() {
        let gap = 14.0, wide = min(230, max(120, (bounds.width - 4 * gap - 150) / 2)), middle = max(40, bounds.width - 2 * wide - 4 * gap), height = bounds.height - 22
        let rtl = Theme.isRightToLeft
        left!.frame = Rect(rtl ? bounds.width - gap - wide : gap, 11, wide, height)
        right!.frame = Rect(rtl ? gap : bounds.width - gap - wide, 11, wide, height)
        title.frame = Rect(2 * gap + wide, 9, middle, 14)
        graph.frame = Rect(2 * gap + wide, 26, middle, bounds.height - 26 - 11)
    }

    func update() {
        let load = monitor.load, past = monitor.history
        func percent(_ n: Double) -> String { tr("\((n * 100).formatted(.number.precision(.fractionLength(1))))%") }
        func rate(_ n: Double) -> String { FileSize.text(Int64(n)) + "/s" }
        func band(_ color: Color, _ value: (ComputerLoad) -> Double) -> Graph.Band { Graph.Band(values: past.map(value), color: color) }
        switch tab {
        case .cpu:
            left!.show([(tr("System"), percent(load.system), Colors.system), (tr("User"), percent(load.user), Colors.user), (tr("Idle"), percent(load.idle), nil)])
            right!.show([(tr("Threads"), load.threads.formatted(), nil), (tr("Processes"), monitor.processCount.formatted(), nil), ("GPU", load.gpu.map(percent) ?? "–", nil)])
            (graph.top, graph.isStacked) = (1, true)
            graph.show([band(Colors.system, \.system), band(Colors.user, \.user)])
        case .memory:
            let m = load.memory
            left!.show([(tr("Physical Memory"), FileSize.text(m.total), nil), (tr("Memory Used"), FileSize.text(m.used), nil), (tr("Cached Files"), FileSize.text(m.cached), nil),
                        (tr("Swap Used"), FileSize.text(m.swapUsed), nil)])
            right!.show([(tr("App Memory"), FileSize.text(m.apps), nil), (tr("Kernel"), FileSize.text(m.kernel), nil), (tr("Compressed"), FileSize.text(m.compressed), nil)])
            (graph.top, graph.isStacked) = (1, false)
            // As a whole in the colour of now.
            graph.show([band(Self.color(of: m)) { Self.pressure(of: $0.memory) }])
        case .energy:
            let battery = Battery.shared
            left!.show(battery.exists ? [(tr("Remaining Charge"), battery.percent, nil), (tr("Power"), battery.isPluggedIn ? tr("Adapter") : tr("Battery"), nil), ("", battery.summary, nil)] : [(tr("Power"), tr("Adapter"), nil)])
            let awake = monitor.entries.filter(\.keepsAwake).map(\.name)
            right!.show([(tr("Impact of All"), (monitor.energy.last ?? 0).formatted(.number.precision(.fractionLength(1))), nil), (tr("Preventing Sleep"), awake.isEmpty ? tr("None") : Set(awake).sorted().joined(separator: ", "), nil)])
            (graph.top, graph.isStacked) = (nil, false)
            graph.show([Graph.Band(values: monitor.energy, color: Colors.user)])
        case .disk:
            left!.show([(tr("Reads In"), load.read.count.formatted(), Colors.user), (tr("Writes Out"), load.written.count.formatted(), Colors.system), ("Reads/s", Int(load.read.countRate).formatted(), nil), ("Writes/s", Int(load.written.countRate).formatted(), nil)])
            right!.show([(tr("Data Read"), FileSize.text(load.read.total), nil), (tr("Data Written"), FileSize.text(load.written.total), nil), ("Read/s", rate(load.read.rate), nil), ("Written/s", rate(load.written.rate), nil)])
            (graph.top, graph.isStacked) = (nil, false)
            graph.show([band(Colors.user, \.read.rate), band(Colors.system, \.written.rate)])
        case .network:
            left!.show([(tr("Packets In"), load.received.count.formatted(), Colors.user), (tr("Packets Out"), load.sent.count.formatted(), Colors.system), (tr("Packets In/s"), Int(load.received.countRate).formatted(), nil), (tr("Packets Out/s"), Int(load.sent.countRate).formatted(), nil)])
            right!.show([(tr("Data Received"), FileSize.text(load.received.total), nil), (tr("Data Sent"), FileSize.text(load.sent.total), nil), ("Received/s", rate(load.received.rate), nil), ("Sent/s", rate(load.sent.rate), nil)])
            (graph.top, graph.isStacked) = (nil, false)
            graph.show([band(Colors.user, \.received.rate), band(Colors.system, \.sent.rate)])
        }
    }
    /// What is taken, and how much programs wait for more.
    static func pressure(of m: ComputerLoad.Memory) -> Double { m.total == 0 ? 0 : min(1, max(Double(m.used) / Double(m.total), m.pressure * 2)) }
    static func color(of m: ComputerLoad.Memory) -> Color {
        let left = m.total == 0 ? 1 : Double(m.available) / Double(m.total)
        return m.pressure > 0.2 || left < 0.04 ? Colors.system : m.pressure > 0.05 || left < 0.12 ? Colors.tight : Colors.good
    }

    /// Names and values in lines.
    final class Facts: View {
        typealias Fact = (name: String, value: String, color: Color?)
        private var facts: [Fact] = [], caches: [(CachedText, CachedText)] = []
        var spoken: String { facts.map { $0.name.isEmpty ? $0.value : "\($0.name): \($0.value)" }.joined(separator: ", ") }
        func show(_ new: [Fact]) {
            guard new.map({ $0.name + "\n" + $0.value }) != facts.map({ $0.name + "\n" + $0.value }) || new.map(\.color) != facts.map(\.color) else { return }
            while caches.count < new.count { caches.append((CachedText(), CachedText())) }
            facts = new
            setNeedsDisplay()
        }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 5, theme.text.opacity(0.035))
            let height = min(22, (bounds.height - 6) / Double(max(4, facts.count))), rtl = Theme.isRightToLeft
            for (i, fact) in facts.enumerated() {
                let y = 3 + Double(i) * height, row = Rect(10, y, bounds.width - 20, height)
                let value = TextLayout(fact.value, font: Font(size: 12, weight: 500), color: theme.text).width.rounded(.up) + 1, room = min(value, fact.name.isEmpty ? row.width : row.width * 0.62)
                if !fact.name.isEmpty {
                    caches[i].0.draw(fact.name + ":", in: Rect(rtl ? row.x + room + 6 : row.x, y, row.width - room - 6, height), font: Font(size: 12), color: theme.secondaryText, on: canvas)
                }
                caches[i].1.draw(fact.value, in: Rect(rtl ? row.x : row.x + row.width - room, y, room, height), font: Font(size: 12, weight: 500), color: fact.color ?? theme.text, alignment: .trailing, on: canvas)
                if i < facts.count - 1 { canvas.fill(Rect(row.x, y + height - 0.5, row.width, 0.5), theme.text.opacity(0.08)) }
            }
        }
        override var accessibility: Accessibility? { Accessibility(.label, value: spoken) }
    }
}
