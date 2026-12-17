import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What a picture is taken of, or a film.
enum Subject: String, Codable, CaseIterable {
    case screen, window, area, filmScreen, filmArea
    var isFilm: Bool { self == .filmScreen || self == .filmArea }
    var hasArea: Bool { self == .area || self == .filmArea }
    var title: String {
        switch self {
        case .screen: tr("Capture Entire Screen")
        case .window: tr("Capture Selected Window")
        case .area: tr("Capture Selected Area")
        case .filmScreen: tr("Record Entire Screen")
        case .filmArea: tr("Record Selected Area")
        }
    }
}

/// What the user chose last time, in `screenshot.json`.
struct Choices: Codable, Equatable {
    /// Nil for the desktop.
    var folder: String?, toClipboard = false
    /// An app that pictures are handed to at once, as Mail and Preview on the Mac.
    enum App: String, Codable { case mail, preview }
    var opensIn: App?
    /// Seconds to wait first.
    var delay = 0
    var showsThumbnail = true, showsPointer = false, remembersArea = true, recordsSound = false
    var subject = Subject.area
    /// The area and the screen it was on.
    var area: [Double]?, screen: String?

    static let store = SettingsStore<Choices>("screenshot", initial: Choices())

    enum CodingKeys: CodingKey { case folder, toClipboard, opensIn, delay, showsThumbnail, showsPointer, remembersArea, recordsSound, subject, area, screen }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Anything that is missing or damaged is as usual.
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        (folder, area, screen) = (try? c.decode(String.self, forKey: .folder), try? c.decode([Double].self, forKey: .area), try? c.decode(String.self, forKey: .screen))
        read(.toClipboard, &toClipboard); read(.delay, &delay); read(.showsThumbnail, &showsThumbnail); read(.showsPointer, &showsPointer)
        opensIn = try? c.decode(App.self, forKey: .opensIn)
        read(.remembersArea, &remembersArea); read(.recordsSound, &recordsSound); read(.subject, &subject)
        delay = min(max(delay, 0), 60)
        if area?.count != 4 || area?.allSatisfy(\.isFinite) == false { area = nil }
    }

    /// Where files go. A folder that is gone is made again only if it is one of
    /// the usual ones.
    var place: String {
        var isFolder: ObjCBool = false
        if let folder, FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue { return folder }
        return UserFolder.desktop.path ?? UserFolder.pictures.path ?? NSHomeDirectory()
    }
    /// Where pictures for Mail wait until the message is sent; Preview's are kept where the others go.
    var picturePlace: String { opensIn == .mail ? (ProcessInfo.processInfo.environment["XDG_CACHE_HOME"] ?? NSHomeDirectory() + "/.cache") + "/larkspur/screenshots" : place }
}

/// The names and contents of the files.
enum Saving {
    /// Such as “Screenshot 2026-12-13 at 16.52.34.png”. A colon would be a
    /// nuisance in scripts and on other systems.
    static func name(_ what: String, _ date: Date, _ ending: String, number: Int = 1, in zone: TimeZone = .current) -> String {
        let day = DateFormatter(), time = DateFormatter()
        (day.locale, day.timeZone, day.dateFormat) = (Locale(identifier: "en_US_POSIX"), zone, "yyyy-MM-dd")
        (time.locale, time.timeZone, time.dateFormat) = (Locale(identifier: "en_US_POSIX"), zone, "HH.mm.ss")
        let stem = tr("\(what) \(day.string(from: date)) at \(time.string(from: date))")
        return stem + (number > 1 ? " (\(number))" : "") + "." + ending
    }
    /// One that is still free.
    static func path(_ what: String, _ date: Date, _ ending: String, in folder: String) -> String {
        for number in 1... {
            let path = folder + "/" + name(what, date, ending, number: number)
            if access(path, F_OK) != 0 { return path }
        }
        return ""
    }

