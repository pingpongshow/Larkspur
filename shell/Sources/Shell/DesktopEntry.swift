import Foundation

/// What a Linux app says about itself in its .desktop file.
struct DesktopEntry {
    var id: String
    var name: String
    var comment: String
    var windowClass: String

    private static var known: [String: DesktopEntry?] = [:]
    private static var byClass: [String: String]?

    static let folders: [String] = {
        let env = ProcessInfo.processInfo.environment
        let home = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        let shared = env["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return ([home] + shared.split(separator: ":").map(String.init)).map { $0 + "/applications" }
    }()

    /// The entry for the identifier that an app gives its windows.
    static func find(_ id: String) -> DesktopEntry? {
        guard !id.isEmpty, !id.contains("/") else { return nil }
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
            if let text = try? String(contentsOfFile: "\(folder)/\(id).desktop", encoding: .utf8) { return parse(text, id: id) }
        }
        return nil
    }

    /// The languages to look for, the best first: de_AT, then de.
    static let languages: [String] = {
        let env = ProcessInfo.processInfo.environment
        let full = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { env[$0] }.first { !$0.isEmpty } ?? ""
        let plain = String(full.prefix { $0 != "." && $0 != "@" })
        return plain.contains("_") ? [plain, String(plain.prefix { $0 != "_" })] : [plain]
    }()

    static func parse(_ text: String, id: String, languages: [String] = languages) -> DesktopEntry? {
        var values: [String: String] = [:], isMain = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") { isMain = line.hasPrefix("[Desktop Entry]"); continue }
            guard isMain, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            values[line[..<equals].trimmingCharacters(in: .whitespaces)] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        func localized(_ key: String) -> String { languages.lazy.compactMap { values["\(key)[\($0)]"] }.first ?? values[key] ?? "" }
        let name = localized("Name")
        return name.isEmpty ? nil : DesktopEntry(id: id, name: name, comment: localized("Comment"), windowClass: values["StartupWMClass"] ?? "")
    }
}
