import Foundation
import LarkspurKit

/// What is behind all windows. The window server reads this.
public struct WallpaperSettings: Codable, Equatable {
    public enum Placement: String, Codable, CaseIterable {
        case fill, fit, center
        public var title: String {
            switch self {
            case .fill: tr("Fill Screen")
            case .fit: tr("Fit to Screen")
            case .center: tr("Center")
            }
        }
    }
    /// The name of one of ours, the path of another, or nothing for a plain colour.
    public var picture = "Larkspur"
    public var placement = Placement.fill
    public var color = "#2b3a67"
    /// Those the user added, the latest first.
    public var photos: [String] = []
    /// One that moves rests while the computer runs on its battery.
    public var pausesOnBattery = true

    public static let store = SettingsStore<WallpaperSettings>("wallpaper", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.picture, &picture); read(.placement, &placement); read(.color, &color); read(.photos, &photos)
        read(.pausesOnBattery, &pausesOnBattery)
    }

    public static let colors: [(name: String, hex: String)] = [
        (tr("Midnight"), "#2b3a67"), (tr("Violet"), "#5b4bb8"), (tr("Plum"), "#7a3b6b"), (tr("Coral"), "#d9705e"), (tr("Amber"), "#d69a3c"),
        (tr("Moss"), "#5d7f5a"), (tr("Teal"), "#2f7f86"), (tr("Sky"), "#6ba3d6"), (tr("Silver"), "#a9aeb8"), (tr("Graphite"), "#3a3d45"),
    ]

    /// What moves. The window server knows the same endings.
    public static let films: Set = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "ogv", "gif"]
    public static func isFilm(_ path: String) -> Bool { films.contains((path as NSString).pathExtension.lowercased()) }
    public static var endings: Set<String> { Thumbnail.endings.union(films.filter(Thumbnail.canDraw)) }

    /// Ours, with their still pictures, Larkspur first.
    public static func ours(isDark: Bool) -> [(name: String, file: String, isMoving: Bool)] {
        let folders = DesktopEntry.folders.map { $0.replacingOccurrences(of: "/applications", with: "/backgrounds/larkspur") }
        var found: [String: String] = [:], moving: Set<String> = []
        for folder in folders.reversed() {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".jpg") && !file.hasSuffix("-dark.jpg") {
                let name = String(file.dropLast(4)), dark = "\(folder)/\(name)-dark.jpg"
                if FileManager.default.fileExists(atPath: "\(folder)/\(name).mp4") { moving.insert(name) }
                found[name] = isDark && FileManager.default.fileExists(atPath: dark) ? dark : "\(folder)/\(file)"
            }
        }
        return found.sorted { ($0.key != "Larkspur" ? 1 : 0, $0.key) < ($1.key != "Larkspur" ? 1 : 0, $1.key) }.map { ($0.key, $0.value, moving.contains($0.key)) }
    }

    public mutating func add(photos new: [String]) {
        let new = new.filter { Self.endings.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        guard let first = new.first else { return }
        photos = Array((new + photos.filter { !new.contains($0) }).prefix(60))
        picture = first
    }
}
