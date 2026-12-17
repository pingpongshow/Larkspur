import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Everything about one process.
final class InfoWindow {
    private static var all: [RunningProcess.Key: InfoWindow] = [:]
    static func show(_ key: RunningProcess.Key) {
        if let open = all[key] { return open.window.activate() }
        guard let entry = Monitor.shared.entry(key) else { return Sound.alert() }
        all[key] = InfoWindow(entry)
    }

    private let window: Window
    private var entry: Entry, hasEnded = false
    private let parent = Button("") {}, quit = Button(tr("Quit…")) {}, sample = Button(tr("Sample")) {}, note = Label("", font: Font(size: 12), isSecondary: true)
    private let group = Label("", isSecondary: true), load = Label("", isSecondary: true)
    private let memory = Grid(), numbers = Grid(), facts = Grid(), files = TextView.scrolling()
    private var watching: Observation?

    private init(_ entry: Entry) {
        self.entry = entry
        window = Window(title: "\(entry.name) (\(entry.process.pid))", size: Size(520, 420), minimumSize: Size(420, 320))
        files.1.allowsEditing = false
        files.1.font = Font(size: 11.5, family: "monospace")
        files.1.textInset = Size(8, 6)
        files.1.accessibilityLabel = tr("Open Files and Connections")
        let parentRow = Stack(.horizontal, spacing: 8, [Label(tr("Parent Process:"), isSecondary: true), parent, Spacer(), Label(tr("User: \(entry.user)"), isSecondary: true)])
        let groupRow = Stack(.horizontal, spacing: 8, [group, Spacer(), load])
        func page(_ grid: Grid) -> View { Stack(.vertical, spacing: 8, insets: Insets(8), alignment: .fill, [grid]) }
        let tabs = TabView([(tr("Memory"), page(memory)), (tr("Statistics"), page(numbers)), (tr("Open Files"), files.0), (tr("Program"), page(facts))])
        let buttons = Stack(.horizontal, spacing: 8, [note, Spacer(), sample, quit])
        let stack = Stack(.vertical, spacing: 10, insets: Insets(16), alignment: .fill, [parentRow, groupRow, tabs, buttons]).stretching(tabs)
        window.content.addSubview(Filling(stack))
        quit.action = { [unowned self] in Ending.ask([self.entry], on: window) }
        quit.isEnabled = Ending.isPossible(entry.process)
        sample.action = { [unowned self] in SampleWindow.show(self.entry) }
        parent.action = { [unowned self] in if let above { Self.show(above.process.key) } }
        window.onClose = { Self.all[entry.process.key] = nil }
        watching = Monitor.shared.observe { [unowned self] in update() }
        update()
        readProgram()
        readFiles()
    }
    private var above: Entry? { Monitor.shared.entries.first { $0.process.pid == entry.process.parent && entry.process.parent > 0 } }

