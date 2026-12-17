import CCups
import Foundation
@_spi(Shell) import LarkspurKit

/// The printers of this computer and of the network, from CUPS.
public final class Printers {
    public static let shared = Printers()
    public struct Printer: Equatable {
        /// What CUPS calls it, and what people do.
        public var id: String, title: String, model: String, place: String, uri: String
        public var isUsual: Bool
        /// It was set up here. Others are found in the network, and can be used without that.
        public var isAdded: Bool
        public var isPrinting: Bool, isStopped: Bool, problem: String?
    }
    public struct Job: Equatable {
        public enum End: Equatable { case printed, cancelled, failed }
        public var id: Int, printer: String, title: String, isPrinting: Bool, isHeld: Bool
        public var user = "", size: Int64 = 0, made = Date(timeIntervalSince1970: 0)
        /// Nil while it is still to be printed.
        public var end: End?
        public init(id: Int, printer: String, title: String, isPrinting: Bool, isHeld: Bool, user: String = "", size: Int64 = 0, made: Date = Date(timeIntervalSince1970: 0), end: End? = nil) {
            (self.id, self.printer, self.title, self.isPrinting, self.isHeld, self.user, self.size, self.made, self.end) = (id, printer, title, isPrinting, isHeld, user, size, made, end)
        }
    }
    public private(set) var all: [Printer] = [], jobs: [Job] = []
    /// What was printed before, the newest first.
    public private(set) var past: [Job] = []
    /// CUPS answers.
    public private(set) var exists = FileManager.default.fileExists(atPath: "/run/cups/cups.sock")
    public private(set) var hasLooked = false
    private let observers = Observers()
    private var isBusy = false, again = false

    public func observe(_ action: @escaping () -> Void) -> Observation { observers.add(action) }

    /// Looks once more, also in the network, which takes about a second.
    public func read() {
        guard !isBusy else { again = true; return }
        isBusy = true
        Application.shared.loop.inBackground({ () -> (Bool, [Printer], [Job], [Job]) in
            guard let server = cupsServer(), FileManager.default.fileExists(atPath: "/run/cups/cups.sock") || server.pointee != 47 else { return (false, [], [], []) }
            return (true, Self.printers(), Self.jobs(CUPS_WHICHJOBS_ACTIVE), Array(Self.jobs(CUPS_WHICHJOBS_COMPLETED, ofMe: true).suffix(100).reversed()))
        }) { [self] found in
            isBusy = false
            let isNew = !hasLooked || (exists, all, jobs, past) != found
            (exists, all, jobs, past, hasLooked) = (found.0, found.1, found.2, found.3, true)
            if isNew { observers.tell() }
            if again { again = false; read() }
        }
    }

