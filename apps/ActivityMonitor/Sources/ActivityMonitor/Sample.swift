import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// View › Sample Process: looks at each thread of a process many times over a
/// few seconds and says what they did: work, wait, and for what in the kernel.
final class SampleWindow {
    private static var open: [RunningProcess.Key: SampleWindow] = [:]
    static func show(_ entry: Entry) {
        if let window = open[entry.process.key] { return window.window.activate() }
        open[entry.process.key] = SampleWindow(entry)
    }

    private let window: Window, text = TextView.scrolling(), note = Label("", font: Font(size: 12), isSecondary: true)
    private let save = Button(tr("Save…")) {}, again = Button(tr("Sample Again")) {}, wheel = Spinner()
    private let entry: Entry
    private var report = ""

    private init(_ entry: Entry) {
        self.entry = entry
        window = Window(title: tr("Sample of \(entry.name)"), size: Size(640, 460), minimumSize: Size(420, 260))
        window.subtitle = "PID \(entry.process.pid)"
        text.1.allowsEditing = false
        text.1.font = Font(size: 11.5, family: "monospace")
        text.1.textInset = Size(10, 8)
        text.1.accessibilityLabel = tr("Sample")
        let buttons = Stack(.horizontal, spacing: 8, [wheel, note, Spacer(), again, save])
        window.content.addSubview(Filling(Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill, [text.0, buttons]).stretching(text.0)))
        save.action = { [unowned self] in saveReport() }
        again.action = { [unowned self] in start() }
        window.onClose = { Self.open[entry.process.key] = nil }
        window.activate()
        start()
    }

    private func start() {
        (save.isEnabled, again.isEnabled, wheel.isHidden) = (false, false, false)
        wheel.isSpinning = true
        note.text = tr("Sampling for 3 seconds…")
        let pid = entry.process.pid, name = entry.name, program = entry.process.program
        Application.shared.loop.inBackground({ Sampler(pid: pid).run(name: name, program: program) }) { [weak self] result in
            guard let self else { return }
            wheel.isSpinning = false
            wheel.isHidden = true
            again.isEnabled = true
            switch result {
            case .some(let report):
                self.report = report
                text.1.text = report
                save.isEnabled = true
                note.text = tr("Sampled 30 times in 3 seconds")
            case .none:
                note.text = tr("The process ended.")
            }
        }
    }
    private func saveReport() {
        let report = report
        FileDialog.save(tr("Save Sample"), name: tr("Sample of \(entry.name)") + ".txt", on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            do { try SafeFile.write(Data(report.utf8), to: path) } catch { if let self, let p = error as? SafeFile.Problem { Alert(p.title, message: p.message, style: .warning).show(on: window) } }
        }
    }
}

/// Looks at the threads of a process again and again. Off the main thread.
struct Sampler {
    let pid: Int32
    static let times = 30, every = 0.1

    private struct Thread {
        var name = "", ticks: (first: UInt64, last: UInt64) = (0, 0), states: [Character: Int] = [:], waits: [String: Int] = [:]
        var looks = 0
    }

