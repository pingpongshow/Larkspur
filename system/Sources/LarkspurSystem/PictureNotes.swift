import Foundation
import LarkspurKit

/// What is in a picture's file beside the picture: when and with which camera it
/// was taken, and which side is up. Saving must not lose that.
public enum PictureNotes {
    // MARK: JPEG

    private static let exif = Array("Exif\0\0".utf8)
    /// The pieces of a JPEG file before the picture itself: their kind, and where they are.
    private static func pieces(_ d: [UInt8]) -> [(kind: UInt8, range: Range<Int>)] {
        guard d.count > 4, d[0] == 0xff, d[1] == 0xd8 else { return [] }
        var out: [(UInt8, Range<Int>)] = [], at = 2
        while at + 4 <= d.count, d[at] == 0xff {
            let kind = d[at + 1]
            if kind == 0xff { at += 1; continue }
            if kind == 0xda || kind == 0xd9 { break }
            let end = at + 2 + Int(d[at + 2]) << 8 + Int(d[at + 3])
            guard end <= d.count, end >= at + 4 else { break }
            out.append((kind, at..<end))
            at = end
        }
        return out
    }
    private static func notes(_ d: [UInt8]) -> Range<Int>? { pieces(d).first { $0.kind == 0xe1 && $0.range.count > 18 && Array(d[$0.range.lowerBound + 4..<$0.range.lowerBound + 10]) == exif }?.range }