    private static func printers() -> [Printer] {
        var list: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests2(nil, &list)
        defer { cupsFreeDests(count, list) }
        var out: [Printer] = [], seen: Set<String> = []
        for i in 0..<Int(count) {
            // Other settings for a printer that is in the list already.
            guard let list, list[i].instance == nil, let name = list[i].name else { continue }
            func option(_ key: String) -> String? { cupsGetOption(key, list[i].num_options, list[i].options).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 } }
            let id = String(cString: name), type = UInt32(option("printer-type") ?? "") ?? 0
            let isAdded = type & 0x1000000 == 0 && option("printer-is-temporary") != "true"
            let reasons = (option("printer-state-reasons") ?? "none").split(separator: ",").map(String.init)
            let title = option("printer-info") ?? id.replacingOccurrences(of: "_", with: " ")
            guard seen.insert(id).inserted else { continue }
            out.append(Printer(id: id, title: title, model: model(option("printer-make-and-model") ?? ""), place: option("printer-location") ?? "", uri: option("device-uri") ?? "",
                               isUsual: list[i].is_default != 0, isAdded: isAdded, isPrinting: option("printer-state") == "4", isStopped: option("printer-state") == "5", problem: problem(reasons)))
        }
        // For a printer that was added and is also in the network, the list above
        // may describe either of the two. CUPS itself knows better.
        for added in addedPrinters() {
            let i = out.firstIndex { $0.id == added.id } ?? out.count
            let isUsual = i < out.count && out[i].isUsual
            if i == out.count { out.append(added) } else { out[i] = added }
            out[i].isUsual = isUsual
        }
        return out.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    /// Ink, toner and what catches the waste, as in Supply Levels on the Mac.
    public struct Supply: Equatable, Sendable {
        public var name: String
        /// From 0 to 1, or nil when the printer can't tell.
        public var level: Double?
        /// Such as "#000000", when it is a colour.
        public var color: String?
        /// It fills up instead of being used up.
        public var isWaste: Bool
        public init(name: String, level: Double?, color: String? = nil, isWaste: Bool = false) { (self.name, self.level, self.color, self.isWaste) = (name, level, color, isWaste) }
    }
    /// Asks the printer itself, which knows better than CUPS; it takes a moment, so not on the main thread.
    public static func supplies(of printer: Printer) -> [Supply] {
        var fields: [String: [String]] = [:]
        func ask(_ uri: String, _ http: OpaquePointer?, _ resource: String) {
            guard let request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES) else { return }
            ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", nil, uri)
            let wanted = ["printer-supply", "printer-supply-description", "marker-names", "marker-levels", "marker-colors", "marker-types"]
            let copies = wanted.map { strdup($0) }
            defer { copies.forEach { free($0) } }
            copies.map { UnsafePointer($0) }.withUnsafeBufferPointer { ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", Int32(wanted.count), nil, $0.baseAddress) }
            guard let answer = cupsDoRequest(http, request, resource) else { return }
            defer { ippDelete(answer) }
            var next = ippFirstAttribute(answer)
            while let attribute = next {
                next = ippNextAttribute(answer)
                guard let name = ippGetName(attribute) else { continue }
                let tag = ippGetValueTag(attribute)
                fields[String(cString: name)] = (0..<ippGetCount(attribute)).compactMap { i in
                    if tag == IPP_TAG_INTEGER || tag == IPP_TAG_ENUM { return String(ippGetInteger(attribute, i)) }
                    if tag == IPP_TAG_STRING {
                        var length: Int32 = 0
                        guard let bytes = ippGetOctetString(attribute, i, &length) else { return nil }
                        return String(decoding: UnsafeRawBufferPointer(start: bytes, count: Int(length)), as: UTF8.self)
                    }
                    return ippGetString(attribute, i, nil).map { String(cString: $0) }
                }
            }
        }
        // The printer behind a queue, if it speaks IPP; else what CUPS has kept.
        if let url = URLComponents(string: printer.uri), let scheme = url.scheme, ["ipp", "ipps"].contains(scheme), let host = url.host,
           let http = httpConnect2(host, Int32(url.port ?? 631), nil, AF_UNSPEC, scheme == "ipps" ? HTTP_ENCRYPTION_ALWAYS : HTTP_ENCRYPTION_IF_REQUESTED, 1, 4000, nil) {
            ask(printer.uri, http, url.path.isEmpty ? "/" : url.path)
            httpClose(http)
        }
        if fields["printer-supply"] == nil, fields["marker-names"] == nil, printer.isAdded {
            ask("ipp://localhost/printers/" + printer.id, nil, "/printers/" + printer.id)
        }
        return supplies(fields)
    }
    static func supplies(_ fields: [String: [String]]) -> [Supply] {
        func color(_ name: String) -> String? {
            switch name.lowercased() {
            case "black", "matte-black", "photo-black": "#000000"
            case "cyan", "light-cyan": "#00AEEF"
            case "magenta", "light-magenta": "#EC008C"
            case "yellow": "#FFE600"
            case "gray", "grey", "light-gray": "#8C8C8C"
            default: nil
            }
        }
        if let supply = fields["printer-supply"], !supply.isEmpty {
            let names = fields["printer-supply-description"] ?? []
            return supply.enumerated().map { i, text in
                var parts: [String: String] = [:]
                for pair in text.split(separator: ";") { let kv = pair.split(separator: "=", maxSplits: 1); if kv.count == 2 { parts[String(kv[0])] = String(kv[1]) } }
                let level = Double(parts["level"] ?? "") ?? -1, most = Double(parts["maxcapacity"] ?? "") ?? 100
                let isWaste = parts["class"] == "receptacleThatIsFilled"
                let name = i < names.count && !names[i].isEmpty ? names[i] : (parts["type"] ?? "").capitalized
                return Supply(name: name, level: level >= 0 && most > 0 ? min(1, level / most) : nil, color: color(parts["colorantname"] ?? ""), isWaste: isWaste)
            }
        }
        let names = fields["marker-names"] ?? [], levels = fields["marker-levels"] ?? [], colors = fields["marker-colors"] ?? [], types = fields["marker-types"] ?? []
        return names.enumerated().map { i, name in
            let level = i < levels.count ? Double(levels[i]) ?? -1 : -1, hex = i < colors.count ? colors[i].split(separator: "#").last.map { "#" + $0.prefix(6) } : nil
            return Supply(name: name, level: level >= 0 ? min(1, level / 100) : nil, color: hex, isWaste: i < types.count && types[i].hasPrefix("waste"))
        }
    }
    private static func addedPrinters() -> [Printer] {
        guard let request = ippNewRequest(IPP_OP_CUPS_GET_PRINTERS), let answer = cupsDoRequest(nil, request, "/") else { return [] }
        defer { ippDelete(answer) }
        var out: [Printer] = [], fields: [String: [String]] = [:]
        func add() {
            defer { fields = [:] }
            guard let id = fields["printer-name"]?.first, fields["printer-is-temporary"]?.first != "true" else { return }
            func text(_ key: String) -> String { fields[key]?.first ?? "" }
            out.append(Printer(id: id, title: text("printer-info").isEmpty ? id.replacingOccurrences(of: "_", with: " ") : text("printer-info"), model: model(text("printer-make-and-model")), place: text("printer-location"), uri: text("device-uri"),
                               isUsual: false, isAdded: true, isPrinting: text("printer-state") == "4", isStopped: text("printer-state") == "5", problem: problem(fields["printer-state-reasons"] ?? [])))
        }
        var next = ippFirstAttribute(answer)
        while let attribute = next {
            next = ippNextAttribute(answer)
            // An attribute without a name is between two printers.
            guard ippGetGroupTag(attribute) == IPP_TAG_PRINTER, let name = ippGetName(attribute) else { add(); continue }
            let tag = ippGetValueTag(attribute)
            fields[String(cString: name)] = (0..<ippGetCount(attribute)).compactMap { i in
                if tag == IPP_TAG_BOOLEAN { return ippGetBoolean(attribute, i) != 0 ? "true" : "false" }
                if tag == IPP_TAG_INTEGER || tag == IPP_TAG_ENUM { return String(ippGetInteger(attribute, i)) }
                return ippGetString(attribute, i, nil).map { String(cString: $0) }
            }
        }
        add()
        return out
    }
    private static func jobs(_ which: Int32, ofMe: Bool = false) -> [Job] {
        var list: UnsafeMutablePointer<cups_job_t>?
        let count = cupsGetJobs2(nil, &list, nil, ofMe ? 1 : 0, which)
        defer { cupsFreeJobs(count, list) }
        return (0..<max(0, Int(count))).compactMap { i in
            guard let job = list?[i] else { return nil }
            return Job(id: Int(job.id), printer: job.dest.map { String(cString: $0) } ?? "", title: job.title.map { String(cString: $0) } ?? "", isPrinting: job.state == IPP_JSTATE_PROCESSING, isHeld: job.state == IPP_JSTATE_HELD || job.state == IPP_JSTATE_STOPPED,
                       user: job.user.map { String(cString: $0) } ?? "", size: Int64(job.size) * 1024, made: Date(timeIntervalSince1970: Double(job.creation_time)),
                       end: job.state == IPP_JSTATE_COMPLETED ? .printed : job.state == IPP_JSTATE_CANCELED ? .cancelled : job.state == IPP_JSTATE_ABORTED ? .failed : nil)
        }
    }
    /// Without a driver CUPS adds how it is done, and often knows no more than that.
    static func model(_ text: String) -> String {
        let model = text.replacingOccurrences(of: " - IPP Everywhere", with: "")
        return model == "Printer" || model == "Local Raw Printer" ? "" : model
    }
    /// The reasons have fixed names, with how bad it is at the end.
    static func problem(_ reasons: [String]) -> String? {
        let known = [
            ("media-empty", tr("It has no paper")), ("media-needed", tr("It has no paper")), ("media-jam", tr("Paper is stuck")), ("cover-open", tr("A cover is open")), ("door-open", tr("A door is open")),
            ("toner-empty", tr("The toner is empty")), ("marker-supply-empty", tr("The ink is empty")), ("toner-low", tr("Little toner is left")), ("marker-supply-low", tr("Little ink is left")), ("media-low", tr("Little paper is left")),
            ("offline", tr("It cannot be reached")), ("timed-out", tr("It does not answer")), ("connecting-to-device", tr("Connecting…")),
        ]
        return known.first { known in reasons.contains { $0.hasPrefix(known.0) } }?.1
    }

