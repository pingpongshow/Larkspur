import Foundation
import LarkspurKit

/// What kinds of files there are, from the database that Linux desktops share,
/// and the names of the icons for them.
public final class FileKinds: @unchecked Sendable { // Read once, then never changed.
    /// Anew when an app brought kinds of its own.
    public static var shared: FileKinds {
        lock.withLock {
            let time = DispatchTime.now().uptimeNanoseconds
            if time > checked {
                checked = time + 2_000_000_000
                var info = stat()
                let date = stat(LaunchService.folder + "/mime/globs2", &info) == 0 ? info.st_mtim.tv_sec * 1000 + info.st_mtim.tv_nsec / 1_000_000 : 0
                if date != ownDate || latest == nil { (ownDate, latest) = (date, FileKinds()) }
            }
            return latest!
        }
    }
    nonisolated(unsafe) private static var latest: FileKinds?, ownDate = 0, checked: UInt64 = 0
    /// What the system and the user have.
    public static let usual = ["/usr/share/mime", "/usr/local/share/mime", NSHomeDirectory() + "/.local/share/mime"]
    private var endings: [String: String] = [:], names: [String: String] = [:], generic: [String: String] = [:]

    private let roots: [String]

    public init(roots: [String] = [LaunchService.folder + "/mime"] + usual) {
        self.roots = roots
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
    public func kind(ofFileNamed name: String) -> String? {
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

    private static let lock = NSLock()
    nonisolated(unsafe) private static var descriptions: [String: String] = [:]
    /// What such a file is, in the user's language.
    public func description(ofFileNamed name: String) -> String {
        guard let kind = kind(ofFileNamed: name) else {
            let ending = (name as NSString).pathExtension
            return ending.isEmpty || ending.count > 8 ? tr("Document") : tr("\(ending.uppercased()) file")
        }
        if let known = Self.lock.withLock({ Self.descriptions[kind] }) { return known }
        var text: String?
        for root in roots.reversed() {
            guard let xml = try? String(contentsOfFile: "\(root)/\(kind).xml", encoding: .utf8) else { continue }
            func comment(_ language: String?) -> String? {
                let start = language.map { "<comment xml:lang=\"\($0)\">" } ?? "<comment>"
                guard let from = xml.range(of: start), let to = xml.range(of: "</comment>", range: from.upperBound..<xml.endIndex) else { return nil }
                return String(xml[from.upperBound..<to.lowerBound])
            }
            text = DesktopEntry.languages.lazy.compactMap { comment($0) }.first ?? comment(nil)
            if text != nil { break }
        }
        var out = text.map { $0.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&") } ?? kind
        out = out.prefix(1).uppercased() + out.dropFirst()
        Self.lock.withLock { Self.descriptions[kind] = out }
        return out
    }

    /// Names of icons, the most fitting first.
    public func icons(forFileNamed name: String) -> [String] {
        guard let kind = kind(ofFileNamed: name) else { return ["unknown"] }
        var out = [kind.replacingOccurrences(of: "/", with: "-")]
        if let more = generic[kind] { out.append(more) }
        let family = kind.prefix { $0 != "/" }
        return out + ["\(family)-x-generic", "unknown"]
    }

    /// For folders with a purpose of their own.
    public static func icons(forFolder path: String) -> [String] {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        if path == NSHomeDirectory() { return ["user-home", "folder"] }
        if path == AppsFolder.path || path == AppsFolder.own { return ["folder-applications", "folder"] }
        if path == AppsFolder.utilities { return ["folder-utilities", "folder"] }
        if let own = UserFolder.allCases.first(where: { $0.path == path }) { return [own.icon, "folder"] }
        return ["folder"]
    }
}
