import Foundation

/// What to look for in a text.
struct Pattern: Equatable {
    var text = "", matchesCase = false, wholeWords = false, isExpression = false

    /// Throws if it is not a proper expression.
    func compiled() throws -> NSRegularExpression {
        var pattern = isExpression ? text : NSRegularExpression.escapedPattern(for: text)
        if wholeWords { pattern = "(?<![\\w])(?:\(pattern))(?![\\w])" }
        return try NSRegularExpression(pattern: pattern, options: matchesCase ? [.anchorsMatchLines] : [.anchorsMatchLines, .caseInsensitive])
    }
    /// Everything it fits, in order. In UTF-16 units.
    func matches(in string: String) -> [Range<Int>] {
        guard !text.isEmpty, let expression = try? compiled() else { return [] }
        var out: [Range<Int>] = []
        expression.enumerateMatches(in: string, range: NSRange(location: 0, length: string.utf16.count)) { match, _, _ in
            if let range = match?.range, range.length > 0 { out.append(range.location..<range.location + range.length) }
        }
        return out
    }
    /// What to put in place of each. In an expression `$1` stands for what the
    /// first group found, and `\n` and `\t` for a new line and a tab.
    func replacements(for ranges: [Range<Int>], in string: String, with new: String) -> [(range: Range<Int>, text: String)] {
        guard isExpression, let expression = try? compiled() else { return ranges.map { ($0, new) } }
        let template = new.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t"), wanted = Set(ranges)
        var out: [(range: Range<Int>, text: String)] = []
        expression.enumerateMatches(in: string, range: NSRange(location: 0, length: string.utf16.count)) { match, _, stop in
            guard let match, wanted.contains(match.range.location..<match.range.location + match.range.length) else { return }
            out.append((match.range.location..<match.range.location + match.range.length, expression.replacementString(for: match, in: string, offset: 0, template: template)))
            if out.count == wanted.count { stop.pointee = true }
        }
        return out
    }
}