    // MARK: Changing them. `done` gets what went wrong, or "" if the user may not or changed their mind.

    /// Prints there unless something else is chosen. Everybody has their own.
    public func makeUsual(_ printer: Printer, _ done: @escaping (String?) -> Void) { run("lpoptions", ["-d", printer.id], asks: false, done) }
    /// It stays in the list when it is away. Modern printers need no driver; for others the best
    /// one there is is chosen, as Auto Select does on the Mac, unless the user chose one.
    public func add(uri: String, title: String, place: String = "", use: Use = .auto, _ done: @escaping (String?) -> Void) {
        let id = Self.id(for: title, taken: all.filter(\.isAdded).map(\.id)), device = devices.first { $0.uri == uri }
        func set(_ model: String, then failed: @escaping (String) -> Void) {
            run("lpadmin", ["-p", id, "-E", "-v", uri, "-m", model, "-D", title] + (place.isEmpty ? [] : ["-L", place]), asks: true) { [self] problem in
                // CUPS keeps what it could not set up.
                guard let problem, !problem.isEmpty else { return done(problem) }
                run("lpadmin", ["-x", id], asks: false) { _ in failed(problem) }
            }
        }
        func withDriver(_ described: Device?, else problem: String) {
            Application.shared.loop.inBackground({ Self.drivers(for: described).first }) { driver in
                guard let driver else { return done(problem) }
                set(driver.name) { done(Self.reason($0)) }
            }
        }
        switch use {
        case .driver(let driver): set(driver.name) { done(Self.reason($0)) }
        case .auto where Self.speaksIPP(uri):
            set("everywhere") { problem in
                // A printer too old to work without a driver may still say what it is.
                Application.shared.loop.inBackground({ Self.describe(uri) }) { described in
                    guard let described else { return done(Self.reason(problem)) }
                    withDriver(described, else: Self.reason(problem))
                }
            }
        case .auto: withDriver(device, else: tr("No driver was found for this printer. Choose one under Use."))
        }
    }
    public func rename(_ printer: Printer, _ title: String, _ done: @escaping (String?) -> Void) { run("lpadmin", ["-p", printer.id, "-D", title], asks: true, done) }
    public func remove(_ printer: Printer, _ done: @escaping (String?) -> Void) { run("lpadmin", ["-x", printer.id], asks: true, done) }
    /// After a problem it waits until somebody says so.
    public func resume(_ printer: Printer, _ done: @escaping (String?) -> Void) { run("cupsenable", [printer.id], asks: true, done) }
    /// What is waiting stays, and can wait for long.
    public func pause(_ printer: Printer, _ done: @escaping (String?) -> Void) { run("cupsdisable", [printer.id], asks: true, done) }
    public func hold(_ job: Job, _ isHeld: Bool, _ done: @escaping (String?) -> Void) { run("lp", ["-i", "\(job.printer)-\(job.id)", "-H", isHeld ? "hold" : "resume"], asks: false, done) }
    /// Before all others that wait.
    public func hurry(_ job: Job, _ done: @escaping (String?) -> Void) { run("lp", ["-i", "\(job.printer)-\(job.id)", "-q", "100"], asks: false, done) }
    public func cancel(_ job: Job, _ done: @escaping (String?) -> Void) { run("cancel", ["\(job.printer)-\(job.id)"], asks: false, done) }
    public func printTestPage(_ printer: Printer, _ done: @escaping (String?) -> Void) {
        run("lp", ["-d", printer.id, "-t", tr("Test Page"), "/usr/share/cups/data/default-testpage.pdf"], asks: false, done)
    }

