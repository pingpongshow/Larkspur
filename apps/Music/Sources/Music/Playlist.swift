import Foundation

struct Playlist: Codable, Equatable {
    var id: String, name: String, songs: [String]
    /// The folder it is in, if any.
    var folder: String? = nil
}

/// Holds playlists, and other folders, as in Apple Music.
struct PlaylistFolder: Codable, Equatable {
    var id = UUID().uuidString, name: String
    var folder: String? = nil
}

/// Playlists as files, which other programs know too.
enum M3U {
    /// Paths are written from the folder of the list on if they are in it.
    static func write(_ songs: [Song], in folder: String) -> String {
        "#EXTM3U\n" + songs.map { s in
            let name = (s.artist.isEmpty ? "" : s.artist + " - ") + s.title
            let path = s.path.hasPrefix(folder + "/") ? String(s.path.dropFirst(folder.count + 1)) : s.path
            // A name that begins with # would be read as a remark.
            return "#EXTINF:\(Int(s.duration.rounded())),\(name.replacingOccurrences(of: "\n", with: " "))\n" + (path.hasPrefix("#") ? "./" : "") + path + "\n"
        }.joined()
    }
    /// The paths in it. Addresses of the web are left out.
    static func read(_ data: Data, in folder: String) -> [String] {
        var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }.compactMap { line in
            if line.lowercased().hasPrefix("file://") { return URL(string: line)?.path }
            if line.contains("://") { return nil }
            // Windows writes the other stroke. Such a name may exist here too.
            let plain = line.contains("\\") && !FileManager.default.fileExists(atPath: folder + "/" + line) ? line.replacingOccurrences(of: "\\", with: "/") : line
            return ((plain.hasPrefix("/") ? plain : folder + "/" + plain) as NSString).standardizingPath
        }
    }
}
