import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Connects to folders of other computers. The system's own service does the
/// work; this answers its questions.
final class Servers {
    private static var active: [Servers] = []
    private let address: String, done: (String?) -> Void
    private weak var window: Window?
    private let process = Process(), input = Pipe(), output = Pipe()
    private var text = "", asked = 0, wasStopped = false

    /// `done` gets the folder, or nil if it did not work; the user knows why then.
    static func connect(_ address: String, on window: Window?, _ done: @escaping (String?) -> Void) {
        let new = Servers(address, window, done)
        active.append(new)
        new.start()
    }
    private init(_ address: String, _ window: Window?, _ done: @escaping (String?) -> Void) { (self.address, self.window, self.done) = (address, window, done) }

    private func start() {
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
        do { try process.run() } catch { loop.stopReading(reader); end(); return fail("The system’s service for servers is missing.") }
        // Only the other side keeps it open now.
        try? output.fileHandleForWriting.close()
    }
    private var questions: [(name: String, isSecret: Bool)] = [], user = "", domain = "", password = ""

    /// It asks line by line for what it needs to know.
    private func answer() {
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard line.hasSuffix(": ") || line.hasSuffix("? ") else { return }
        text = ""
        func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
        if line.hasPrefix("User") {
            // The same question again means that the answers were wrong.
            asked += 1
            ask(isWrong: asked > 1) { [self] in send(user) }
        } else if line.hasPrefix("Domain") { send(domain) }
        else if line.hasPrefix("Password") {
            if asked == 0 { asked = 1; ask(isWrong: false) { [self] in send(password) } } else { send(password) }
        } else { choose(line, send) }
    }
    private func ask(isWrong: Bool, _ go: @escaping () -> Void) {
        let name = TextField(user.isEmpty ? NSUserName() : user, placeholder: "Name"), secret = TextField(placeholder: "Password", isSecure: true)
        let host = URL(string: address)?.host ?? address
        let alert = Alert(isWrong ? "The name or password was not right." : "Enter your name and password for “\(host)”.")
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, secret])
        alert.button("Connect") { [self] in
            let parts = name.text.split(separator: "\\", maxSplits: 1).map(String.init)
            (domain, user) = parts.count == 2 ? (parts[0], parts[1]) : ("WORKGROUP", name.text)
            password = secret.text
            go()
        }
        alert.button("Cancel", role: .cancel) { [self] in stop() }
        let shown = alert.show(on: Operations.usable(window))
        shown.focus(secret)
    }
    /// Such as whether to trust a computer that is not known yet.
    private func choose(_ line: String, _ send: @escaping (String) -> Void) {
        Alert("Are you sure you want to connect to “\(URL(string: address)?.host ?? address)”?", message: "Its identity can’t be verified.", style: .warning)
            .button("Cancel", role: .cancel) { [self] in stop() }
            .button("Connect") { send("1") }.show(on: Operations.usable(window))
    }
    private func stop() { wasStopped = true; process.terminate() }

    private func end() { Self.active.removeAll { $0 === self } }
    private func finish() {
        process.waitUntilExit()
        end()
        (password) = ""
        if wasStopped { return done(nil) }
        // Also a server that was there before is fine.
        guard process.terminationStatus == 0 || text.contains("already mounted") else {
            return fail(text.split(separator: "\n").last.map { $0.replacingOccurrences(of: "gio: \(address): ", with: "").replacingOccurrences(of: address + ": ", with: "") } ?? "")
        }
        find(tries: 10)
    }
    private func fail(_ reason: String) {
        Alert("There was a problem connecting to “\(URL(string: address)?.host ?? address)”.", message: reason.isEmpty ? "The server may not exist, or it may be off. Check the name and your network, and try again." : reason, style: .warning)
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
            if let path {
                Disks.shared.updateRemote()
                return done(path)
            }
            if tries > 0 { Application.shared.loop.schedule(after: 0.3) { [self] in find(tries: tries - 1) } }
            else { fail("It is connected, but its files can’t be shown.") }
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
            if !worked { Alert("“\(name)” can’t be disconnected.", message: "Files on it may be in use. Close them and try again.", style: .warning).show(on: Operations.usable(window)) }
        }
    }

    // MARK: Asking for an address

    private static weak var dialog: Window?
    static func showDialog(_ connected: @escaping (String) -> Void) {
        if let dialog { return dialog.activate() }
        let recent = FilesServers.store.settings.recent
        let field = TextField(recent.first ?? "smb://", placeholder: "smb://server/folder")
        field.accessibilityLabel = "Server Address"
        let list = TableView(list: recent.count, symbol: { _ in .server }) { recent[$0] }
        list.accessibilityLabel = "Recent Servers"
        list.emptyMessage = "No Recent Servers"
        list.onSelect = { rows in if let row = rows.first { field.text = recent[row] } }
        let spinner = Spinner()
        spinner.isHidden = true
        var window: Window!
        let cancel = Button("Cancel") { window.close() }
        cancel.isCancel = true
        let connect = Button("Connect", style: .prominent) {}
        connect.isDefault = true
        connect.action = {
            let address = normal(field.text)
            guard !address.isEmpty else { return Sound.alert() }
            (connect.isEnabled, spinner.isHidden) = (false, false)
            Servers.connect(address, on: window) { path in
                (connect.isEnabled, spinner.isHidden) = (true, true)
                guard let path else { return }
                FilesServers.store.change { $0.recent = Array(([address] + $0.recent.filter { $0 != address }).prefix(10)) }
                window.close()
                connected(path)
            }
        }
        list.onOpen = { _ in connect.action() }
        let stack = Stack(.vertical, spacing: 10, insets: Insets(20), alignment: .fill,
                          [Label("Server Address", font: Font(size: 12, weight: 600)), field, Label("Recent Servers", font: Font(size: 12, weight: 600)), list,
                           Stack(.horizontal, spacing: 8, [spinner, Spacer(), cancel, connect])]).stretching(list)
        window = Window(title: "Connect to Server", size: Size(420, 320), minimumSize: Size(360, 260))
        window.content.addSubview(Filling(stack))
        window.focus(field)
        field.select(0..<field.text.utf16.count)
        dialog = window
    }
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

struct FilesServers: Codable, Equatable {
    var recent: [String] = []
    static let store = SettingsStore("servers", initial: FilesServers())
}

/// Fills the view it is in.
final class Filling: View {
    let inner: View
    init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    override func layout() {
        if let superview { frame = superview.bounds }
        inner.frame = bounds
    }
}