    /// CUPS has its own copy of the file when `done` runs.
    func print(_ path: String, on printer: Printer, title: String, copies: Int, pages: String, twoSided: Bool, media: String? = nil, _ done: @escaping (String?) -> Void) {
        run("lp", Self.words(path, printer.id, title, copies, pages, twoSided, media: media), asks: false, done)
    }
    static func words(_ path: String, _ id: String, _ title: String, _ copies: Int, _ pages: String, _ twoSided: Bool, media: String? = nil) -> [String] {
        ["-d", id, "-t", title, "-n", "\(copies)"] + (pages.isEmpty ? [] : ["-P", pages]) + (media.map { ["-o", "media=" + $0] } ?? [])
            + ["-o", "sides=" + (twoSided ? "two-sided-long-edge" : "one-sided"), "-o", "fit-to-page", "--", path]
    }

    /// CUPS lets administrators of printers do it at once. For others the
    /// system asks for a password, if it can.
    private func run(_ tool: String, _ arguments: [String], asks: Bool, _ done: @escaping (String?) -> Void) {
        Application.shared.loop.inBackground({ () -> String? in
            func attempt(_ program: String, _ arguments: [String]) -> (Int32, String) {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: program)
                process.arguments = arguments
                (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, output)
                var environment = ProcessInfo.processInfo.environment
                environment["LC_ALL"] = "C.UTF-8"
                process.environment = environment
                do { try process.run() } catch { return (127, tr("This computer has no program for it.")) }
                let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                return (process.terminationStatus, text)
            }
            let path = ["/usr/sbin/", "/usr/bin/"].map { $0 + tool }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/" + tool
            var (status, text) = attempt(path, arguments)
            let isRefused = ["Forbidden", "Unauthorized", "not authorized", "Password for"].contains { text.contains($0) }
            if status != 0, asks, isRefused {
                (status, text) = attempt("/usr/bin/pkexec", [path] + arguments)
                // Cancelled, or not allowed.
                if status == 126 { return "" }
            }
            guard status != 0 else { return nil }
            let line = text.split(separator: "\n").first { !$0.contains("Password for") }.map(String.init) ?? tr("The printer did not answer.")
            return line.replacingOccurrences(of: "\(tool): ", with: "")
        }) { [self] problem in
            read()
            done(problem)
        }
    }
    // MARK: Printers that need a driver

    /// A printer that CUPS's own programs find: on USB, or an older one in the network.
    public struct Device: Equatable, Sendable {
        public var uri: String, title: String, model: String, place: String
        /// What the printer says it is, in the form of IEEE 1284, which drivers are matched to.
        public var id: String
        public var isUSB: Bool { uri.hasPrefix("usb:") }
        public init(uri: String, title: String, model: String, place: String = "", id: String = "") { (self.uri, self.title, self.model, self.place, self.id) = (uri, title, model, place, id) }
    }
    /// The program that turns what is printed into what a printer understands.
    public struct Driver: Equatable, Sendable {
        /// What CUPS calls it, and what people do.
        public var name: String, title: String
        public init(name: String, title: String) { (self.name, self.title) = (name, title) }
        public static let postScript = Driver(name: "drv:///sample.drv/generic.ppd", title: tr("Generic PostScript Printer"))
        public static let pcl = Driver(name: "drv:///sample.drv/generpcl.ppd", title: tr("Generic PCL Laser Printer"))
    }
    public enum Use: Equatable, Sendable { case auto, driver(Driver) }
    public private(set) var devices: [Device] = []
    private var isLookingForDevices = false
    /// Looks for printers that need a driver, which takes a few seconds. Those that speak IPP are in `all`.
    public func lookForDevices() {
        guard !isLookingForDevices else { return }
        isLookingForDevices = true
        Application.shared.loop.inBackground({ Self.findDevices() }) { [self] found in
            isLookingForDevices = false
            if found != devices { devices = found; observers.tell() }
        }
    }
    /// Only administrators of printers may ask; for others it stays empty.
    static func findDevices() -> [Device] {
        guard let request = ippNewRequest(IPP_OP_CUPS_GET_DEVICES) else { return [] }
        ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER, "timeout", 3)
        strings(request, IPP_TAG_NAME, "include-schemes", ["usb", "dnssd", "snmp"])
        guard let answer = cupsDoRequest(nil, request, "/") else { return [] }
        defer { ippDelete(answer) }
        return devices(records(answer))
    }
    static func devices(_ records: [[String: [String]]]) -> [Device] {
        var out: [Device] = []
        for fields in records {
            func text(_ key: String) -> String { fields[key]?.first?.trimmingCharacters(in: .whitespaces) ?? "" }
            let uri = text("device-uri"), model = text("device-make-and-model")
            // Backends also name what they could reach, without a printer; and those that speak
            // IPP in the network are found as printers already.
            guard uri.contains("://"), !uri.contains("._ipp"), model != "Unknown" else { continue }
            let title = text("device-info").isEmpty ? model : text("device-info")
            // The same printer can be found in more than one way.
            guard !out.contains(where: { $0.title == title && $0.model == model }) else { continue }
            out.append(Device(uri: uri, title: title, model: model, place: text("device-location"), id: text("device-id")))
        }
        return out
    }
    static func speaksIPP(_ uri: String) -> Bool {
        let scheme = URL(string: uri)?.scheme ?? ""
        return ["ipp", "ipps"].contains(scheme) || (scheme == "dnssd" && uri.contains("._ipp"))
    }
    /// Those that fit the printer, the best first. CUPS ranks them by what the printer says it is.
    public static func drivers(for device: Device?) -> [Driver] {
        guard let device, !(device.id.isEmpty && device.model.isEmpty) else { return [] }
        return ppds { request in
            if !device.id.isEmpty { ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_TEXT, "ppd-device-id", nil, device.id) }
            if !device.model.isEmpty { ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_TEXT, "ppd-make-and-model", nil, device.model) }
            ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER, "limit", 25)
        }
    }
    /// Every driver there is, by name, each once.
    public static func allDrivers() -> [Driver] {
        var seen: Set<String> = []
        return ppds { _ in }.filter { seen.insert($0.title).inserted }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    private static func ppds(_ ask: (OpaquePointer) -> Void) -> [Driver] {
        guard let request = ippNewRequest(IPP_OP_CUPS_GET_PPDS) else { return [] }
        ask(request)
        strings(request, IPP_TAG_KEYWORD, "requested-attributes", ["ppd-name", "ppd-make-and-model"])
        guard let answer = cupsDoRequest(nil, request, "/") else { return [] }
        defer { ippDelete(answer) }
        return records(answer).compactMap { fields in
            guard let name = fields["ppd-name"]?.first, let title = fields["ppd-make-and-model"]?.first, !name.isEmpty else { return nil }
            // Drivers that need a printer's own driver make no sense here.
            return name == "everywhere" ? nil : Driver(name: name, title: title)
        }
    }
    /// What an IPP printer says it is.
    static func describe(_ uri: String) -> Device? {
        guard let url = URLComponents(string: uri), let scheme = url.scheme, ["ipp", "ipps"].contains(scheme), let host = url.host,
              let http = httpConnect2(host, Int32(url.port ?? 631), nil, AF_UNSPEC, scheme == "ipps" ? HTTP_ENCRYPTION_ALWAYS : HTTP_ENCRYPTION_IF_REQUESTED, 1, 4000, nil) else { return nil }
        defer { httpClose(http) }
        guard let request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES) else { return nil }
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", nil, uri)
        strings(request, IPP_TAG_KEYWORD, "requested-attributes", ["printer-make-and-model", "printer-device-id"])
        guard let answer = cupsDoRequest(http, request, url.path.isEmpty ? "/" : url.path) else { return nil }
        defer { ippDelete(answer) }
        let fields = records(answer).first ?? [:], model = fields["printer-make-and-model"]?.first ?? "", id = fields["printer-device-id"]?.first ?? ""
        return model.isEmpty && id.isEmpty ? nil : Device(uri: uri, title: model, model: model, id: id)
    }
    private static func strings(_ request: OpaquePointer, _ tag: ipp_tag_t, _ name: String, _ values: [String]) {
        let copies = values.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        copies.map { UnsafePointer($0) }.withUnsafeBufferPointer { ippAddStrings(request, IPP_TAG_OPERATION, tag, name, Int32(values.count), nil, $0.baseAddress) }
    }
    /// What CUPS answered, one record for each thing it describes, in the order given.
    private static func records(_ answer: OpaquePointer) -> [[String: [String]]] {
        var out: [[String: [String]]] = [], fields: [String: [String]] = [:]
        var next = ippFirstAttribute(answer)
        while let attribute = next {
            next = ippNextAttribute(answer)
            // An attribute without a name is between two records.
            guard ippGetGroupTag(attribute) == IPP_TAG_PRINTER, let name = ippGetName(attribute) else {
                if !fields.isEmpty { out.append(fields); fields = [:] }
                continue
            }
            let tag = ippGetValueTag(attribute)
            fields[String(cString: name)] = (0..<ippGetCount(attribute)).compactMap { i in
                if tag == IPP_TAG_INTEGER || tag == IPP_TAG_ENUM { return String(ippGetInteger(attribute, i)) }
                return ippGetString(attribute, i, nil).map { String(cString: $0) }
            }
        }
        if !fields.isEmpty { out.append(fields) }
        return out
    }

    /// What CUPS says is for people who know printers from the inside.
    static func reason(_ problem: String) -> String {
        if problem.contains("required IPP attributes") { return tr("What answers there is not a printer, or it is too old to work without a driver.") }
        if ["resolve", "connect", "Host is down", "No route", "not exist", "unavailable"].contains(where: { problem.contains($0) }) { return tr("It does not answer. Make sure that it is on and in the same network.") }
        return problem
    }
    /// CUPS allows no spaces and few other characters in its names.
    static func id(for title: String, taken: [String]) -> String {
        var base = String(title.unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") ? Character($0) : "_" }.prefix(100))
        if base.allSatisfy({ $0 == "_" }) { base = tr("Printer") }
        return taken.contains(base) ? (2...).lazy.map { "\(base)_\($0)" }.first { !taken.contains($0) }! : base
    }
    /// What was typed for a printer that is not found by itself: an address is
    /// enough, with the usual place on modern printers.
    public static func uri(for text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.contains("://") { return URL(string: text)?.host == nil ? nil : text }
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || "/\\@?#".contains($0) }) else { return nil }
        return "ipp://\(text)/ipp/print"
    }
}
