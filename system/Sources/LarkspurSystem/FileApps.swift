import Foundation
@_spi(Shell) import LarkspurKit

/// Which apps open which files, from the lists that Linux desktops share.
public enum FileApps {
    private static var config: String {
        ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config"
    }
    private static var lists: [String] {
        let system = (ProcessInfo.processInfo.environment["XDG_CONFIG_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/etc/xdg").split(separator: ":").map(String.init)
        return ([config] + system + DesktopEntry.folders).flatMap { ["\($0)/larkspur-mimeapps.list", "\($0)/mimeapps.list"] }
    }

    /// Sections with their lines.
    static func parse(_ text: String) -> [String: [String: [String]]] {
        var out: [String: [String: [String]]] = [:], section = ""
        for line in text.split(separator: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]") { section = String(line.dropFirst().dropLast()); continue }
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            out[section, default: [:]][key] = line[line.index(after: equals)...].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return out
    }
    private static func read(_ file: String) -> [String: [String: [String]]] { (try? String(contentsOfFile: file, encoding: .utf8)).map(parse) ?? [:] }

    /// What a file is for these lists, such as `inode/directory`.
    public static func kind(of path: String) -> String {
        guard let file = FileEntry(path) else { return "application/octet-stream" }
        if file.isFolder || file.isApp && !file.name.hasSuffix(".desktop") { return "inode/directory" }
        if let kind = FileKinds.shared.kind(ofFileNamed: file.name) { return kind }
        // Without a telling name, at least text is recognized.
        guard let handle = FileHandle(forReadingAtPath: path) else { return "application/octet-stream" }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 4096)) ?? nil
        guard let start else { return "text/plain" }
        if start.starts(with: [0x7F, 0x45, 0x4C, 0x46]) { return "application/x-executable" }
        if start.starts(with: Data("%PDF-".utf8)) { return "application/pdf" }
        if start.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if start.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        return start.contains(0) ? "application/octet-stream" : "text/plain"
    }

    /// The kind itself, and those it is a special case of.
    private static func family(_ kind: String) -> [String] {
        var out = [kind], next = 0
        let parents = Dictionary(grouping: ((try? String(contentsOfFile: "/usr/share/mime/subclasses", encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }.filter { $0.count == 2 }, by: { $0[0] })
        while next < out.count {
            for parent in parents[out[next]]?.map({ $0[1] }) ?? [] where !out.contains(parent) { out.append(parent) }
            next += 1
        }
        // All text can be read as text.
        if kind.hasPrefix("text/"), !out.contains("text/plain") { out.append("text/plain") }
        return out.filter { $0 != "application/octet-stream" || kind == $0 }
    }

    /// The apps for a file, the preferred one first.
    public static func apps(for kind: String) -> [DesktopEntry] {
        let lists = lists.map(read), caches = DesktopEntry.folders.map { read($0 + "/mimeinfo.cache")["MIME Cache"] ?? [:] }
        var ids: [String] = []
        let family = family(kind)
        for kind in family {
            let removed = Set(lists.flatMap { $0["Removed Associations"]?[kind] ?? [] })
            let found = lists.flatMap { $0["Default Applications"]?[kind] ?? [] } + lists.flatMap { $0["Added Associations"]?[kind] ?? [] } + caches.flatMap { $0[kind] ?? [] }
            for id in found where !ids.contains(id) && !removed.contains(id) { ids.append(id) }
        }
        return ids.compactMap { id in id.hasSuffix(".desktop") ? DesktopEntry.find(String(id.dropLast(8))) : nil }
    }
    /// Every installed app that shows up in menus, by name.
    public static func all() -> [DesktopEntry] {
        var seen: Set<String> = []
        return DesktopEntry.folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }.filter { $0.hasSuffix(".desktop") && seen.insert($0).inserted }
            .compactMap { DesktopEntry.find(String($0.dropLast(8))) }.filter { !$0.isHidden && !$0.command.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// From now on this app opens all files of a kind.
    public static func setDefault(_ app: DesktopEntry, for kind: String) throws {
        let file = config + "/mimeapps.list", name = app.id + ".desktop"
        var lines = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        while lines.last?.isEmpty == true { lines.removeLast() }
        let start = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "[Default Applications]" } ?? {
            lines.append("[Default Applications]")
            return lines.count - 1
        }()
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("[") } ?? lines.count
        lines.replaceSubrange((start + 1)..<end, with: ["\(kind)=\(name)"] + lines[(start + 1)..<end].filter { $0.split(separator: "=").first?.trimmingCharacters(in: .whitespaces) != kind })
        try FileManager.default.createDirectory(atPath: config, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }

    /// Opens files with the app for their kind, all files for one app together.
    /// `app` overrides that.
    public static func open(_ files: [String], with app: DesktopEntry? = nil, failed: @escaping (_ title: String, _ message: String) -> Void) {
        var groups: [(app: DesktopEntry, files: [String])] = []
        for file in files {
            // Addresses go to the app for what they begin with, such as https.
            if !file.hasPrefix("/"), let url = URL(string: file), let scheme = url.scheme?.lowercased(), scheme != "file" {
                guard let found = app ?? apps(for: "x-scheme-handler/" + scheme).first else {
                    failed(tr("There is no app to open “\(file)”."), scheme.hasPrefix("http") ? tr("Install a web browser first.") : tr("Install an app for addresses that begin with “\(scheme)”."))
                    continue
                }
                groups.append((found, [file]))
                continue
            }
            let file = file.hasPrefix("file:") ? URL(string: file)?.path ?? file : file
            guard FileManager.default.fileExists(atPath: file) else {
                failed(tr("“\((file as NSString).lastPathComponent)” can’t be opened."), tr("It can’t be found any more."))
                continue
            }
            if app == nil, let bundle = AppBundle(file) {
                if let trouble = bundle.trouble { failed(tr("“\(bundle.name)” can’t be opened."), trouble) } else if let entry = bundle.entry { groups.append((entry, [])) }
                continue
            }
            // What launches an app is not a document.
            if app == nil, file.hasSuffix(".desktop"), let entry = DesktopEntry(contentsOf: file) {
                groups.append((entry, []))
                continue
            }
            guard let found = app ?? apps(for: kind(of: file)).first else {
                failed(tr("There is no app to open “\((file as NSString).lastPathComponent)”."), tr("Choose one with Open With, or install an app for this kind of document."))
                continue
            }
            if let i = groups.firstIndex(where: { $0.app.id == found.id && !$0.files.isEmpty }) { groups[i].files.append(file) } else { groups.append((found, [file])) }
        }
        for (app, files) in groups {
            if app.id == FilesApp.id { FilesApp.open(files); continue }
            // Apps that take one file are started once for each.
            let takesAll = app.command.contains("%F") || app.command.contains("%U") || files.count < 2
            for part in takesAll ? [files] : files.map({ [$0] }) {
                Launcher.open(app, files: part) { if case .failure(let problem) = $0 { failed(tr("“\(app.name)” can’t be opened."), problem.message) } }
            }
        }
    }
}
