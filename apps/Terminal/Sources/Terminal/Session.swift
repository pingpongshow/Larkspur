import CTerminal
import CWayland
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What a tab is to run.
struct Job {
    /// Empty for the user's shell.
    var command: [String] = []
    var folder = NSHomeDirectory()
}

/// A shell or another program, and the view that shows it.
final class Session {
    let engine: Engine, view: TerminalView, scroller: ScrollView
    let job: Job
    private(set) var isRunning = false, hasStarted = false
    /// Something new was written while another tab was in front.
    private(set) var hasNews = false
    /// For the window: the title, or that it ended and wants to be closed.
    var onChange: () -> Void = {}, onEnd: () -> Void = {}, onBell: () -> Void = {}
    var isShown = false { didSet { if isShown { hasNews = false } } }

    private let loop = Application.shared.loop
    private var pending: EventLoop.Timer?, lastUpdate = 0.0, patience: EventLoop.Timer?, flushing: EventLoop.Timer?, looking: [EventLoop.Timer] = []
    private var processWatch: Int32 = -1, started = 0.0

    /// Split Pane on the Mac: above, the same terminal once more, to read further up while it goes on below.
    private(set) var split: SplitView?, follower: TerminalView?
    /// What the window shows of it.
    var content: View { split ?? scroller }
    /// The view that was used last, which is what menus and keys are for.
    var activeView: TerminalView { if let follower, follower.isFocused { follower } else { view } }

    init(_ job: Job) {
        self.job = job
        let now = TerminalSettings.now
        engine = Engine(columns: now.columns, lines: now.lines, history: now.history)
        view = TerminalView(engine)
        scroller = ScrollView(view)
        view.attach(to: scroller)
        view.isRunning = false
        view.onInput = { [unowned self] in wasUsed = true; flush(); lookSoon() }
        settingsChanged()
    }
    deinit { stop() }
    /// Ends the program, as closing the window of a terminal does.
    func stop() {
        stopWatching()
        for timer in [pending, patience, flushing].compactMap({ $0 }) + looking { timer.cancel() }
        isRunning = false
    }
    private func stopWatching() {
        if hasStarted, engine.file >= 0 { loop.stopReading(engine.file) }
        if processWatch >= 0 { loop.stopReading(processWatch); close(processWatch); processWatch = -1 }
    }
    func settingsChanged() {
        let colors = TerminalSettings.now.colors
        for scroller in [scroller] + (follower.map { [$0.enclosingScroller] } ?? []) {
            scroller.background = { _ in Color(hex: TerminalSettings.now.colors.background) }
            scroller.isDark = colors.isDark
        }
        view.settingsChanged()
        follower?.settingsChanged()
    }

    /// Splits it in two, half and half, as ⌘D does on the Mac. The upper half begins where it is now.
    func splitPane(height: Double) {
        guard split == nil else { return }
        let other = TerminalView(engine, isFollower: true), holder = ScrollView(other)
        other.attach(to: holder)
        other.isRunning = view.isRunning
        other.onInput = view.onInput
        other.onMenu = view.onMenu
        follower = other
        let parent = scroller.superview, window = view.window, focused = view.isFocused
        scroller.removeFromSuperview()
        let new = SplitView(side: holder, main: scroller, edge: .top, length: (height / 2).rounded(), limits: 40...100_000, canCollapse: true)
        new.minimumMain = 40
        // Dragged to the edge, it is gone, as on the Mac.
        new.onChange = { [weak self, weak new] in if new?.isCollapsed == true { Application.shared.loop.post { self?.closeSplit() } } }
        split = new
        parent?.addSubview(new)
        settingsChanged()
        // Moving it took the keys away from it.
        if focused { window?.focus(view) }
    }
    func closeSplit() {
        guard let split else { return }
        let parent = split.superview, focused = follower?.isFocused == true || view.isFocused, window = view.window
        scroller.removeFromSuperview()
        split.removeFromSuperview()
        (self.split, follower) = (nil, nil)
        parent?.addSubview(scroller)
        parent?.setNeedsLayout()
        if focused { window?.focus(view) }
    }

