import Foundation

/// The keyboard layouts there are, with the names that X11 and Wayland share.
public struct KeyboardLayout: Hashable {
    /// Such as `us` or `de(nodeadkeys)`.
    public let id: String
    public let title: String
    public var country: String { String(id.prefix { $0 != "(" }) }
    /// For the menu bar.
    public var short: String { country.uppercased() }

    public static let all: [KeyboardLayout] = {
        let text = ["/usr/share/X11/xkb/rules/evdev.lst", "/usr/share/xkeyboard-config-2/rules/evdev.lst"].lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first
        return read(text ?? "! layout\n us English (US)")
    }()
    public static func find(_ id: String) -> KeyboardLayout { all.first { $0.id == id } ?? KeyboardLayout(id: id, title: id) }

    /// Lines such as `  de  German`, and `  nodeadkeys  de: German (no dead keys)`.
    static func read(_ text: String) -> [KeyboardLayout] {
        var out: [KeyboardLayout] = [], section = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("!") { section = line.dropFirst().trimmingCharacters(in: .whitespaces); continue }
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]), title = parts[1].trimmingCharacters(in: .whitespaces)
            switch section {
            // That one is for people who wrote their own.
            case "layout" where name != "custom": out.append(KeyboardLayout(id: name, title: title))
            case "variant":
                guard let colon = title.firstIndex(of: ":") else { continue }
                out.append(KeyboardLayout(id: "\(title[..<colon])(\(name))", title: title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
            default: break
            }
        }
        return out.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

public enum KeyboardLayouts {
    /// Those that the computer was set up with, as the window server finds them.
    public static let usual: [String] = {
        let environment = ProcessInfo.processInfo.environment
        var values: [String: String] = [:]
        for line in ((try? String(contentsOfFile: "/etc/default/keyboard", encoding: .utf8)) ?? "").split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { values[parts[0]] = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
        }
        func all(_ key: String, _ variable: String) -> [String] { (environment[variable] ?? values[key] ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        let layouts = all("XKBLAYOUT", "XKB_DEFAULT_LAYOUT"), variants = all("XKBVARIANT", "XKB_DEFAULT_VARIANT")
        let out = layouts.enumerated().compactMap { i, layout in
            layout.isEmpty ? nil : variants.indices.contains(i) && !variants[i].isEmpty ? "\(layout)(\(variants[i]))" : layout
        }
        return out.isEmpty ? ["us"] : Array(out.prefix(4))
    }()
}