    /// How the picture in a JPEG file is to be turned to be seen upright.
    public static func orientation(of jpeg: Data) -> Orientation {
        let d = [UInt8](jpeg.prefix(1 << 18))
        guard let range = notes(d), let table = Table(Array(d[(range.lowerBound + 10)..<range.upperBound])), let entry = table.entry(0x112) else { return .upright }
        return Orientation(code: table.short(entry + 8)) ?? .upright
    }
    /// The same file, to be seen another way. The picture itself stays as it
    /// is, so nothing gets lost.
    public static func turning(_ jpeg: Data, to orientation: Orientation) -> Data? {
        var d = [UInt8](jpeg)
        guard d.count > 4, d[0] == 0xff, d[1] == 0xd8 else { return nil }
        guard let range = notes(d) else {
            // After the piece that has to be the first.
            let at = pieces(d).first.flatMap { $0.kind == 0xe0 ? $0.range.upperBound : nil } ?? 2
            d.insert(contentsOf: piece(Table.new(orientation).bytes), at: at)
            return Data(d)
        }
        guard var table = Table(Array(d[(range.lowerBound + 10)..<range.upperBound])) else { return nil }
        table.set(orientation)
        guard table.bytes.count < 65_000 else { return nil }
        d.replaceSubrange(range, with: piece(table.bytes))
        return Data(d)
    }
    /// Takes over the notes of a file into another one whose picture was made
    /// from it and is upright now.
    public static func copying(from old: Data, into new: Data) -> Data {
        let from = [UInt8](old.prefix(1 << 20))
        var d = [UInt8](new)
        guard let range = notes(from), var table = Table(Array(from[(range.lowerBound + 10)..<range.upperBound])), d.count > 4, d[1] == 0xd8 else { return new }
        table.set(.upright)
        table.dropSmallPicture()
        guard table.bytes.count < 65_000 else { return new }
        let at = pieces(d).first.flatMap { $0.kind == 0xe0 ? $0.range.upperBound : nil } ?? 2
        d.insert(contentsOf: piece(table.bytes), at: at)
        return Data(d)
    }
    /// The notes of a camera in any kind of picture.
    private static func table(in file: Data) -> Table? {
        let head = [UInt8](file.prefix(1 << 18))
        if let range = notes(head) { return Table(Array(head[(range.lowerBound + 10)..<range.upperBound])) }
        guard !(head.count > 2 && head[0] == 0xff && head[1] == 0xd8) else { return nil }
        // The others have them in a box of their own, which can be anywhere.
        func found(_ mark: [UInt8], in area: Range<Data.Index>, skipping: Int) -> Table? {
            var from = area.lowerBound
            for _ in 0..<8 {
                guard let at = file.range(of: Data(mark), in: from..<area.upperBound) else { return nil }
                for start in [at.lowerBound + skipping, at.lowerBound + skipping + 4, at.lowerBound + skipping + 10] where start + 14 < file.endIndex {
                    if let t = Table([UInt8](file[start..<min(file.endIndex, start + 1 << 18)])), t.entry(0x8769) != nil || t.entry(0x10f) != nil || t.entry(0x132) != nil { return t }
                }
                from = at.upperBound
            }
            return nil
        }
        let all = file.startIndex..<file.endIndex
        if head.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return found(Array("eXIf".utf8), in: all, skipping: 4) }
        if head.starts(with: Array("RIFF".utf8)) { return found(Array("EXIF".utf8), in: all, skipping: 8) }
        if head.starts(with: [0x49, 0x49, 42, 0]) || head.starts(with: [0x4d, 0x4d, 0, 42]) { return Table([UInt8](file.prefix(1 << 22))) }
        guard head.count > 12, Array(head[4..<8]) == Array("ftyp".utf8) else { return nil }
        return found(exif, in: all, skipping: 6) ?? found([0x49, 0x49, 42, 0], in: all, skipping: 0) ?? found([0x4d, 0x4d, 0, 42], in: all, skipping: 0)
    }
    /// What can be sorted and searched by.
    public struct Details: Equatable, Sendable {
        /// Seconds since 1970 as the clock of the camera showed it, whatever the time zone.
        public var taken: Double?, camera = "", north: Double?, east: Double?
        public init() {}
    }
    public static func details(of file: Data) -> Details {
        var out = Details()
        guard let table = table(in: file) else { return out }
        out.camera = camera(table)
        let more = table.entry(0x8769).map { table.long($0 + 8) }
        let text = more.flatMap { table.text(0x9003, in: $0) ?? table.text(0x9004, in: $0) } ?? table.text(0x132)
        if let n = text.map({ $0.split { !$0.isNumber }.compactMap { Int($0) } }), n.count >= 5 { out.taken = clock(n[0], n[1], n[2], n[3], n[4], n.count > 5 ? n[5] : 0) }
        if let place = table.entry(0x8825).map({ table.long($0 + 8) }), let n = table.angle(2, in: place), let e = table.angle(4, in: place), n <= 90, e <= 180, n != 0 || e != 0 {
            out.north = table.text(1, in: place) == "S" ? -n : n
            out.east = table.text(3, in: place) == "W" ? -e : e
        }
        return out
    }
    /// Seconds since 1970 of a time on a clock, if there is such a time.
    public static func clock(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Double? {
        guard (1826...2200).contains(year), (1...12).contains(month), (1...31).contains(day), (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }
        var t = tm()
        (t.tm_year, t.tm_mon, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec) = (Int32(year - 1900), Int32(month - 1), Int32(day), Int32(hour), Int32(minute), Int32(second))
        let seconds = timegm(&t)
        return t.tm_mday == Int32(day) ? Double(seconds) : nil
    }
    private static func camera(_ table: Table) -> String {
        let maker = table.text(0x10f) ?? "", model = table.text(0x110) ?? ""
        return model.lowercased().hasPrefix(maker.lowercased().prefix(4)) && !model.isEmpty ? model : [maker, model].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// What the camera wrote about a photo, for people.
    public static func facts(of jpeg: Data) -> [(name: String, value: String)] {
        guard let table = table(in: jpeg) else { return [] }
        var out: [(String, String)] = []
        let name = camera(table)
        if !name.isEmpty { out.append((tr("Camera"), name)) }
        let more = table.entry(0x8769).map { table.long($0 + 8) }
        if let more {
            // Such as “2026:08:14 17:03:21”, in the time of where it was taken.
            if let text = table.text(0x9003, in: more) {
                let n = text.split { !$0.isNumber }.compactMap { Int($0) }
                if n.count >= 5, (1...12).contains(n[1]), (1...31).contains(n[2]), let date = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: TimeZone(identifier: "UTC"), year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4])) {
                    let format = DateFormatter()
                    (format.locale, format.timeZone, format.dateStyle, format.timeStyle) = (RegionSettings.store.settings.locale, TimeZone(identifier: "UTC"), .medium, .short)
                    out.append((tr("Taken"), format.string(from: date)))
                }
            }
            if let lens = table.text(0xa434, in: more), !lens.isEmpty { out.append((tr("Lens"), lens)) }
            func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
            var how: [String] = []
            if let time = table.ratio(0x829a, in: more), time > 0 { how.append(time < 0.3 ? "1/\(Int((1 / time).rounded())) s" : number(time) + " s") }
            if let stop = table.ratio(0x829d, in: more), stop > 0 { how.append("ƒ/" + number(stop)) }
            if let speed = table.entry(0x8827, in: more), table.short(speed + 8) > 0 { how.append("ISO \(table.short(speed + 8))") }
            if let length = table.ratio(0x920a, in: more), length > 0 { how.append(number(length) + " mm") }
            if !how.isEmpty { out.append((tr("Exposure"), how.joined(separator: ", "))) }
        }
        if let place = table.entry(0x8825).map({ table.long($0 + 8) }), let north = table.angle(2, in: place), let east = table.angle(4, in: place) {
            func text(_ value: Double, _ letters: String) -> String { value.formatted(.number.precision(.fractionLength(4))) + "° " + letters }
            out.append((tr("Place"), text(north, table.text(1, in: place) ?? "N") + ", " + text(east, table.text(3, in: place) ?? "E")))
        }
        return out
    }
    private static func piece(_ table: [UInt8]) -> [UInt8] {
        let length = table.count + 8
        return [0xff, 0xe1, UInt8(length >> 8), UInt8(length & 255)] + exif + table
    }

    /// The table of notes, in the order of bytes that its camera liked.
    private struct Table {
        var bytes: [UInt8]
        private let isLittle: Bool
        init?(_ bytes: [UInt8]) {
            guard bytes.count > 14, bytes[0] == bytes[1], bytes[0] == 0x49 || bytes[0] == 0x4d else { return nil }
            (self.bytes, isLittle) = (bytes, bytes[0] == 0x49)
            guard first + 2 <= bytes.count, first + 2 + count * 12 + 4 <= bytes.count else { return nil }
        }
        static func new(_ o: Orientation) -> Table { Table([0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, UInt8(o.code), 0, 0, 0, 0, 0, 0])! }
        func short(_ at: Int) -> Int { at + 1 < bytes.count ? isLittle ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : Int(bytes[at]) << 8 | Int(bytes[at + 1]) : 0 }
        func long(_ at: Int) -> Int { isLittle ? short(at) | short(at + 2) << 16 : short(at) << 16 | short(at + 2) }
        private func written(_ value: Int, _ count: Int) -> [UInt8] { let all = (0..<count).map { UInt8(value >> ($0 * 8) & 255) }; return isLittle ? all : all.reversed() }
        private var first: Int { long(4) }
        private var count: Int { short(first) }
        /// In another table of the same notes.
        func entry(_ tag: Int, in start: Int) -> Int? { (0..<min(short(start), 500)).lazy.map { start + 2 + $0 * 12 }.first { $0 + 12 <= bytes.count && short($0) == tag } }
        func text(_ tag: Int, in start: Int? = nil) -> String? {
            guard let at = entry(tag, in: start ?? first), short(at + 2) == 2 else { return nil }
            let length = long(at + 4), from = length <= 4 ? at + 8 : long(at + 8)
            guard from >= 0, length >= 0, from <= bytes.count, length <= bytes.count - from else { return nil }
            return String(decoding: bytes[from..<from + length].prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func ratio(_ tag: Int, in start: Int, _ index: Int = 0) -> Double? {
            guard let at = entry(tag, in: start), short(at + 2) == 5, long(at + 4) > index else { return nil }
            let from = long(at + 8) + index * 8
            guard from >= 0, from <= bytes.count - 8, long(from + 4) != 0 else { return nil }
            return Double(long(from)) / Double(long(from + 4))
        }
        /// Degrees, minutes and seconds.
        func angle(_ tag: Int, in start: Int) -> Double? {
            guard let d = ratio(tag, in: start), let m = ratio(tag, in: start, 1), let s = ratio(tag, in: start, 2) else { return nil }
            return d + m / 60 + s / 3600
        }
        func entry(_ tag: Int) -> Int? { (0..<count).lazy.map { first + 2 + $0 * 12 }.first { short($0) == tag } }
        mutating func set(_ o: Orientation) {
            if let at = entry(0x112) { bytes.replaceSubrange(at + 2..<at + 12, with: written(3, 2) + written(1, 4) + written(o.code, 2) + [0, 0]); return }
            // A copy with one more line at the end; places in it count from the start and stay right.
            var lines = (0..<count).map { i in Array(bytes[(first + 2 + i * 12)..<(first + 14 + i * 12)]) }
            let next = Array(bytes[(first + 2 + count * 12)..<(first + 6 + count * 12)])
            let at = lines.firstIndex { (isLittle ? Int($0[0]) | Int($0[1]) << 8 : Int($0[0]) << 8 | Int($0[1])) > 0x112 } ?? lines.count
            lines.insert(written(0x112, 2) + written(3, 2) + written(1, 4) + written(o.code, 2) + [0, 0], at: at)
            if bytes.count % 2 == 1 { bytes.append(0) }
            let place = bytes.count
            bytes += written(lines.count, 2) + lines.flatMap { $0 } + next
            bytes.replaceSubrange(4..<8, with: written(place, 4))
        }
        /// It would go on showing what the picture was like before.
        mutating func dropSmallPicture() { let at = first + 2 + count * 12; bytes.replaceSubrange(at..<at + 4, with: [0, 0, 0, 0]) }
    }

    // MARK: PNG

    /// Takes over texts, the time and the resolution into another PNG file.
    public static func copying(fromPNG old: Data, into new: Data) -> Data {
        func pieces(_ d: [UInt8]) -> [(String, Range<Int>)] {
            guard d.count > 33, Array(d[1..<4]) == Array("PNG".utf8) else { return [] }
            var out: [(String, Range<Int>)] = [], at = 8
            while at + 12 <= d.count {
                let length = d[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
                guard length >= 0, at + 12 + length <= d.count else { break }
                out.append((String(decoding: d[at + 4..<at + 8], as: UTF8.self), at..<at + 12 + length))
                at += 12 + length
            }
            return out
        }
        let from = [UInt8](old), all = pieces(from).filter { ["tEXt", "zTXt", "iTXt", "tIME", "pHYs"].contains($0.0) }.flatMap { from[$0.1] }
        var d = [UInt8](new)
        guard !all.isEmpty, let head = pieces(d).first?.1 else { return new }
        d.insert(contentsOf: all, at: head.upperBound)
        return Data(d)
    }
}
