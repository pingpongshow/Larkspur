import Foundation
import LarkspurKit

/// The size of a picture, from the first bytes of its file. Nothing of it is decoded.
public enum PictureSize {
    public static func of(_ data: Data) -> Size? {
        let d = [UInt8](data.prefix(400_000))
        func big(_ i: Int, _ n: Int) -> Int? { i + n <= d.count ? d[i..<i + n].reduce(0) { $0 << 8 | Int($1) } : nil }
        func small(_ i: Int, _ n: Int) -> Int? { i + n <= d.count ? d[i..<i + n].reversed().reduce(0) { $0 << 8 | Int($1) } : nil }
        func size(_ w: Int?, _ h: Int?) -> Size? { if let w, let h, w > 0, h > 0, w < 100_000, h < 100_000 { Size(Double(w), Double(h)) } else { nil } }
        if d.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return size(big(16, 4), big(20, 4)) }
        if d.starts(with: [0x47, 0x49, 0x46]) { return size(small(6, 2), small(8, 2)) }
        if d.starts(with: [0x42, 0x4d]) { return size(small(18, 4), small(22, 4).map { $0 > 0x7fffffff ? 0x1_0000_0000 - $0 : $0 }) }
        if d.starts(with: [0xff, 0xd8]) {
            var i = 2, turned = false
            while let m = big(i, 2), m >> 8 == 0xff, let length = big(i + 2, 2) {
                let kind = m & 255
                if kind == 0xff { i += 1; continue }
                if kind == 0xe1 { turned = isTurned(d, i + 4, length) }
                if (0xc0...0xcf).contains(kind), kind != 0xc4, kind != 0xc8, kind != 0xcc { return turned ? size(big(i + 5, 2), big(i + 7, 2)) : size(big(i + 7, 2), big(i + 5, 2)) }
                i += 2 + max(2, length)
            }
            return nil
        }
        if d.count > 30, Array(d[0..<4]) == Array("RIFF".utf8), Array(d[8..<12]) == Array("WEBP".utf8) {
            switch d[15] {
            case 0x20: return size(small(26, 2).map { $0 & 0x3fff }, small(28, 2).map { $0 & 0x3fff })
            case 0x4c: return small(21, 4).flatMap { size(($0 & 0x3fff) + 1, ($0 >> 14 & 0x3fff) + 1) }
            case 0x58: return size(small(24, 3).map { $0 + 1 }, small(27, 3).map { $0 + 1 })
            default: return nil
            }
        }
        let head = String(decoding: d.prefix(4000), as: UTF8.self)
        guard head.contains("<svg"), let svg = HTMLParser.parse(head, isXML: true).first("svg") else { return nil }
        let number = { (s: String?) in s.flatMap { v in v.hasSuffix("%") ? nil : Double(v.prefix { $0.isNumber || $0 == "." }) } }
        if let w = number(svg["width"]), let h = number(svg["height"]), w > 0, h > 0 { return Size(w, h) }
        let box = (svg["viewbox"] ?? "").split { $0 == " " || $0 == "," }.compactMap { Double($0) }
        return box.count == 4 && box[2] > 0 && box[3] > 0 ? Size(box[2], box[3]) : Size(300, 150)
    }
    /// Cameras say how they were held, and it is shown upright.
    private static func isTurned(_ d: [UInt8], _ at: Int, _ length: Int) -> Bool {
        guard at + 14 < d.count, Array(d[at..<at + 4]) == Array("Exif".utf8) else { return false }
        let t = at + 6, isSmall = d[t] == 0x49
        func n(_ i: Int, _ c: Int) -> Int { guard i >= 0, i + c <= d.count else { return 0 }; let b = d[i..<i + c]; return isSmall ? b.reversed().reduce(0) { $0 << 8 | Int($1) } : b.reduce(0) { $0 << 8 | Int($1) } }
        let list = t + n(t + 4, 4)
        for k in 0..<min(100, n(list, 2)) where n(list + 2 + k * 12, 2) == 0x112 { return n(list + 2 + k * 12 + 8, 2) >= 5 }
        return false
    }
}