    func run(name: String, program: String) -> String? {
        let ticks = Double(sysconf(Int32(_SC_CLK_TCK))), base = "/proc/\(pid)" // never shown
        guard let firstStatus = Self.status(base) else { return nil }
        var threads: [Int32: Thread] = [:], order: [Int32] = []
        let began = Date()
        for look in 0..<Self.times {
            if look > 0 { usleep(useconds_t(Self.every * 1e6)) }
            guard let ids = try? FileManager.default.contentsOfDirectory(atPath: base + "/task") else { break }
            for id in ids.compactMap(Int32.init) {
                let folder = "\(base)/task/\(id)"
                guard let stat = try? String(contentsOfFile: folder + "/stat", encoding: .utf8), let close = stat.lastIndex(of: ")"), let open = stat.firstIndex(of: "(") else { continue }
                let fields = stat[stat.index(close, offsetBy: 2)...].split(separator: " ")
                guard fields.count > 13, let state = fields[0].first, let user = UInt64(fields[11]), let system = UInt64(fields[12]) else { continue }
                if threads[id] == nil { order.append(id); threads[id] = Thread(name: String(stat[stat.index(after: open)..<close]), ticks: (user + system, user + system)) }
                threads[id]!.ticks.last = user + system
                threads[id]!.states[state, default: 0] += 1
                threads[id]!.looks += 1
                if state != "R", let wait = try? String(contentsOfFile: folder + "/wchan", encoding: .utf8), !wait.isEmpty, wait != "0" {
                    threads[id]!.waits[wait, default: 0] += 1
                }
            }
        }
        let span = max(0.1, Date().timeIntervalSince(began))
        let lastStatus = Self.status(base) ?? firstStatus
        func number(_ key: String, _ status: [String: Int64]) -> Int64 { status[key] ?? 0 }
        func percent(_ part: Int, of whole: Int) -> String { whole == 0 ? "–" : "\(Int((Double(part) / Double(whole) * 100).rounded())) %" }

        var lines = [tr("Sample of \(name) (PID \(pid))"), tr("\(Self.times) looks in \(span.formatted(.number.precision(.fractionLength(1)))) seconds")]
        if !program.isEmpty { lines.append(tr("Program: \(program)")) }
        lines.append("")
        let switches = number("voluntary_ctxt_switches", lastStatus) - number("voluntary_ctxt_switches", firstStatus)
        let taken = number("nonvoluntary_ctxt_switches", lastStatus) - number("nonvoluntary_ctxt_switches", firstStatus)
        lines.append(tr("Memory: \(FileSize.text(number("VmRSS", lastStatus) * 1024)), of which swapped: \(FileSize.text(number("VmSwap", lastStatus) * 1024))"))
        lines.append(tr("The main thread gave up the processor \(switches) times by itself and \(taken) times because others had to run."))
        lines.append("")
        let width = max(12, order.compactMap { threads[$0]?.name.count }.max() ?? 0) + 2
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        lines.append(pad(tr("Thread"), width) + pad("TID", 9) + pad("CPU", 9) + pad(tr("Working"), 10) + pad(tr("Waiting"), 10) + tr("Mostly waits in"))
        for id in order {
            guard let t = threads[id] else { continue }
            let cpu = Double(t.ticks.last - min(t.ticks.last, t.ticks.first)) / ticks / span * 100
            let working = t.states["R", default: 0], waiting = t.looks - working
            let top = t.waits.sorted { $0.value > $1.value }.prefix(2).map { "\(Self.plain($0.key)) (\(percent($0.value, of: t.looks)))" }.joined(separator: ", ")
            lines.append(pad(t.name, width) + pad(String(id), 9) + pad("\(cpu.formatted(.number.precision(.fractionLength(1)))) %", 9)
                         + pad(percent(working, of: t.looks), 10) + pad(percent(waiting, of: t.looks), 10) + (top.isEmpty ? "–" : top))
        }
        lines += ["", tr("“Mostly waits in” names the function of the kernel that a thread waited in, such as for input (poll, epoll), a lock (futex) or a timer (nanosleep).")]
        return lines.joined(separator: "\n") + "\n"
    }
    /// The numbers of /proc/PID/status, without units.
    private static func status(_ base: String) -> [String: Int64]? {
        guard let text = try? String(contentsOfFile: base + "/status", encoding: .utf8) else { return nil }
        var out: [String: Int64] = [:]
        for line in text.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if let n = line[line.index(after: colon)...].split(whereSeparator: { $0 == " " || $0 == "\t" }).first.flatMap({ Int64($0) }) { out[String(line[..<colon])] = n }
        }
        return out
    }
    /// Without the prefixes that kernels add, such as `__x64_sys_`.
    static func plain(_ name: String) -> String {
        for prefix in ["__x64_sys_", "__arm64_sys_", "__se_sys_", "__do_sys_", "do_sys_", "sys_"] where name.hasPrefix(prefix) { return String(name.dropFirst(prefix.count)) }
        return name
    }
}

/// View › Send Signal to Process…
enum SignalSheet {
    static let signals: [(title: String, number: Int32)] = [
        (tr("Hangup (SIGHUP)"), SIGHUP), (tr("Interrupt (SIGINT)"), SIGINT), (tr("Quit (SIGQUIT)"), SIGQUIT), (tr("Abort (SIGABRT)"), SIGABRT),
        (tr("Kill (SIGKILL)"), SIGKILL), (tr("Alarm (SIGALRM)"), SIGALRM), (tr("Terminate (SIGTERM)"), SIGTERM),
        (tr("User Defined 1 (SIGUSR1)"), SIGUSR1), (tr("User Defined 2 (SIGUSR2)"), SIGUSR2), (tr("Stop (SIGSTOP)"), SIGSTOP), (tr("Continue (SIGCONT)"), SIGCONT),
    ]
    static func ask(_ entry: Entry, on window: Window?) {
        let choice = PopUpButton(signals.map(\.title), selected: 0)
        choice.accessibilityLabel = tr("Signal")
        let alert = Alert(tr("Send a signal to “\(entry.name)” (\(entry.process.pid))?"), message: tr("Choose which signal to send. A program decides itself what most of them do."))
        alert.extra = Stack(.horizontal, spacing: 8, [Label(tr("Signal:")), choice])
        alert.button(tr("Send")) { send(signals[choice.selected].number, to: entry, on: window) }
            .button(tr("Cancel"), role: .cancel)
            .show(on: window)
    }
    static func send(_ signal: Int32, to entry: Entry, on window: Window?) {
        switch Monitor.shared.signal(entry.process, signal) {
        case .done, .gone: break
        case .forbidden:
            let result = Launcher.run(["pkexec", "kill", "-\(signal)", String(entry.process.pid)])
            if case .failure = result { Alert(tr("“\(entry.name)” belongs to another user."), message: tr("A signal can’t be sent to it from here."), style: .warning).show(on: window) }
        case .failed(let reason): Alert(tr("The signal couldn’t be sent."), message: reason, style: .warning).show(on: window)
        }
    }
}
