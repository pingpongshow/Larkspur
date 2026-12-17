import Foundation
import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// A photo or a film in the library.
struct Photo: Codable, Equatable {
    var path: String, modified = 0.0, size = 0
    /// Seconds since 1970 as a clock showed them where it was taken.
    var taken = 0.0
    /// Whether the file itself says when that was.
    var isSure = false
    var camera = "", north: Double?, east: Double?, duration = 0.0, added = 0.0
    /// When the file says it was taken, if the user corrected that.
    var original: Double?

    var name: String { (path as NSString).lastPathComponent }
    var isFilm: Bool { Self.films.contains(Self.ending(path)) }
    var isScreenshot: Bool { name.hasPrefix("Screenshot") || path.contains("/Screenshots/") }

    static func ending(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    static let pictures = PictureFile.endings.subtracting(["svg", "svgz", "ico", "xpm", "xbm", "icns", "pnm", "pbm", "pgm"])
    static let films = MediaFile.films.subtracting(["ts"])
    static func isOne(_ path: String) -> Bool { let e = ending(path); return pictures.contains(e) || films.contains(e) }
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    /// Reads what a file says about itself.
    static func read(_ path: String, _ s: stat, added: Double) -> Photo? {
        var p = Photo(path: path, modified: modified(s), size: Int(s.st_size), added: added)
        if p.isFilm {
            guard let file = try? MediaFile(path), file.hasPictures else { return nil }
            p.duration = file.duration
            if let t = file.tags["com.apple.quicktime.creationdate"].flatMap(clock(written:)) { (p.taken, p.isSure) = (t, true) }
            else if let text = file.tags["creation_time"], let t = clock(written: text), t > 0 { (p.taken, p.isSure) = (local(t), true) }
            p.camera = [file.tags["com.apple.quicktime.make"], file.tags["com.apple.quicktime.model"]].compactMap { $0 }.joined(separator: " ")
        } else {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
            let d = PictureNotes.details(of: data)
            (p.camera, p.north, p.east) = (d.camera, d.north, d.east)
            if let t = d.taken { (p.taken, p.isSure) = (t, true) }
        }
        if !p.isSure { p.taken = clock(named: p.name) ?? local(min(p.modified, Date().timeIntervalSince1970)) }
        return p
    }
    static func modified(_ s: stat) -> Double { Double(s.st_mtim.tv_sec) + Double(s.st_mtim.tv_nsec) / 1e9 }
    /// What a clock here showed then.
    static func local(_ time: Double) -> Double { (time + Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: time)))).rounded(.down) }

    /// Such as “2026-08-14T17:03:21+0200”: the time as written.
    static func clock(written text: String) -> Double? {
        let n = text.split { !$0.isNumber }.prefix(6).compactMap { Int($0) }
        return n.count >= 5 ? PictureNotes.clock(n[0], n[1], n[2], n[3], n[4], n.count > 5 ? n[5] : 0) : nil
    }
    /// Phones and computers name files by the time, such as “IMG_20260814_170321.jpg” and “Screenshot 2026-08-14 at 17.03.21.png”.
    static func clock(named name: String) -> Double? {
        let all = ((name as NSString).deletingPathExtension).split { !$0.isNumber }.map(String.init)
        for (i, part) in all.enumerated() {
            var digits = part, rest = Array(all[(i + 1)...])
            if part.count == 4, rest.count >= 2, rest[0].count == 2, rest[1].count == 2 { digits = part + rest[0] + rest[1]; rest.removeFirst(2) }
            guard digits.count == 8 || digits.count == 14, let n = Int(digits.prefix(8)), (1990...2100).contains(n / 10000) else { continue }
            let later = digits.count == 14 ? String(digits.suffix(6)) : rest.first.map { $0.count >= 6 ? String($0.prefix(6)) : rest.prefix(3).allSatisfy { $0.count == 2 } && rest.count >= 2 ? (rest.prefix(3).joined() + "00").prefix(6) + "" : "" } ?? ""
            let t = later.count == 6 ? Int(later) ?? 0 : 0
            if let c = PictureNotes.clock(n / 10000, n / 100 % 100, n % 100, t / 10000, t / 100 % 100, t % 100) ?? PictureNotes.clock(n / 10000, n / 100 % 100, n % 100) { return c }
        }
        return nil
    }

    // MARK: Words

    static func format(_ template: String, _ time: Double) -> String {
        if formats[template] == nil {
            let f = DateFormatter()
            (f.locale, f.timeZone) = (locale ?? RegionSettings.store.settings.locale, TimeZone(identifier: "UTC"))
            f.setLocalizedDateFormatFromTemplate(template)
            formats[template] = f
        }
        return formats[template]!.string(from: Date(timeIntervalSince1970: time))
    }
    static var locale: Locale?
    private static var formats: [String: DateFormatter] = [:]
    var day: String { Self.format("EEEEdMMMMyyyy", taken) }
    var time: String { Self.format("jmm", taken) }

    static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    static func words(_ text: String) -> [String] { plain(text).split(whereSeparator: \.isWhitespace).map(String.init) }
    /// What it can be found by.
    func text(albums: [String]) -> String {
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return Self.plain(([name, folder, camera, Self.format("EEEEdMMMMyyyy", taken), isFilm ? tr("video film") : "photo"] + albums).joined(separator: " "))
    }
    static func isBefore(_ a: Photo, _ b: Photo) -> Bool { a.taken != b.taken ? a.taken < b.taken : a.name.localizedStandardCompare(b.name) == .orderedAscending }
}

/// How the library is divided.
enum Grouping: String, Codable, CaseIterable {
    case years, months, days
    struct Part: Equatable { var title: String, range: Range<Int> }
    /// The photos have to be in order of time.
    func parts(_ photos: [Photo]) -> [Part] {
        var out: [Part] = [], start = 0
        func key(_ p: Photo) -> Int { let c = Photo.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: p.taken)); return self == .years ? c.year! : self == .months ? c.year! * 12 + c.month! : (c.year! * 12 + c.month!) * 31 + c.day! }
        let template = switch self { case .years: "yyyy"; case .months: "MMMMyyyy"; case .days: "EEEEdMMMMyyyy" }
        var last: Int?
        for (i, p) in photos.enumerated() {
            let k = key(p)
            if let l = last, l != k { out.append(Part(title: Photo.format(template, photos[start].taken), range: start..<i)); start = i }
            last = k
        }
        if start < photos.count { out.append(Part(title: Photo.format(template, photos[start].taken), range: start..<photos.count)) }
        return out
    }
}

/// “12 photos, 2 videos”
func count(_ photos: [Photo]) -> String {
    let films = photos.lazy.filter(\.isFilm).count, rest = photos.count - films
    let some = tr("\(rest.formatted()) photos", one: "\(rest.formatted()) photo", count: rest), moving = tr("\(films.formatted()) videos", one: "\(films.formatted()) video", count: films)
    return films == 0 ? some : rest == 0 ? moving : some + ", " + moving
}
func clockTime(_ seconds: Double) -> String { let s = Int(seconds.rounded()); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
