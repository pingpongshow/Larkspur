import Foundation

/// Finds the files of icons by name, as the Linux desktops lay them out.
public final class IconTheme {
    public static let shared = IconTheme()

    public struct Folder: Equatable {
        public var path: String, size: Int, isScalable: Bool
        public init(path: String, size: Int, isScalable: Bool) { (self.path, self.size, self.isScalable) = (path, size, isScalable) }
    }
    private let roots: [String]
    private var folders: [String: [Folder]] = [:]
    /// By name.
    private var own: [String: String]?
    private static let endings = ["svg", "png", "webp"]
    /// The first has what apps install; the others fill gaps.
    private static let themes = ["hicolor", "Adwaita", "breeze", "gnome", "Papirus", "oxygen"]

    public init(roots: [String]? = nil) {
        self.roots = roots ?? [NSHomeDirectory() + "/.icons"] + DesktopEntry.folders.map { String($0.dropLast("applications".count)) + "icons" }
    }

    /// The file of the first of these that is among our own icons.
    public func findOwn(_ names: [String]) -> String? {
        if own == nil {
            var found: [String: String] = [:]
            for root in roots.reversed() {
                for context in (try? FileManager.default.contentsOfDirectory(atPath: root + "/Larkspur/scalable")) ?? [] {
                    let folder = "\(root)/Larkspur/scalable/\(context)"
                    for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".svg") {
                        found[String(file.dropLast(4))] = "\(folder)/\(file)"
                    }
                }
            }
            own = found
        }
        return names.lazy.compactMap { self.own?[$0] }.first
    }

    /// The best file for an icon that is shown `pixels` wide.
    public func find(_ name: String, pixels: Int) -> String? {
        if name.hasPrefix("/") { return FileManager.default.fileExists(atPath: name) ? name : nil }
        guard !name.isEmpty, !name.contains("/") else { return nil }
        // Some name the file, against the rules.
        let name = Self.endings.contains { name.hasSuffix("." + $0) } ? String(name[..<name.lastIndex(of: ".")!]) : name
        for theme in Self.themes {
            let found = files(name, in: theme)
            if let best = Self.best(found, pixels: pixels) { return best }
        }
        for folder in ["/usr/local/share/pixmaps", "/usr/share/pixmaps"] {
            for ending in Self.endings where FileManager.default.fileExists(atPath: "\(folder)/\(name).\(ending)") { return "\(folder)/\(name).\(ending)" }
        }
        return nil
    }

    /// A drawing for any size, or else the smallest picture that is large
    /// enough, or else the largest.
    public static func best(_ found: [(file: String, folder: Folder)], pixels: Int) -> String? {
        if let drawing = found.first(where: { $0.file.hasSuffix(".svg") && ($0.folder.isScalable || $0.folder.size >= 48) }) { return drawing.file }
        let pictures = found.filter { !$0.file.hasSuffix(".svg") }
        return pictures.filter { $0.folder.size >= pixels }.min { $0.folder.size < $1.folder.size }?.file
            ?? pictures.max { $0.folder.size < $1.folder.size }?.file ?? found.first?.file
    }

    private func files(_ name: String, in theme: String) -> [(file: String, folder: Folder)] {
        let list = folders[theme] ?? {
            let new = roots.flatMap { Self.read("\($0)/\(theme)") }
            folders[theme] = new
            return new
        }()
        return list.flatMap { folder in
            Self.endings.compactMap { ending in
                let file = "\(folder.path)/\(name).\(ending)"
                return access(file, R_OK) == 0 ? (file, folder) : nil
            }
        }
    }
    /// Looks at the folders again, after an app was installed.
    public func forget() { (folders, own) = ([:], nil) }

    /// The folders of a theme that hold icons of apps, from its index. Themes in
    /// other places add to the same one and need no index of their own.
    private static func read(_ theme: String) -> [Folder] {
        guard let sizes = try? FileManager.default.contentsOfDirectory(atPath: theme) else { return [] }
        return sizes.flatMap { entry -> [Folder] in
            if entry == "symbolic" { return [] }
            if entry == "apps" {
                // Some put the size below the kind.
                return ((try? FileManager.default.contentsOfDirectory(atPath: "\(theme)/apps")) ?? []).compactMap { size in
                    folder("\(theme)/apps/\(size)", size)
                }
            }
            return folder("\(theme)/\(entry)/apps", entry).map { [$0] } ?? []
        }
    }
    private static func folder(_ path: String, _ name: String) -> Folder? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        if name.hasPrefix("scalable") { return Folder(path: path, size: 512, isScalable: true) }
        let parts = name.split(separator: "@")
        guard let size = parts.first?.split(separator: "x").first.flatMap({ Int($0) }) else { return nil }
        let factor = parts.count > 1 ? Int(parts[1].filter(\.isNumber)) ?? 1 : 1
        return Folder(path: path, size: size * factor, isScalable: false)
    }
}
