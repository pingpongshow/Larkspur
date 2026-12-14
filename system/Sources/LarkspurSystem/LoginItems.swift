import Foundation

/// What opens by itself when the user logs in. It is the folder that all Linux apps
/// know for this, so what they put there themselves is shown and can be turned off, too.
public enum LoginItems {
    public struct Item: Equatable {
        public var id: String, name: String, isOn: Bool
        /// What it starts, for one that is no installed app.
        public var command: String
    }
    public static let folder = (ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config") + "/autostart"

    static func read(_ text: String, id: String) -> (item: Item, entry: DesktopEntry)? {
        guard var entry = DesktopEntry.parse(text, id: id, languages: []) else { return nil }
        var values: [String: String] = [:], isMain = false
        for line in text.split(separator: "\n") {
            if line.hasPrefix("[") { isMain = line.hasPrefix("[Desktop Entry]"); continue }
            if isMain, let equal = line.firstIndex(of: "=") { values[line[..<equal].trimmingCharacters(in: .whitespaces)] = line[line.index(after: equal)...].trimmingCharacters(in: .whitespaces) }
        }
        func list(_ key: String) -> [String]? { values[key].map { $0.split(separator: ";").map { $0.lowercased() } } }
        // Meant for another desktop.
        if let only = list("OnlyShowIn"), !only.contains("larkspur") { return nil }
        if list("NotShowIn")?.contains("larkspur") == true { return nil }
        entry.isHidden = false
        return (Item(id: id, name: entry.name, isOn: values["Hidden"] != "true" && values["X-GNOME-Autostart-enabled"] != "false", command: entry.command), entry)
    }
    private static func file(_ id: String) -> String { "\(folder)/\(id).desktop" }
    private static func text(_ id: String) -> String? { FileManager.default.contents(atPath: file(id)).map { String(decoding: $0.prefix(65536), as: UTF8.self) } }
    private static func all() -> [(item: Item, entry: DesktopEntry)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".desktop") && !$0.hasPrefix(".") }.compactMap { name in
            let id = String(name.dropLast(8))
            guard var found = text(id).flatMap({ read($0, id: id) }) else { return nil }
            // Its usual name, in the language of the user.
            if let known = DesktopEntry.find(id) { found.item.name = known.name }
            return found
        }.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
    }
    public static func list() -> [Item] { all().map(\.item) }
    public static func contains(_ id: String) -> Bool { text(id).flatMap { read($0, id: id) }?.item.isOn ?? false }

    /// The same text, on or off.
    static func turned(_ text: String, on: Bool) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { line in !["Hidden", "X-GNOME-Autostart-enabled"].contains { line.hasPrefix($0 + "=") || line.hasPrefix($0 + " ") } }
        if !on, let head = lines.firstIndex(where: { $0.hasPrefix("[Desktop Entry]") }) { lines.insert("Hidden=true", at: head + 1) }
        return lines.joined(separator: "\n")
    }
    @discardableResult
    public static func set(_ id: String, on: Bool) -> Bool { text(id).map { write(turned($0, on: on), id) } ?? false }
    /// Adds an app. `command` is for one that wants to start in another way than usual.
    @discardableResult
    public static func add(_ entry: DesktopEntry, command: String? = nil) -> Bool {
        func plain(_ s: String) -> String { String(s.map { $0.isNewline ? " " : $0 }) }
        return write("[Desktop Entry]\nType=Application\nName=\(plain(entry.name))\nExec=\(plain(command ?? entry.command))\nIcon=\(plain(entry.icon))\n" + (entry.needsTerminal ? "Terminal=true\n" : ""), entry.id)
    }
    @discardableResult
    public static func remove(_ id: String) -> Bool { !id.contains("/") && (try? FileManager.default.removeItem(atPath: file(id))) != nil }
    private static func write(_ text: String, _ id: String) -> Bool {
        guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return false }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return (try? Data(text.utf8).write(to: URL(fileURLWithPath: file(id)), options: .atomic)) != nil
    }

    /// Opens all of them. Once for each login: `session` tells one from the next, also
    /// when the shell has to start again in the middle of it.
    public static func open(session: String, marker: String? = nil) {
        let marker = marker ?? (ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"] ?? NSTemporaryDirectory()) + "/larkspur-login-items"
        guard FileManager.default.contents(atPath: marker).map({ String(decoding: $0, as: UTF8.self) }) != session, (try? Data(session.utf8).write(to: URL(fileURLWithPath: marker))) != nil else { return }
        for (item, entry) in all() where item.isOn {
            // One that changed nothing about how it starts is opened as from the Dock.
            if let known = DesktopEntry.find(item.id), known.command == entry.command { Launcher.open(known) } else if let words = entry.arguments(nil, files: []) { _ = Launcher.run(words, in: entry.folder) }
        }
    }
}