    /// Says in a PNG file how many of its pixels make a point, so that it opens
    /// at its size on the screen everywhere.
    static func png(_ data: Data, scale: Double) -> Data {
        // The signature and the first chunk, which has the size.
        let head = 8 + 25
        guard scale != 1, data.count > head else { return data }
        let perMeter = UInt32((72 * scale / 0.0254).rounded())
        func number(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }
        let chunk = Data("pHYs".utf8) + number(perMeter) + number(perMeter) + Data([1])
        return data.prefix(head) + number(9) + chunk + number(checksum(chunk)) + data.dropFirst(head)
    }
    static func checksum(_ data: Data) -> UInt32 {
        ~data.reduce(~0) { sum, byte in
            (0..<8).reduce(sum ^ UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
        }
    }
    static func save(_ raster: Raster, scale: Double, to path: String) -> Bool {
        guard let data = raster.png else { return false }
        return (try? png(data, scale: scale).write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }
}

/// How a selected area changes. All in points of its screen.
struct Selection: Equatable {
    enum Part: CaseIterable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, inside }
    static let least = 8.0
    var rect: Rect

    /// What is under the mouse, corners before edges.
    func part(at p: Point, reach: Double = 7) -> Part? {
        let (l, t, r, b) = (rect.x, rect.y, rect.x + rect.width, rect.y + rect.height)
        let (nearLeft, nearRight, nearTop, nearBottom) = (abs(p.x - l) <= reach, abs(p.x - r) <= reach, abs(p.y - t) <= reach, abs(p.y - b) <= reach)
        let (across, down) = (p.x > l - reach && p.x < r + reach, p.y > t - reach && p.y < b + reach)
        guard across, down else { return nil }
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (_, true, _, true): return .bottomRight
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return rect.contains(p) ? .inside : nil
        }
    }
    func handle(_ part: Part) -> Point {
        let (x, y, w, h) = (rect.x, rect.y, rect.width, rect.height)
        return switch part {
        case .topLeft: Point(x, y)
        case .top: Point(x + w / 2, y)
        case .topRight: Point(x + w, y)
        case .right: Point(x + w, y + h / 2)
        case .bottomRight: Point(x + w, y + h)
        case .bottom: Point(x + w / 2, y + h)
        case .bottomLeft: Point(x, y + h)
        case .left: Point(x, y + h / 2)
        case .inside: Point(x + w / 2, y + h / 2)
        }
    }
    /// After a drag of one part by this much.
    func dragged(_ part: Part, by d: Point, within size: Size) -> Selection {
        var (l, t, r, b) = (rect.x, rect.y, rect.x + rect.width, rect.y + rect.height)
        if part == .inside {
            let dx = min(max(d.x, -l), size.width - r), dy = min(max(d.y, -t), size.height - b)
            return Selection(rect: rect.offsetBy(dx, dy))
        }
        if [.topLeft, .left, .bottomLeft].contains(part) { l = min(max(0, l + d.x), r - Self.least) }
        if [.topRight, .right, .bottomRight].contains(part) { r = max(min(size.width, r + d.x), l + Self.least) }
        if [.topLeft, .top, .topRight].contains(part) { t = min(max(0, t + d.y), b - Self.least) }
        if [.bottomLeft, .bottom, .bottomRight].contains(part) { b = max(min(size.height, b + d.y), t + Self.least) }
        return Selection(rect: Rect(l, t, r - l, b - t))
    }
    /// Drawn from one point to another: from its middle, or as a square.
    static func between(_ a: Point, _ b: Point, fromMiddle: Bool, isSquare: Bool, within size: Size) -> Rect {
        var (dx, dy) = (b.x - a.x, b.y - a.y)
        if isSquare {
            let side = max(abs(dx), abs(dy))
            (dx, dy) = (dx < 0 ? -side : side, dy < 0 ? -side : side)
        }
        let start = fromMiddle ? Point(a.x - dx, a.y - dy) : a, end = Point(a.x + dx, a.y + dy)
        let all = Rect(min(start.x, end.x), min(start.y, end.y), abs(end.x - start.x), abs(end.y - start.y))
        return all.intersection(Rect(size: size))
    }
    /// The pixels that an area covers, at least in part.
    static func pixels(_ r: Rect, scale: Double) -> (x: Int, y: Int, width: Int, height: Int) {
        let x = Int((r.x * scale).rounded()), y = Int((r.y * scale).rounded())
        return (x, y, max(1, Int(((r.x + r.width) * scale).rounded()) - x), max(1, Int(((r.y + r.height) * scale).rounded()) - y))
    }
}
