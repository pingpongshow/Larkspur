import Foundation

/// The user's own folders, wherever they chose to have them, from the list that
/// all Linux desktops keep (`user-dirs.dirs`).
public enum UserFolder: String, CaseIterable, Sendable {
    case desktop = "DESKTOP", documents = "DOCUMENTS", downloads = "DOWNLOAD", pictures = "PICTURES", music = "MUSIC", videos = "VIDEOS", shared = "PUBLICSHARE"

    /// Nil if the user has no such folder.
    public var path: String? { Self.known[self] }
    private static let known: [UserFolder: String] = {
        let home = NSHomeDirectory()
        let config = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        return read((try? String(contentsOfFile: config + "/user-dirs.dirs", encoding: .utf8)) ?? "", home: home)
    }()

    static func read(_ text: String, home: String) -> [UserFolder: String] {
        // The usual names until something else is said.
        var out: [UserFolder: String] = [.desktop: "Desktop", .documents: "Documents", .downloads: "Downloads", .pictures: "Pictures", .music: "Music", .videos: "Videos", .shared: "Public"]
            .mapValues { home + "/" + $0 }
        for line in text.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].hasPrefix("XDG_"), parts[0].hasSuffix("_DIR"), let folder = UserFolder(rawValue: String(parts[0].dropFirst(4).dropLast(4))) else { continue }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).replacingOccurrences(of: "$HOME", with: home)
            let path = value.count > 1 && value.hasSuffix("/") ? String(value.dropLast()) : value
            // One that is the home folder itself is one that is not wanted.
            out[folder] = path.hasPrefix("/") && path != home ? path : nil
        }
        return out
    }
    var icon: String {
        switch self {
        case .desktop: "user-desktop"
        case .documents: "folder-documents"
        case .downloads: "folder-download"
        case .pictures: "folder-pictures"
        case .music: "folder-music"
        case .videos: "folder-videos"
        case .shared: "folder-publicshare"
        }
    }
}
