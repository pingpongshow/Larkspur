import Foundation

/// What kinds of files there are, from the database that Linux desktops share,
/// and the names of the icons for them.
final class FileKinds: @unchecked Sendable { // Read once, then never changed.
    static let shared = FileKinds()
    private var endings: [String: String] = [:], names: [String: String] = [:], generic: [String: String] = [:]

    init(roots: [String] = ["/usr/share/mime", "/usr/local/share/mime", NSHomeDirectory() + "/.local/share/mime"]) {
        var weights: [String: Int] = [:]
        func lines(_ path: String) -> [Substring] {
            ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").filter { !$0.hasPrefix("#") }
        }
        for root in roots {
            for line in lines(root + "/globs2") {
                // Weight, kind, pattern, and sometimes flags.
                let parts = line.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 3, let weight = Int(parts[0]), weight >= weights[parts[2]] ?? 0 else { continue }
                let pattern = parts[2].lowercased()
                if pattern.hasPrefix("*."), !pattern.dropFirst().contains(where: "*?[".contains) { endings[String(pattern.dropFirst(2))] = parts[1] }
                else if !pattern.contains(where: "*?[".contains) { names[pattern] = parts[1] }
                else { continue }
                weights[parts[2]] = weight
            }
            for line in lines(root + "/generic-icons") {
                let parts = line.split(separator: ":").map(String.init)
                if parts.count == 2 { generic[parts[0]] = parts[1] }
            }
        }
    }

    /// Such as `image/png`; nil if the name tells nothing.
    func kind(ofFileNamed name: String) -> String? {
        let name = name.lowercased()
        if let kind = names[name] { return kind }
        // The longest ending counts, as in `.tar.gz`.
        var rest = name[...]
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if let kind = endings[String(rest)] { return kind }
        }
        return nil
    }

    /// Names of icons, the most fitting first.
    func icons(forFileNamed name: String) -> [String] {
        guard let kind = kind(ofFileNamed: name) else { return ["unknown"] }
        var out = [kind.replacingOccurrences(of: "/", with: "-")]
        if let more = generic[kind] { out.append(more) }
        let family = kind.prefix { $0 != "/" }
        return out + ["\(family)-x-generic", "unknown"]
    }

    /// For folders with a purpose of their own.
    static func icons(forFolder path: String) -> [String] {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        if path == NSHomeDirectory() { return ["user-home", "folder"] }
        let places: [(FileManager.SearchPathDirectory, String)] = [
            (.desktopDirectory, "user-desktop"), (.documentDirectory, "folder-documents"), (.downloadsDirectory, "folder-download"), (.musicDirectory, "folder-music"),
            (.picturesDirectory, "folder-pictures"), (.moviesDirectory, "folder-videos"), (.sharedPublicDirectory, "folder-publicshare")]
        for (place, icon) in places where FileManager.default.urls(for: place, in: .userDomainMask).first?.standardizedFileURL.path == path { return [icon, "folder"] }
        return ["folder"]
    }
}
