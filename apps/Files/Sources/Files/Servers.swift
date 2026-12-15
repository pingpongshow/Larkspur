import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Connects to folders of other computers. The system's own service does the
/// work; this answers its questions.
final class Servers {
    private static var active: [Servers] = []
    private var address: String
    private let done: (String?) -> Void
    private weak var window: Window?
    private var process = Process(), input = Pipe(), output = Pipe()
    private var text = "", asked = 0, wasStopped = false

    /// `done` gets the folder, or nil if it did not work; the user knows why then.
    /// Gives back a way to stop it.
    @discardableResult
    static func connect(_ address: String, on window: Window?, _ done: @escaping (String?) -> Void) -> () -> Void {
        let new = Servers(address, window, done)
        active.append(new)
        new.start()
        return { [weak new] in new?.stop() }
    }
    private init(_ address: String, _ window: Window?, _ done: @escaping (String?) -> Void) { (self.address, self.window, self.done) = (address, window, done) }

    private func start() {
        (process, input, output, text, asked) = (Process(), Pipe(), Pipe(), "", 0)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gio")
        process.arguments = ["mount", address]
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, output)
        let loop = Application.shared.loop, reader = output.fileHandleForReading.fileDescriptor
        loop.whenReadable(reader) { [self] in
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = read(reader, &buffer, buffer.count)
            guard n > 0 else { loop.stopReading(reader); return finish() }
            text += String(decoding: buffer[..<n], as: UTF8.self)
            answer()
        }
        do { try process.run() } catch { loop.stopReading(reader); return fail(tr("The system’s service for servers is missing.")) }
        // Only the other side keeps it open now.
        try? output.fileHandleForWriting.close()
    }
    private var questions: [(name: String, isSecret: Bool)] = [], user = "", domain = "", password = "", isKnown = false, isReady = false

    /// It asks line by line for what it needs to know.
    private func answer() {
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard line.hasSuffix(": ") || line.hasSuffix("? ") else { return }
        text = ""
        func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
        if line.hasPrefix("User") {
            // The same question again means that the answers were wrong.
            asked += 1
            // For one of its folders the server asks once more.
            if asked == 1, isKnown { (isReady, _) = (true, send(user)) } else { ask(isWrong: asked > 1) { [self] in (isReady, _) = (true, send(user)) } }
        } else if line.hasPrefix("Domain") { send(domain) }
        else if line.hasPrefix("Password") {
            // Each answer goes out once: a wrong one again and again may lock the account.
            if isReady { isReady = false; return send(password) }
            asked += 1
            if asked == 1, isKnown { send(password) } else { ask(isWrong: asked > 1) { [self] in send(password) } }
        } else { choose(line, send) }
    }
    private func ask(isWrong: Bool, _ go: @escaping () -> Void) {
        let name = TextField(user.isEmpty ? NSUserName() : user, placeholder: tr("Name")), secret = TextField(placeholder: tr("Password"), isSecure: true)
        let host = URL(string: address)?.host ?? address
        let alert = Alert(isWrong ? tr("The name or password was not right.") : tr("Enter your name and password for “\(host)”."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, secret])
        alert.button(tr("Connect")) { [self] in
            let parts = name.text.split(separator: "\\", maxSplits: 1).map(String.init)
            (domain, user) = parts.count == 2 ? (parts[0], parts[1]) : ("WORKGROUP", name.text)
            (password, isKnown) = (secret.text, true)
            go()
        }
        alert.button(tr("Cancel"), role: .cancel) { [self] in stop() }
        let shown = alert.show(on: Operations.usable(window))
        shown.focus(secret)
    }
    /// Such as whether to trust a computer that is not known yet.
    private func choose(_ line: String, _ send: @escaping (String) -> Void) {
        Alert(tr("Are you sure you want to connect to “\(URL(string: address)?.host ?? address)”?"), message: tr("Its identity can’t be verified."), style: .warning)
            .button(tr("Cancel"), role: .cancel) { [self] in stop() }
            .button(tr("Connect")) { send("1") }.show(on: Operations.usable(window))
    }
    private func stop() {
        guard !wasStopped, Self.active.contains(where: { $0 === self }) else { return }
        wasStopped = true
        if process.isRunning { process.terminate() } else { end(); done(nil) }
    }

    private func end() {
        Self.active.removeAll { $0 === self }
        password = ""
    }
    private func finish() {
        process.waitUntilExit()
        if wasStopped { end(); return done(nil) }
        // Also a server that was there before is fine.
        guard process.terminationStatus == 0 || text.contains("already mounted") else {
            return fail(text.split(separator: "\n").last.map { $0.replacingOccurrences(of: "gio: \(address): ", with: "").replacingOccurrences(of: address + ": ", with: "") } ?? "")
        }
        if Self.isWhole(address) { return listFolders() }
        find(tries: 10)
    }
    /// Whether only the server is named, which may share several folders.
    static func isWhole(_ address: String) -> Bool {
        guard address.hasPrefix("smb://"), let url = URL(string: address) else { return false }
        return url.host != nil && url.path.split(separator: "/").isEmpty
    }
    private func listFolders() {
        let task = address
        Application.shared.loop.inBackground({ Self.list(task, ["standard::name", "standard::display-name", "standard::target-uri"]) }) { [self] found in
            guard !wasStopped else { return }
            // The system's own ones are not for people.
            let names = (found ?? []).compactMap { one in (one["standard::target-uri"].flatMap { URL(string: $0)?.path.split(separator: "/").first.map(String.init) } ?? one["standard::display-name"]) }
                .filter { !$0.hasSuffix("$") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let host = URL(string: address)?.host ?? address
            guard !names.isEmpty else { return fail(found == nil ? "" : tr("“\(host)” shares no folders with you.")) }
            if names.count == 1 { return go(on: names[0]) }
            var chosen = names[0]
            let list = TableView(list: names.count, symbol: { _ in .folder }) { names[$0] }
            list.accessibilityLabel = tr("Folders")
            list.selectedRows = [0]
            let alert = Alert(tr("Which folder of “\(host)” do you want to open?"))
            alert.extra = Boxed(list, height: Double(min(6, max(3, names.count))) * 24 + 12)
            alert.button(tr("Open")) { [self] in go(on: chosen) }
            alert.button(tr("Cancel"), role: .cancel) { [self] in stop() }
            let shown = alert.show(on: Operations.usable(window))
            list.onSelect = { rows in if let row = rows.first { chosen = names[row] } }
            list.onOpen = { [self, unowned shown] row in shown.close(); go(on: names[row]) }
            list.focus()
        }
    }
    private func go(on folder: String) {
        let base = address.hasSuffix("/") ? address : address + "/"
        address = base + (folder.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folder)
        start()
    }

    /// What the system's service finds at an address, with what is asked about each.
    static func list(_ address: String, _ attributes: [String]) -> [[String: String]]? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gio")
        process.arguments = ["list", "-a", attributes.joined(separator: ","), address]
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
        (process.standardOutput, process.standardError) = (pipe, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return process.terminationStatus == 0 ? parse(list: text, attributes) : nil
    }
    /// One line each: name, size, kind, and then the attributes, whose values may
    /// have spaces.
    static func parse(list text: String, _ attributes: [String]) -> [[String: String]] {
        text.split(separator: "\n").map { line in
            let rest = line.split(separator: "\t", maxSplits: 3).dropFirst(3).first.map(String.init) ?? ""
            let starts = attributes.compactMap { name in (rest.hasPrefix(name + "=") ? rest.startIndex..<rest.index(rest.startIndex, offsetBy: name.count + 1) : rest.range(of: " " + name + "=")).map { (name, $0) } }
                .sorted { $0.1.lowerBound < $1.1.lowerBound }
            var out: [String: String] = [:]
            for (i, (name, range)) in starts.enumerated() { out[name] = String(rest[range.upperBound..<(i + 1 < starts.count ? starts[i + 1].1.lowerBound : rest.endIndex)]) }
            return out
        }
    }
    private func fail(_ reason: String) {
        end()
        Alert(tr("There was a problem connecting to “\(URL(string: address)?.host ?? address)”."), message: reason.isEmpty ? tr("The server may not exist, or it may be off. Check the name and your network, and try again.") : reason, style: .warning)
            .show(on: Operations.usable(window))
        done(nil)
    }
    /// The folder may take a moment to appear.
    private func find(tries: Int) {
        let task = address
        Application.shared.loop.inBackground({ () -> String? in
            let info = Process(), pipe = Pipe()
            info.executableURL = URL(fileURLWithPath: "/usr/bin/gio")
            info.arguments = ["info", "-a", "standard::name", task]
            info.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
            (info.standardOutput, info.standardError) = (pipe, FileHandle.nullDevice)
            guard (try? info.run()) != nil else { return nil }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            info.waitUntilExit()
            let path = text.split(separator: "\n").first { $0.hasPrefix("local path: ") }.map { String($0.dropFirst(12)) }
            return path.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        }) { [self] path in
            guard !wasStopped else { return }
            if let path {
                end()
                Disks.shared.updateRemote()
                return done(path)
            }
            if tries > 0 { Application.shared.loop.schedule(after: 0.3) { [self] in find(tries: tries - 1) } }
            else { fail(tr("It is connected, but its files can’t be shown.")) }
        }
    }

    static func disconnect(_ mount: String, name: String, on window: Window?) {
        Application.shared.loop.inBackground({ () -> Bool in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gio")
            process.arguments = ["mount", "-u", mount]
            (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }) { worked in
            if !worked { Alert(tr("“\(name)” can’t be disconnected."), message: tr("Files on it may be in use. Close them and try again."), style: .warning).show(on: Operations.usable(window)) }
        }
    }

    // MARK: Addresses

    /// What people type, as the system wants it.
    static func normal(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\\\\") { s = s.dropFirst(2).replacingOccurrences(of: "\\", with: "/") }
        if s.hasPrefix("//") { s = String(s.dropFirst(2)) }
        if s.isEmpty || s.hasSuffix("://") { return "" }
        for (from, to) in [("cifs://", "smb://"), ("ssh://", "sftp://"), ("http://", "dav://"), ("https://", "davs://")] where s.lowercased().hasPrefix(from) { return to + s.dropFirst(from.count) }
        return s.contains("://") ? s : "smb://" + s
    }
}
