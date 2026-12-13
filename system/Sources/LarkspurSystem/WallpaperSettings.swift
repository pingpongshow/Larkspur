import Foundation

/// What is behind all windows. The window server reads this.
public struct WallpaperSettings: Codable, Equatable {
    public enum Placement: String, Codable, CaseIterable {
        case fill, fit, center
        public var title: String {
            switch self {
            case .fill: "Fill Screen"
            case .fit: "Fit to Screen"
            case .center: "Center"
            }
        }
    }
    /// The name of one of ours, the path of another, or nothing for a plain colour.
    public var picture = "Larkspur"
    public var placement = Placement.fill
    public var color = "#2b3a67"
    /// Those the user added, the latest first.
    public var photos: [String] = []

    public static let store = SettingsStore<WallpaperSettings>("wallpaper", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.picture, &picture); read(.placement, &placement); read(.color, &color); read(.photos, &photos)
    }

    public static let colors: [(name: String, hex: String)] = [
        ("Midnight", "#2b3a67"), ("Violet", "#5b4bb8"), ("Plum", "#7a3b6b"), ("Coral", "#d9705e"), ("Amber", "#d69a3c"),
        ("Moss", "#5d7f5a"), ("Teal", "#2f7f86"), ("Sky", "#6ba3d6"), ("Silver", "#a9aeb8"), ("Graphite", "#3a3d45"),
    ]

    /// Ours, with their files, Larkspur first.
    public static func ours(isDark: Bool) -> [(name: String, file: String)] {
        let folders = DesktopEntry.folders.map { $0.replacingOccurrences(of: "/applications", with: "/backgrounds/larkspur") }
        var found: [String: String] = [:]
        for folder in folders.reversed() {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".jpg") && !file.hasSuffix("-dark.jpg") {
                let name = String(file.dropLast(4)), dark = "\(folder)/\(name)-dark.jpg"
                found[name] = isDark && FileManager.default.fileExists(atPath: dark) ? dark : "\(folder)/\(file)"
            }
        }
        return found.sorted { ($0.key != "Larkspur" ? 1 : 0, $0.key) < ($1.key != "Larkspur" ? 1 : 0, $1.key) }.map { ($0.key, $0.value) }
    }

    public mutating func add(photos new: [String]) {
        let new = new.filter { Thumbnail.endings.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        guard let first = new.first else { return }
        photos = Array((new + photos.filter { !new.contains($0) }).prefix(60))
        picture = first
    }
}
