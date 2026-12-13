import Foundation
import FoundationXML

/// Files that apps opened lately, from the list that they all keep.
public enum Recents {
    public static let file = (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/recently-used.xbel"

    /// The latest first.
    public static func read() -> [FileEntry] {
        guard let data = FileManager.default.contents(atPath: file) else { return [] }
        final class Reader: NSObject, XMLParserDelegate {
            var found: [(path: String, time: String)] = []
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                guard name == "bookmark", let address = attributes["href"], let url = URL(string: address), url.isFileURL else { return }
                found.append((url.path, attributes["visited"] ?? attributes["modified"] ?? ""))
            }
        }
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        var seen: Set<String> = []
        // The times sort as text.
        return reader.found.sorted { $0.time > $1.time }.filter { seen.insert($0.path).inserted }.prefix(200).compactMap { FileEntry($0.path) }.filter { !$0.isFolder }
    }

    /// Forgets all of them, for every app.
    public static func clear() {
        let empty = """
            <?xml version="1.0" encoding="UTF-8"?>
            <xbel version="1.0" xmlns:bookmark="http://www.freedesktop.org/standards/desktop-bookmarks" xmlns:mime="http://www.freedesktop.org/standards/shared-mime-info"></xbel>

            """
        guard FileManager.default.fileExists(atPath: file) else { return }
        try? empty.write(toFile: file, atomically: true, encoding: .utf8)
    }
}