    private func update() {
        guard !hasEnded else { return }
        if let now = Monitor.shared.entry(entry.process.key) { entry = now } else {
            hasEnded = true
            (note.text, quit.isEnabled, sample.isEnabled) = (tr("This process has ended."), false, false)
            return
        }
        let p = entry.process
        parent.title = above.map { "\($0.name) (\($0.process.pid))" } ?? tr("None")
        parent.isEnabled = above != nil
        func text(_ field: Field) -> String { field.text(entry) }
        func size(_ n: Int64?) -> String { n.map(FileSize.text) ?? "–" }
        let leader = Monitor.shared.entries.first { $0.process.pid == p.group }
        group.text = tr("Process Group: \(leader.map { "\($0.name) (\(p.group))" } ?? String(p.group))")
        load.text = tr("% CPU: \(text(.load))")
        memory.show([(tr("Real Memory Size"), size(p.memory + p.shared)), (tr("Private Memory Size"), size(p.memory)), (tr("Shared Memory Size"), size(p.shared)),
                     (tr("Virtual Memory Size"), size(p.virtual)), (tr("Swapped Memory"), size(p.swapped)), (tr("Most Memory Used"), size(p.peak))])
        let switches = (p.wakeUps ?? 0) + (p.involuntary ?? 0)
        numbers.show([(tr("% CPU"), text(.load)), (tr("CPU Time"), text(.time)), (tr("Threads"), text(.threads)), (tr("Idle Wake Ups per Second"), text(.wakeUps)),
                      (tr("Context Switches"), p.wakeUps == nil ? "–" : switches.formatted()), (tr("Faults"), (p.minorFaults + p.majorFaults).formatted()), (tr("Pages Read from Disk"), p.majorFaults.formatted()),
                      (tr("Energy Impact"), text(.energy)), (tr("Bytes Read"), text(.read)), (tr("Bytes Written"), text(.written)),
                      (tr("Connections"), text(.connections)), (tr("Open Files"), text(.openFiles)), (tr("Nice"), String(p.nice)), (tr("State"), Self.name(p.state))])
    }
    private static func name(_ state: RunningProcess.State) -> String {
        switch state {
        case .running: tr("Running")
        case .sleeping, .idle: tr("Waiting for something to do")
        case .waiting: tr("Waiting for a disk")
        case .stopped, .traced: tr("Stopped")
        case .ended: tr("Ended, but not cleared away by its parent")
        }
    }
    private func readProgram() {
        let p = entry.process
        var rows = [(tr("Program"), p.program.isEmpty ? "–" : p.program), (tr("Command"), p.words.isEmpty ? "–" : p.words.joined(separator: " "))]
        if let folder = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/" + String(p.pid) + "/cwd") { rows.append((tr("Folder"), folder)) }
        if let app = entry.app { rows.append((tr("App"), app.name)) }
        rows.append((tr("Kind"), Field.name(p.kind)))
        rows.append((tr("Started"), Self.started(p).map { $0.formatted(date: .abbreviated, time: .standard) } ?? "–"))
        rows.append((tr("Priority"), "\(getpriority(__priority_which_t(PRIO_PROCESS.rawValue), id_t(p.pid)))"))
        facts.show(rows)
    }
    private static func started(_ p: RunningProcess) -> Date? {
        var now = timespec()
        guard clock_gettime(CLOCK_BOOTTIME, &now) == 0 else { return nil }
        return Date(timeIntervalSinceNow: Double(p.start) / Double(sysconf(Int32(_SC_CLK_TCK))) - Double(now.tv_sec) - Double(now.tv_nsec) / 1e9)
    }
    private func readFiles() {
        let pid = entry.process.pid, text = files.1
        Application.shared.loop.inBackground({ () -> String in
            let folder = "/proc/\(pid)/fd" // never shown
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return tr("Only an administrator can see what processes of other users have open.") }
            let all = names.compactMap { Int($0) }.sorted().compactMap { try? FileManager.default.destinationOfSymbolicLink(atPath: "\(folder)/\($0)") }
            // What is open without a name says nothing to anybody.
            let files = all.filter { $0.hasPrefix("/") && !$0.hasPrefix("/dev/null") && !$0.hasPrefix("/memfd:") }, sockets = all.filter { $0.hasPrefix("socket:") }.count, pipes = all.filter { $0.hasPrefix("pipe:") }.count
            var seen: Set<String> = []
            return (files.filter { seen.insert($0).inserted } + ["", [tr("\(sockets) connections", one: "\(sockets) connection", count: sockets), tr("\(pipes) pipes", one: "\(pipes) pipe", count: pipes), tr("\(all.count) open in all", one: "\(all.count) open in all", count: all.count)].joined(separator: ", ")]).joined(separator: "\n")
        }) { text.text = $0 }
    }

    /// Names with their values, which can be long.
    /// Names and values in two columns. Each is a label of its own, so a screen reader goes through them one by one.
    final class Grid: View {
        private var rows: [(String, String)] = []
        private var names: [Label] = [], values: [Label] = []
        func show(_ new: [(String, String)]) {
            guard new.map({ $0.0 + "\u{0}" + $0.1 }) != rows.map({ $0.0 + "\u{0}" + $0.1 }) else { return }
            rows = new
            while names.count < rows.count {
                let name = Label("", font: Font(size: 13), isSecondary: true, maxLines: 2), value = Label("", font: Font(size: 13), maxLines: 5)
                names.append(name); values.append(value); addSubview(name); addSubview(value)
            }
            while names.count > rows.count { names.removeLast().removeFromSuperview(); values.removeLast().removeFromSuperview() }
            for (i, row) in rows.enumerated() { names[i].text = row.0; values[i].text = row.1 }
            setNeedsLayout()
        }
        private static let nameWidth = 180.0
        private func heights(_ width: Double) -> [Double] { values.map { max(20, $0.naturalSize(forWidth: max(40, width - Self.nameWidth - 12)).height + 4) } }
        override func naturalSize(forWidth width: Double? = nil) -> Size {
            let width = width ?? 460
            return Size(width, heights(width).reduce(0, +))
        }
        override func layout() {
            let rtl = Theme.isRightToLeft, valueWidth = max(40, bounds.width - Self.nameWidth - 12)
            var y = 0.0
            for (i, height) in heights(bounds.width).enumerated() {
                names[i].frame = Rect(rtl ? bounds.width - Self.nameWidth : 0, y, Self.nameWidth, height - 4)
                values[i].frame = Rect(rtl ? 0 : Self.nameWidth + 12, y, valueWidth, height - 4)
                y += height
            }
        }
    }
}

