import Foundation
import LarkspurKit

/// The text of a page, and where each of its characters is.
public final class PageText: @unchecked Sendable { // It never changes, but for what is found out once.
    public let characters: [Unicode.Scalar]
    /// On the page as it is in the file.
    public let boxes: [Rect]
    /// Without the characters that end them.
    public let lines: [Range<Int>]

    public init(_ text: String, _ places: [Rect]) {
        let all = Array(text.unicodeScalars), count = min(all.count, places.count)
        characters = Array(all.prefix(count))
        boxes = Array(places.prefix(count))
        var lines: [Range<Int>] = [], start = 0
        for i in 0..<count where all[i] == "\n" {
            if i > start { lines.append(start..<i) }
            start = i + 1
        }
        if start < count { lines.append(start..<count) }
        self.lines = lines
    }
    private struct Answer: Decodable { var text: String, boxes: [[Double]] }
    public convenience init?(json: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json) else { return nil }
        self.init(answer.text, answer.boxes.map { $0.count == 4 ? Rect($0[0], $0[1], $0[2] - $0[0], $0[3] - $0[1]) : Rect(0, 0, 0, 0) })
    }

    public func string(_ range: Range<Int>) -> String {
        var out = String.UnicodeScalarView()
        out.append(contentsOf: characters[range.clamped(to: 0..<characters.count)])
        return String(out)
    }
    private func line(at i: Int) -> Range<Int>? { lines.first { $0.contains(i) || $0.upperBound == i } }
    private func box(_ line: Range<Int>) -> Rect { line.reduce(Rect(0, 0, 0, 0)) { $0.union(boxes[$1]) } }

    /// The character under a point.
    public func character(at p: Point) -> Int? { boxes.indices.first { !boxes[$0].isEmpty && boxes[$0].insetBy(-0.5, -1).contains(p) && characters[$0] != "\n" } }
    /// Where a selection would begin or end that the mouse makes here. With a
    /// limit only if there is text that near.
    public func place(near p: Point, within limit: Double = .infinity) -> Int? {
        typealias Found = (distance: Double, line: Range<Int>, box: Rect)
        // The nearest one beside the point, above or below it, and of all.
        var beside: Found?, over: Found?, any: Found?
        for line in lines {
            let r = box(line), dx = max(r.x - p.x, 0, p.x - r.x - r.width), dy = max(r.y - p.y, 0, p.y - r.y - r.height)
            if dy == 0, dx < beside?.distance ?? .infinity { beside = (dx, line, r) }
            if dx == 0, dy < over?.distance ?? .infinity { over = (dy, line, r) }
            if dx / 8 + dy * 4 < any?.distance ?? .infinity { any = (dx / 8 + dy * 4, line, r) }
        }
        // Behind a short line it is that one, but not if it belongs to another column.
        var best = beside ?? any
        if let one = beside, let other = over, one.box.x + one.box.width < other.box.x || other.box.x + other.box.width < one.box.x { best = other }
        guard let best, best.distance <= limit else { return nil }
        for i in best.line where p.x < boxes[i].x + boxes[i].width / 2 { return i }
        return best.line.upperBound
    }
    public func word(at i: Int) -> Range<Int> {
        guard let line = line(at: i), !line.isEmpty else { return i..<i }
        func isPart(_ c: Unicode.Scalar) -> Bool { CharacterSet.alphanumerics.contains(c) || c == "'" || c == "’" || c == "_" || c == "\u{ad}" }
        let at = min(i, line.upperBound - 1)
        guard isPart(characters[at]) else { return at..<at + 1 }
        var (from, to) = (at, at + 1)
        while from > line.lowerBound, isPart(characters[from - 1]) { from -= 1 }
        while to < line.upperBound, isPart(characters[to]) { to += 1 }
        return from..<to
    }
    public func line(around i: Int) -> Range<Int> { line(at: i) ?? i..<i }

    /// One box for each line of a range, or more if there are gaps.
    public func rects(_ range: Range<Int>) -> [Rect] {
        lines.flatMap { line -> [Rect] in
            let part = line.clamped(to: range)
            var out: [Rect] = []
            for i in part where !boxes[i].isEmpty {
                let box = boxes[i]
                if let last = out.last, box.y < last.y + last.height, last.y < box.y + box.height, box.x - last.x - last.width < last.height * 3, box.x > last.x - last.height { out[out.count - 1] = last.union(box) } else { out.append(box) }
            }
            return out
        }
    }

    // MARK: Finding

    /// Letters without case and accents, and for each the character it is from.
    private lazy var folded: (letters: [UInt32], from: [Int]) = Self.fold(characters)
    private static func fold(_ characters: [Unicode.Scalar]) -> ([UInt32], [Int]) {
        var letters: [UInt32] = [], from: [Int] = []
        letters.reserveCapacity(characters.count); from.reserveCapacity(characters.count)
        for (i, c) in characters.enumerated() {
            func add(_ new: UInt32) {
                // A new line, or several spaces, are a space for who looks for words.
                if new == 32, letters.last == 32 { return }
                letters.append(new); from.append(i)
            }
            let v = c.value
            if v == 0xad { continue }
            if v < 128 {
                if v == 10 || v == 13 || v == 9 { 
                    // A word that goes on in the next line.
                    if letters.last == 45, letters.count > 1, letters[letters.count - 2] > 96 { letters.removeLast(); from.removeLast(); continue }
                    add(32)
                } else { add(v >= 65 && v <= 90 ? v + 32 : v) }
            } else if c.properties.isWhitespace { add(32) }
            else {
                for part in String(c).decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars where part.properties.canonicalCombiningClass == .notReordered { add(part.value) }
            }
        }
        return (letters, from)
    }
    public static func pattern(_ text: String) -> [UInt32] { fold(Array(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars)).0 }
    public func find(_ pattern: [UInt32]) -> [Range<Int>] {
        let (letters, from) = folded
        guard let first = pattern.first, letters.count >= pattern.count else { return [] }
        var out: [Range<Int>] = [], i = 0
        while i <= letters.count - pattern.count {
            if letters[i] == first, letters[i..<i + pattern.count].elementsEqual(pattern) {
                out.append(from[i]..<from[i + pattern.count - 1] + 1)
                i += pattern.count
            } else { i += 1 }
        }
        return out
    }
    /// The words around a place, in one line.
    public func surroundings(_ range: Range<Int>) -> String {
        // Little of what is before, so that the words that were found can be seen.
        var start = range.lowerBound, words = 0
        while start > 0, range.lowerBound - start < 14 {
            if characters[start - 1].properties.isWhitespace { words += 1; if words == 3 { break } }
            start -= 1
        }
        while start > 0, start < range.lowerBound, !characters[start - 1].properties.isWhitespace { start += 1 }
        return (start > 0 ? "…" : "") + string(start..<min(characters.count, range.upperBound + 60)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Turning boxes with the page they are on.
extension Rect {
    /// `size` is that of the page before.
    public func turned(_ quarters: Int, on size: Size) -> Rect {
        switch ((quarters % 4) + 4) % 4 {
        case 1: Rect(size.height - y - height, x, height, width)
        case 2: Rect(size.width - x - width, size.height - y - height, width, height)
        case 3: Rect(y, size.width - x - width, height, width)
        default: self
        }
    }
}
extension Size { public func turned(_ quarters: Int) -> Size { quarters % 2 == 0 ? self : Size(height, width) } }
extension Point { public func turned(_ quarters: Int, on size: Size) -> Point { let r = Rect(x, y, 0, 0).turned(quarters, on: size); return Point(r.x, r.y) } }
