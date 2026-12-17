import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Something that a program or the system reported.
struct Report: Equatable, Sendable {
    enum Kind: Int, Sendable { case note, warning, error; var title: String { switch self { case .note: tr("Message", context: "log"); case .warning: tr("Warning"); case .error: tr("Error") } } }
    var cursor: String, time: Date, priority: Int, name: String, message: String, facts: [String: String]
    var kind: Kind { priority <= 3 ? .error : priority == 4 ? .warning : .note }
    var isCrash: Bool { facts["MESSAGE_ID"] == Journal.crash }

    /// A line as journalctl writes it.
    init?(_ line: some DataProtocol) {
        guard let all = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { return nil }
        // Bytes that are no text come as numbers, and what is there twice as a list.
        func text(_ value: Any?) -> String? {
            if let text = value as? String { return text }
            if let bytes = value as? [NSNumber] { return String(decoding: bytes.map { UInt8(truncatingIfNeeded: $0.intValue) }, as: UTF8.self) }
            return (value as? [Any])?.first.flatMap(text)
        }
        facts = all.compactMapValues(text)
        guard let cursor = facts["__CURSOR"], let at = facts["__REALTIME_TIMESTAMP"].flatMap(Double.init) else { return nil }
        (self.cursor, time, priority) = (cursor, Date(timeIntervalSince1970: at / 1e6), facts["PRIORITY"].flatMap(Int.init) ?? 6)
        name = facts["SYSLOG_IDENTIFIER"] ?? facts["_COMM"] ?? (facts["_TRANSPORT"] == "kernel" ? "kernel" : tr("Unknown"))
        message = Self.plain(facts["MESSAGE"] ?? "")
    }
    /// Without the colours that some programs add for a terminal.
    static func plain(_ text: String) -> String {
        var out = String.UnicodeScalarView(), isCode = false, isFirst = false
        for c in text.unicodeScalars {
            if isCode {
                if isFirst { isFirst = false; if c != "[" { isCode = false }; continue }
                if c.value >= 0x40 { isCode = false }
            } else if c == "\u{1B}" { (isCode, isFirst) = (true, true) } else if c == "\t" || c == "\n" || c.value >= 32 { out.append(c) }
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func stamp(_ time: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(time, inSameDayAs: now) ? time.formatted(date: .omitted, time: .standard) : time.formatted(.dateTime.month(.abbreviated).day()) + ", " + time.formatted(date: .omitted, time: .standard)
    }
    var line: String { "\(time.formatted(.iso8601))\t\(kind.title)\t\(name)\t\(message)" }
}

/// What is asked for.
struct Question: Equatable, Sendable {
    enum Source: Hashable, Sendable { case all, errors, crashes, apps, system, kernel, start(String) }
    var source = Source.all
    /// Only what one program reported.
    var name: String?
    /// Only with these words.
    var words = ""
    var filter: [String] {
        var out: [String] = []
        switch source {
        case .all: break
        case .errors: out.append("--priority=warning")
        case .crashes: out.append("MESSAGE_ID=" + Journal.crash)
        case .apps: out.append("--user")
        case .system: out.append("--system")
        case .kernel: out.append("_TRANSPORT=kernel")
        case .start(let id): out.append("--boot=" + id)
        }
        let terms = Terms(words)
        // As in the Console of the Mac, “process:” and “type:” narrow it down too.
        if let name { out.append("--identifier=" + name) } else { out += terms.programs.map { "--identifier=" + $0 } }
        if let type = terms.type, source != .errors || type != "warning" { out.append("--priority=" + type) }
        if let pattern = terms.pattern { out += ["--grep=" + pattern, "--case-sensitive=false"] }
        return out
    }
    /// What is typed into the search field: words, and words of the Mac such as “process:cupsd”, “type:error” or “-noise”.
    struct Terms: Equatable {
        var words: [String] = [], left: [String] = [], programs: [String] = []
        var type: String?
        init(_ text: String) {
            for part in text.split(whereSeparator: \.isWhitespace).map(String.init) {
                let lower = part.lowercased()
                if let value = Self.value(lower, part, ["process:", "from:"]) { programs.append(value) }
                else if let value = Self.value(lower, part, ["type:", "level:"]) {
                    switch value.lowercased() {
                    case "fault", "critical", "crit": type = "crit"
                    case "error", "err", "errors": type = "err"
                    case "warning", "warnings", "warn": type = "warning"
                    case "notice", "default": type = "notice"
                    case "info": type = "info"
                    case "debug": type = "debug"
                    default: words.append(part)
                    }
                }
                else if let value = Self.value(lower, part, ["message:"]) { words.append(value) }
                else if part.count > 1, part.hasPrefix("-") { left.append(String(part.dropFirst())) }
                else { words.append(part) }
            }
        }
        private static func value(_ lower: String, _ part: String, _ prefixes: [String]) -> String? {
            guard let prefix = prefixes.first(where: { lower.hasPrefix($0) }), part.count > prefix.count else { return nil }
            return String(part.dropFirst(prefix.count))
        }
        /// For journalctl, with every sign standing for itself.
        var pattern: String? {
            func plain(_ text: String) -> String { text.unicodeScalars.map { $0.isASCII && !CharacterSet.alphanumerics.contains($0) ? "\\\($0)" : "\($0)" }.joined() }
            let phrase = plain(words.joined(separator: " "))
            if left.isEmpty { return phrase.isEmpty ? nil : phrase }
            return "^" + left.map { "(?!.*" + plain($0) + ")" }.joined() + ".*" + phrase
        }
    }
}

/// Reads the journal, in which systemd keeps all reports.
final class Journal {
    static let crash = "fc2e22bc6ee647b6b90729ab34a250b1", page = 1500
    private static let fields = "--output-fields=MESSAGE,PRIORITY,SYSLOG_IDENTIFIER,MESSAGE_ID,_COMM,_EXE,_PID,_UID,_SYSTEMD_UNIT,_SYSTEMD_USER_UNIT,_TRANSPORT,_CMDLINE,_BOOT_ID,CODE_FILE,CODE_LINE,COREDUMP_EXE,COREDUMP_SIGNAL_NAME"
    static let program = Launcher.find("journalctl")
    private var running: [Process] = [], live: (process: Process, fd: Int32)?, rest = Data()
    deinit { stop() }

    private static func make(_ words: [String]) -> (Process, Pipe)? {
        guard let program else { return nil }
        let process = Process(), output = Pipe()
        (process.executableURL, process.arguments, process.standardOutput, process.standardError, process.standardInput) = (URL(fileURLWithPath: program), words, output, FileHandle.nullDevice, FileHandle.nullDevice)
        return (process, output)
    }
    static func starts() -> [(id: String, from: Date)] {
        guard let (process, output) = make(["--list-boots", "--output=json"]), (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []).compactMap { boot in
            guard let id = boot["boot_id"] as? String, let at = (boot["first_entry"] as? NSNumber)?.doubleValue else { return nil }
            return (id, Date(timeIntervalSince1970: at / 1e6))
        }.reversed()
    }
    static func parse(_ data: Data) -> [Report] { data.split(separator: 10).compactMap { Report($0) } }

    /// The newest reports, or those before one that is known, oldest first.
    func read(_ question: Question, before cursor: String? = nil, _ done: @escaping ([Report]) -> Void) {
        var words = ["--output=json", Self.fields, "--reverse", "--quiet", "--lines=\(Self.page + (cursor == nil ? 0 : 1))"] + question.filter
        if let cursor { words.append("--cursor=" + cursor) }
        guard let (process, output) = Self.make(words), (try? process.run()) != nil else { return done([]) }
        running.append(process)
        Application.shared.loop.inBackground({ () -> [Report] in
            let all = Self.parse(output.fileHandleForReading.readDataToEndOfFile())
            process.waitUntilExit()
            return Array((all.first?.cursor == cursor && cursor != nil ? all.dropFirst() : all[...]).reversed())
        }) { [weak self] all in
            // One that was stopped has nothing to say any more.
            guard let self, let i = running.firstIndex(where: { $0 === process }) else { return }
            running.remove(at: i)
            done(all)
        }
    }
    /// What is reported from then on.
    func follow(_ question: Question, after cursor: String?, _ new: @escaping ([Report]) -> Void) {
        stopFollowing()
        let words = ["--output=json", Self.fields, "--follow", "--quiet"] + (cursor.map { ["--after-cursor=" + $0, "--no-tail"] } ?? ["--lines=0"]) + question.filter
        guard let (process, output) = Self.make(words), (try? process.run()) != nil else { return }
        let fd = output.fileHandleForReading.fileDescriptor, loop = Application.shared.loop
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        live = (process, fd)
        loop.whenReadable(fd) { [weak self, output] in
            guard let self, live?.process === process else { return }
            var buffer = [UInt8](repeating: 0, count: 1 << 16), isOver = false
            // Not for ever, if more comes all the time.
            for _ in 0..<16 {
                let n = Foundation.read(fd, &buffer, buffer.count)
                if n > 0 { rest.append(contentsOf: buffer[..<n]) } else { isOver = n == 0; break }
            }
            if let end = rest.lastIndex(of: 10) {
                let all = Self.parse(rest[rest.startIndex...end])
                rest = Data(rest[rest.index(after: end)...])
                if !all.isEmpty { new(all) }
            }
            if isOver { stopFollowing(); _ = output }
        }
    }
    func stopFollowing() {
        guard let (process, fd) = live else { return }
        Application.shared.loop.stopReading(fd)
        (live, rest) = (nil, Data())
        if process.isRunning { process.terminate() }
    }
    func stop() {
        stopFollowing()
        let old = running
        running = []
        for process in old where process.isRunning { process.terminate() }
    }
    /// Whether the reports of the system may be read too, which is for administrators.
    static let readsAll: Bool = {
        if getuid() == 0 { return true }
        var groups = [gid_t](repeating: 0, count: 256)
        let count = getgroups(256, &groups)
        return groups.prefix(max(0, Int(count))).contains { id in getgrgid(id).map { ["adm", "systemd-journal", "wheel", "sudo"].contains(String(cString: $0.pointee.gr_name)) } ?? false }
    }()
}