/// Small windows with each processor: how busy it is, or was.
enum ProcessorWindows {
    private static var usage: Window?, history: Window?, graphics: Window?
    private static var watching: [Observation] = []
    /// Window › Keep CPU Windows on Top.
    static func settingsChanged() { for window in [usage, history, graphics].compactMap({ $0 }) { window.keepsOnTop = MonitorSettings.now.keepsOnTop } }

    static func showUsage() {
        if let usage { return usage.activate() }
        let count = max(1, Monitor.shared.load.processors.count), columns = min(16, count), rows = (count + columns - 1) / columns
        let size = Size(max(110, Double(columns) * 18 + 24), Double(rows) * 96 + 24)
        let new = Window(title: tr("CPU Usage"), size: size, minimumSize: size, kind: .panel)
        let bars = (0..<count).map { ProcessorBar($0 + 1) }, page = Tiles(bars, columns: columns, gap: 6)
        new.content.addSubview(Filling(page))
        usage = new
        new.keepsOnTop = MonitorSettings.now.keepsOnTop
        let watch = Monitor.shared.observe { for (i, value) in Monitor.shared.load.processors.enumerated() where i < bars.count { bars[i].value = value } }
        watching.append(watch)
        new.onClose = { usage = nil; watching.removeAll { $0 === watch } }
        for (i, value) in Monitor.shared.load.processors.enumerated() where i < bars.count { bars[i].value = value }
    }
    static func showHistory() {
        if let history { return history.activate() }
        let count = max(1, Monitor.shared.load.processors.count), columns = count <= 2 ? 1 : count <= 8 ? 2 : 4
        let rows = (count + columns - 1) / columns
        let new = Window(title: tr("CPU History"), size: Size(Double(columns) * 190 + 24, Double(rows) * 64 + 24), minimumSize: Size(200, 100), kind: .panel)
        let graphs = (0..<count).map { i in Graph(tr("Processor \(i + 1)")) { tr("\(Int(((Monitor.shared.load.processors.indices.contains(i) ? Monitor.shared.load.processors[i] : 0) * 100).rounded())) percent") } }
        new.content.addSubview(Filling(Tiles(graphs, columns: columns, gap: 8)))
        history = new
        new.keepsOnTop = MonitorSettings.now.keepsOnTop
        func show() { for (i, graph) in graphs.enumerated() { graph.show([Graph.Band(values: Monitor.shared.history.map { $0.processors.indices.contains(i) ? $0.processors[i] : 0 }, color: Colors.user)]) } }
        let watch = Monitor.shared.observe(show)
        watching.append(watch)
        new.onClose = { history = nil; watching.removeAll { $0 === watch } }
        show()
    }

    /// How busy the graphics card was. Some cards and drivers do not tell.
    static func showGraphics() {
        if let graphics { return graphics.activate() }
        let new = Window(title: tr("GPU History"), size: Size(300, 150), minimumSize: Size(200, 100), kind: .panel)
        let graph = Graph("GPU") { Monitor.shared.load.gpu.map { tr("\(Int(($0 * 100).rounded())) percent") } ?? tr("Not known") }
        let note = Label(tr("This graphics card doesn’t tell how busy it is."), font: Font(size: 12), isSecondary: true, alignment: .center, maxLines: 0)
        new.content.addSubview(Filling(Tiles([graph], columns: 1, gap: 8)))
        new.content.addSubview(Filling(Stack(.vertical, insets: Insets(20), alignment: .center, [Spacer(), note, Spacer()])))
        graphics = new
        new.keepsOnTop = MonitorSettings.now.keepsOnTop
        func show() {
            let known = Monitor.shared.history.contains { $0.gpu != nil } || Monitor.shared.load.gpu != nil || !Monitor.shared.isReady
            (graph.isHidden, note.isHidden) = (!known, known)
            graph.show([Graph.Band(values: Monitor.shared.history.map { $0.gpu ?? 0 }, color: Colors.good)])
        }
        let watch = Monitor.shared.observe(show)
        watching.append(watch)
        new.onClose = { graphics = nil; watching.removeAll { $0 === watch } }
        show()
    }

    private final class Tiles: View {
        private let views: [View], columns: Int, gap: Double
        init(_ views: [View], columns: Int, gap: Double) { (self.views, self.columns, self.gap) = (views, columns, gap); super.init(); for view in views { addSubview(view) } }
        override func layout() {
            let rows = (views.count + columns - 1) / columns, w = (bounds.width - 24 - gap * Double(columns - 1)) / Double(columns), h = (bounds.height - 24 - gap * Double(rows - 1)) / Double(rows)
            for (i, view) in views.enumerated() { view.frame = Rect(12 + Double(i % columns) * (w + gap), 12 + Double(i / columns) * (h + gap), max(1, w), max(1, h)) }
        }
    }
}
