import Foundation
import LarkspurSystem

struct PreviewSettings: Codable, Equatable {
    var recent: [String] = []
    var sidebarWidth = 168.0, arrangement = Desk.Arrangement.scrolling
    /// The colour of the last mark on text, and of what was drawn last.
    var highlight = "ffd54a", ink = "ff3b30", width = 4.0
    /// Inside shapes, none if empty; the size of text in points, or 0 to follow the width.
    var fill = "", textSize = 0.0
    var signatures: [Signature] = []
    /// Settings › General: behind the pages, and which files share a window.
    var background = Background.automatic, eachInItsOwnWindow = false
    enum Background: String, Codable, CaseIterable { case automatic, white, lightGrey, darkGrey, black }
    /// Settings › Images: what 100 % means, a pixel of the screen or the size on paper.
    var picturesAtPrintSize = false
    /// Settings › PDF: how large a document is when it opens.
    var pdfAtActualSize = false
    /// Where one was in documents read last, the newest last.
    var places: [Place] = []
    struct Place: Codable, Equatable { var path: String, page: Int }
    /// Pages one wants to find again, in any document.
    var bookmarks: [Bookmark] = []
    struct Bookmark: Codable, Equatable { var path: String, page: Int, title: String, date: Date }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.recent, &recent); get(.sidebarWidth, &sidebarWidth); get(.arrangement, &arrangement); get(.highlight, &highlight); get(.ink, &ink); get(.width, &width); get(.places, &places); get(.bookmarks, &bookmarks)
        get(.fill, &fill); get(.textSize, &textSize); get(.signatures, &signatures)
        get(.background, &background); get(.eachInItsOwnWindow, &eachInItsOwnWindow); get(.picturesAtPrintSize, &picturesAtPrintSize); get(.pdfAtActualSize, &pdfAtActualSize)
        sidebarWidth = max(120, min(400, sidebarWidth))
        width = max(1, min(40, width))
    }
    static let store = SettingsStore("preview", initial: PreviewSettings())
    static var now: PreviewSettings { store.settings }
    static func change(_ edit: (inout PreviewSettings) -> Void) { store.change(edit) }
    static func opened(_ path: String) { change { $0.recent = Array(([path] + $0.recent.filter { $0 != path }).prefix(15)) } }
    static func left(_ path: String, at page: Int) { change { $0.places = Array(($0.places.filter { $0.path != path } + (page > 0 ? [Place(path: path, page: page)] : [])).suffix(100)) } }
    static func page(of path: String) -> Int { now.places.last { $0.path == path }?.page ?? 0 }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
