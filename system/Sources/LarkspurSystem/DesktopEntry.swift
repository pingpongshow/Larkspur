import Foundation
@_spi(Shell) import LarkspurKit

/// What a Linux app says about itself in its .desktop file.
public struct DesktopEntry {
    public var id: String
    public var name: String
    public var comment: String
    public var windowClass: String
    /// How to start it.
    public var command = "", folder = "", needsTerminal = false
    /// The name of its icon, or the path of one.
    public var icon = ""
    /// Its file. Empty for one that was only parsed.
    public var path = ""
    /// Not for people to start.
    public var isHidden = false
    /// Other words for it: what kind of app it is, and what it is for.
    public var keywords: [String] = []
    /// The folder of an app that is one, and where ours want to be in the folder Applications.
    public var bundle = "", place = ""
    /// What kinds of apps it counts itself among.
    public var categories: [String] = []
    /// What else it can be started for, such as a new window.
    public struct Action: Equatable { public var id: String, name: String, command: String }
    public var actions: [Action] = []

    private static var known: [String: DesktopEntry?] = [:]
    private static var byClass: [String: String]?
    private static var seen: (dates: [Date?], at: Double) = ([], 0)

    /// Forgets everything when an app was installed or removed since.
    private static func refresh() {
        let now = EventLoop.now
        guard now - seen.at > 1 else { return }
        let dates = folders.map { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
        if dates != seen.dates { (known, byClass) = ([:], nil) }
        seen = (dates, now)
    }

    /// Reads everything anew the next time.
    static func forget() { (known, byClass, seen) = ([:], nil, ([], 0)) }

    /// Where descriptions are, those that come first count more.
    public static let folders: [String] = {
        let env = ProcessInfo.processInfo.environment
        let home = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        let shared = env["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        // Apps from Flathub, and at last those that are bundles, which so cannot take the place of any other.
        let more = [home + "/flatpak/exports/share", "/var/lib/flatpak/exports/share", LaunchService.folder]
        let all = [home] + shared.split(separator: ":").map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : String($0) }
        return (all.filter { !more.contains($0) } + more).map { $0 + "/applications" }
    }()

    /// Where Flatpak keeps the apps of this user, with links resolved.
    static let stores: [String] = folders.filter { $0.hasSuffix("/flatpak/exports/share/applications") && !$0.hasPrefix("/var/") }.map { URL(fileURLWithPath: String($0.dropLast("/exports/share/applications".count))).resolvingSymlinksInPath().path }

    /// The entry for the identifier that an app gives its windows.
    public static func find(_ id: String) -> DesktopEntry? {
        guard !id.isEmpty, !id.contains("/") else { return nil }
        refresh()
        if let found = known[id] { return found }
        let found = read(id) ?? read(id.lowercased()) ?? classes[id.lowercased()].flatMap(read)
        known[id] = .some(found)
        return found
    }

    /// Entries by the window class they name, for the many X11 apps whose file
    /// is called differently.
    private static var classes: [String: String] {
        if let byClass { return byClass }
        var out: [String: String] = [:]
        for folder in folders.reversed() {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".desktop") {
                let id = String(file.dropLast(8))
                guard let entry = read(id) else { continue }
                if let last = id.split(separator: ".").last { out[last.lowercased()] = out[last.lowercased()] ?? id }
                if !entry.windowClass.isEmpty { out[entry.windowClass.lowercased()] = id }
            }
        }
        byClass = out
        return out
    }

    private static func read(_ id: String) -> DesktopEntry? {
        for folder in folders {
            let path = "\(folder)/\(id).desktop"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            var entry = parse(text, id: id)
            entry?.path = path
            return entry
        }
        return nil
    }

    /// The languages to look for, the best first: de_AT, then de.
    public static let languages: [String] = {
        let env = ProcessInfo.processInfo.environment
        let full = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { env[$0] }.first { !$0.isEmpty } ?? ""
        let plain = String(full.prefix { $0 != "." && $0 != "@" })
        return plain.contains("_") ? [plain, String(plain.prefix { $0 != "_" })] : [plain]
    }()