    // MARK: The program

    static var shell: String {
        let path = getpwuid(getuid())?.pointee.pw_shell.map { String(cString: $0) } ?? ""
        return access(path, X_OK) == 0 && !path.isEmpty ? path : "/bin/sh"
    }
    /// Once the size is known, so that nothing has to be written twice.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        var environment = ProcessInfo.processInfo.environment
        for name in ["XDG_ACTIVATION_TOKEN", "DESKTOP_STARTUP_ID", "COLUMNS", "LINES", "TERMCAP", "INVOCATION_ID", "JOURNAL_STREAM", "MANAGERPID", "SYSTEMD_EXEC_PID", "DBUS_STARTER_ADDRESS", "DBUS_STARTER_BUS_TYPE"] { environment[name] = nil }
        environment.merge(["TERM": "xterm-256color", "COLORTERM": "truecolor", "TERM_PROGRAM": "Larkspur_Terminal", "TERM_PROGRAM_VERSION": Application.shared.version, "SHELL": Self.shell]) { $1 }
        let problem: String?
        if job.command.isEmpty {
            // A minus before its name makes it read what belongs to a login.
            problem = engine.start(Self.shell, name: "-" + (Self.shell as NSString).lastPathComponent, environment: environment, folder: job.folder)
        } else if let program = Launcher.find(job.command[0]) {
            problem = engine.start(program, name: job.command[0], arguments: Array(job.command.dropFirst()), environment: environment, folder: job.folder)
        } else { problem = tr("It is not installed.") }
        if let problem {
            let command = job.command.first ?? Self.shell
            engine.feed(tr("“\(command)” can’t be started. \(problem)") + "\r\n")
            update()
            return
        }
        (isRunning, view.isRunning, started) = (true, true, EventLoop.now)
        follower?.isRunning = true
        loop.whenReadable(engine.file) { [weak self] in self?.read() }
        processWatch = cwl_process_watch(engine.process)
        if processWatch >= 0 { loop.whenReadable(processWatch) { [weak self] in self?.ended() } }
        lookSoon()
    }

    private func read() {
        let result = engine.read()
        handleEvents()
        patience?.cancel()
        patience = engine.patience.map { after in loop.schedule(after: after) { [weak self] in _ = self?.engine.read(); self?.updateSoon() } }
        if result == .ended {
            loop.stopReading(engine.file)
            // Without a watch on it, this is how one hears of the end.
            if processWatch < 0 { ended() }
        }
        updateSoon()
        flush()
        if !isShown, !hasNews, EventLoop.now - started > 1 { hasNews = true; onChange() }
    }
    /// A flood of output does not have to be drawn more often than the screen shows it.
    private func updateSoon() {
        guard pending == nil else { return }
        pending = loop.schedule(after: max(0, 0.008 - (EventLoop.now - lastUpdate))) { [weak self] in self?.update() }
    }
    private func update() {
        pending?.cancel()
        (pending, lastUpdate) = (nil, EventLoop.now)
        view.update()
        follower?.update()
        lookSoon()
    }
    /// What the program does not take at once, such as a long text pasted into it.
    private func flush(_ wait: Double = 0.004) {
        flushing?.cancel()
        flushing = engine.flush() ? loop.schedule(after: wait) { [weak self] in self?.flush(min(0.2, wait * 1.5)) } : nil
    }

    private func ended() {
        // Once it is gone, what it wrote last is still there to be read.
        for _ in 0..<10_000 { if engine.read() != .more { break } }
        handleEvents()
        guard isRunning, let status = engine.ending() else { return }
        stopWatching()
        (isRunning, view.isRunning) = (false, false)
        follower?.isRunning = false
        let signal = status & 0x7f, code = status >> 8 & 0xff, isClean: Bool
        // A shell ends with what its last command said, which is no news then.
        if job.command.isEmpty { isClean = signal == 0 && (code == 0 || EventLoop.now - started > 1) } else { isClean = status == 0 }
        switch TerminalSettings.now.atEnd {
        case .close: return onEnd()
        case .closeIfClean where isClean: return onEnd()
        default: break
        }
        let how = signal != 0 ? tr("Process ended: \(String(cString: strsignal(signal)))") : code == 0 ? tr("Process completed") : tr("Process ended with code \(code)")
        engine.feed("\u{1b}[?1049l\u{1b}[0m\r\n[\(how)]\r\n")
        update()
        onChange()
    }

    private var lastBell = 0.0
    private func handleEvents() {
        while let event = engine.nextEvent() {
            switch event {
            case .title(let text): (ownTitle, titleOwner) = (text, engine.foreground); onChange()
            case .copy(let text): Clipboard.shared.copy(text)
            case .bell:
                guard EventLoop.now - lastBell > 0.3 else { break }
                lastBell = EventLoop.now
                onBell()
            }
        }
    }

    // MARK: What it is doing

    private var ownTitle: String?, titleOwner: Int32 = 0
    private(set) var program = "", folder: String?
    /// Which program is in front is only known by looking.
    private func lookSoon() {
        guard looking.isEmpty else { return }
        looking = [0.15, 1].map { after in loop.schedule(after: after) { [weak self] in self?.look(); if after == 1 { self?.looking = [] } } }
    }
    private func look() {
        guard isRunning else { return }
        let front = engine.foreground
        let name = Self.name(ofGroup: front) ?? Self.name(of: engine.process) ?? program
        let place = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(front)/cwd")) ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(engine.process)/cwd")) ?? folder
        guard name != program || place != folder else { return }
        (program, folder) = (name, place)
        onChange()
    }
    private static func name(of process: Int32) -> String? {
        guard process > 0, let data = FileManager.default.contents(atPath: "/proc/\(process)/cmdline"), let first = data.split(separator: 0, omittingEmptySubsequences: false).first else { return nil }
        let name = (String(decoding: first, as: UTF8.self) as NSString).lastPathComponent
        return name.hasPrefix("-") ? String(name.dropFirst()) : name.isEmpty ? nil : name
    }
    /// Of several that work together, such as `sort | less`, the last one is what
    /// one looks at. The first may have ended.
    private static func name(ofGroup group: Int32) -> String? {
        guard group > 0 else { return nil }
        return processes { $0.group == group }.last.flatMap { name(of: $0) } ?? name(of: group)
    }
    private static func processes(_ fits: ((group: Int32, session: Int32)) -> Bool) -> [Int32] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).compactMap(Int32.init).sorted().filter { process in
            guard let text = try? String(contentsOfFile: "/proc/\(process)/stat", encoding: .utf8), let end = text.lastIndex(of: ")") else { return false }
            // The state, the parent, the group and the session come after the name.
            let fields = text[end...].split(separator: " ")
            guard fields.count > 4, fields[1] != "Z", let group = Int32(fields[3]), let session = Int32(fields[4]) else { return false }
            return fits((group, session))
        }
    }
    private var wasUsed = false
    /// Those that closing the window would end, without the shell itself.
    var work: [String] {
        guard isRunning else { return [] }
        if !job.command.isEmpty { return [Self.name(of: engine.process) ?? job.command[0]] }
        // What runs before one typed anything belongs to the start of the shell.
        guard wasUsed else { return [] }
        let shell = engine.process
        return Self.processes { $0.session == shell }.filter { $0 != shell }.compactMap { Self.name(of: $0) }
    }
    var isShellInFront: Bool { isRunning && job.command.isEmpty && engine.foreground == engine.process }
    /// What a program calls itself counts while it is in front. Shells only say
    /// where they are, which is shown anyway.
    private var given: String? { isShellInFront || titleOwner != engine.foreground || ownTitle?.isEmpty != false ? nil : ownTitle }
    private var place: String? { folder.map { $0 == NSHomeDirectory() ? "~" : $0 == "/" ? "/" : ($0 as NSString).lastPathComponent } }
    var title: String { [given ?? place, program.isEmpty ? nil : program].compactMap { $0 }.joined(separator: " — ") }
    var tabTitle: String { given ?? (isShellInFront || program.isEmpty ? place : program) ?? tr("Terminal") }
}