    public static func parse(_ text: String, id: String, languages: [String] = languages) -> DesktopEntry? {
        var groups: [String: [String: String]] = [:], group = ""
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("["), let end = line.firstIndex(of: "]") { group = String(line[line.index(after: line.startIndex)..<end]); continue }
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            groups[group, default: [:]][line[..<equals].trimmingCharacters(in: .whitespaces)] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        let values = groups["Desktop Entry"] ?? [:]
        func localized(_ key: String, in values: [String: String]) -> String {
            unescaped(languages.lazy.compactMap { values["\(key)[\($0)]"] }.first ?? values[key] ?? "")
        }
        let name = localized("Name", in: values)
        guard !name.isEmpty else { return nil }
        var out = DesktopEntry(id: id, name: name, comment: localized("Comment", in: values), windowClass: values["StartupWMClass"] ?? "")
        out.command = unescaped(values["Exec"] ?? "")
        out.folder = unescaped(values["Path"] ?? "")
        out.needsTerminal = values["Terminal"] == "true"
        out.icon = localized("Icon", in: values)
        out.isHidden = values["NoDisplay"] == "true" || values["Hidden"] == "true" || values["Type"].map { $0 != "Application" } ?? false
        // Some are only for one desktop, such as the settings of GNOME.
        func names(_ key: String) -> [String] { (values[key] ?? "").split(separator: ";").map(String.init) }
        if values["OnlyShowIn"] != nil, !names("OnlyShowIn").contains("Larkspur") || names("NotShowIn").contains("Larkspur") { out.isHidden = true }
        (out.bundle, out.place, out.categories) = (unescaped(values["X-Larkspur-Bundle"] ?? ""), values["X-Larkspur-Folder"] ?? "", names("Categories"))
        out.keywords = ([localized("GenericName", in: values)] + localized("Keywords", in: values).split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }).filter { !$0.isEmpty }
        out.actions = (values["Actions"] ?? "").split(separator: ";").compactMap { action in
            let values = groups["Desktop Action \(action)"] ?? [:], name = localized("Name", in: values)
            return name.isEmpty || values["Exec"] == nil ? nil : Action(id: String(action), name: name, command: unescaped(values["Exec"]!))
        }
        return out
    }

    private static func unescaped(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var out = "", isEscaped = false
        for c in text {
            if isEscaped {
                switch c {
                case "s": out.append(" ")
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "\\": out.append("\\")
                default: out.append("\\"); out.append(c)
                }
                isEscaped = false
            } else if c == "\\" { isEscaped = true } else { out.append(c) }
        }
        return out
    }

    /// Of a file; addresses of other things stay what they are.
    private static func address(_ file: String) -> String { file.hasPrefix("/") ? URL(fileURLWithPath: file).absoluteString : file }

    /// The words of a command, with files in their place. Nil if it is not well
    /// formed.
    public func arguments(_ command: String? = nil, files: [String] = []) -> [String]? {
        var words: [(text: String, isQuoted: Bool)] = [], word = "", open: Character?, wasQuoted = false
        var rest = Substring(command ?? self.command)
        while let c = rest.popFirst() {
            if let quote = open {
                if c == quote { open = nil }
                else if c == "\\", quote == "\"", let next = rest.popFirst() { word.append(next) }
                else { word.append(c) }
            } else if c == "\"" || c == "'" { (open, wasQuoted) = (c, true) } // Only the first is standard, but many use the other.
            else if c == " " || c == "\t" {
                if !word.isEmpty || wasQuoted { words.append((word, wasQuoted)) }
                (word, wasQuoted) = ("", false)
            } else { word.append(c) }
        }
        guard open == nil else { return nil }
        if !word.isEmpty || wasQuoted { words.append((word, wasQuoted)) }
        var out: [String] = []
        for (text, isQuoted) in words {
            if !isQuoted {
                switch text {
                case "%f": out += files.prefix(1); continue
                case "%F": out += files; continue
                case "%u": out += files.prefix(1).map(Self.address); continue
                case "%U": out += files.map(Self.address); continue
                case "%i": out += icon.isEmpty ? [] : ["--icon", icon]; continue
                default: break
                }
            }
            var filled = "", rest = Substring(text)
            while let c = rest.popFirst() {
                guard c == "%", let code = rest.popFirst() else { filled.append(c); continue }
                switch code {
                case "%": filled.append("%")
                case "c": filled += name
                case "k": filled += path
                case "f", "u": filled += files.first ?? ""
                default: break // Codes that no longer mean anything.
                }
            }
            out.append(filled)
        }
        return out.first?.isEmpty == false ? out : nil
    }
}

extension DesktopEntry {
    /// One that is read now, from any thread.
    public init?(contentsOf file: String) {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8), let found = Self.parse(text, id: String((file as NSString).lastPathComponent.dropLast(8))) else { return nil }
        self = found
        path = file
    }
}
