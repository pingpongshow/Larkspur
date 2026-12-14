import Foundation
import LarkspurSystem

/// Works out what is typed into the search, such as `12 * (3 + 4)`, `200 + 19%`
/// or `10 km in miles`.
enum Calculator {
    struct Answer: Equatable {
        /// What was understood, and what comes out.
        var question: String, result: String
    }

    static func answer(_ text: String, locale: Locale = .current) -> Answer? {
        let text = text.trimmingCharacters(in: .whitespaces)
        // Most of what is typed here is no sum; leave early.
        guard text.count < 200, text.contains(where: \.isNumber) || text.lowercased().contains("pi") else { return nil }
        if let converted = convert(text, locale) { return converted }
        let plain = text.hasSuffix("=") ? String(text.dropLast()) : text
        var sum = Sum(plain, locale)
        guard let value = sum.whole(), sum.hasWork, value.isFinite else { return nil }
        return Answer(question: plain.trimmingCharacters(in: .whitespaces), result: write(value, locale))
    }

    static func write(_ value: Double, _ locale: Locale, digits: Int = 12) -> String {
        let format = NumberFormatter()
        format.locale = locale
        // Very large and very small ones would fill the line with zeros.
        if value != 0, abs(value) >= 1e15 || abs(value) < 1e-7 { format.numberStyle = .scientific; format.maximumFractionDigits = 8 } else {
            format.numberStyle = .decimal
            format.usesSignificantDigits = true
            format.maximumSignificantDigits = digits
        }
        return format.string(from: NSNumber(value: value == 0 ? 0 : value)) ?? String(value)
    }

    // MARK: Sums

    /// Reads a sum from left to right, with the usual order of operations.
    struct Sum {
        private let letters: [Character], decimal: Character, grouping: Character?
        private var at = 0
        /// There is more than a number, which would be no question.
        private(set) var hasWork = false

        init(_ text: String, _ locale: Locale) {
            letters = Array(text)
            decimal = locale.decimalSeparator?.first ?? "."
            grouping = locale.groupingSeparator?.first
        }
        mutating func whole() -> Double? {
            guard let out = sum() else { return nil }
            skip()
            return at == letters.count ? out.value : nil
        }

        private typealias Part = (value: Double, isPercent: Bool)
        private mutating func skip() { while at < letters.count, letters[at].isWhitespace { at += 1 } }
        private mutating func take(_ options: String) -> Character? {
            skip()
            guard at < letters.count, options.contains(letters[at]) else { return nil }
            at += 1
            return letters[at - 1]
        }
        private mutating func word() -> String {
            skip()
            var out = ""
            while at < letters.count, letters[at].isLetter { out.append(letters[at]); at += 1 }
            return out.lowercased()
        }

        private mutating func sum() -> Part? {
            guard var left = product() else { return nil }
            while let sign = take("+-−–") {
                guard let right = product() else { return nil }
                hasWork = true
                // A part of what is before it: 200 + 10% are 220.
                let amount = right.isPercent && !left.isPercent ? left.value * right.value : right.value
                left = (sign == "+" ? left.value + amount : left.value - amount, left.isPercent && right.isPercent)
            }
            return left
        }
        private mutating func product() -> Part? {
            guard var left = signed() else { return nil }
            while true {
                let start = at
                var sign = take("*×·/÷:")
                if sign == nil {
                    let name = word()
                    sign = ["x": "*", "mod": "%", "of": "*", "times": "*"][name]
                    if sign == nil { at = start }
                }
                if sign == nil {
                    // Also without a sign, as in 2(3 + 4) or 2 pi.
                    skip()
                    guard at < letters.count, letters[at] == "(" || letters[at].isLetter || letters[at] == "√" || letters[at] == "π" else { at = start; return left }
                    sign = "*"
                }
                guard let right = signed() else { return nil }
                hasWork = true
                switch sign {
                case "/", "÷", ":": left = (left.value / right.value, false)
                case "%": left = (left.value.truncatingRemainder(dividingBy: right.value), false)
                default: left = (left.value * right.value, false)
                }
            }
        }
        private mutating func signed() -> Part? {
            if take("-−–") != nil { return signed().map { (-$0.value, $0.isPercent) } }
            if take("+") != nil { return signed() }
            return power()
        }
        private mutating func power() -> Part? {
            guard let base = ended() else { return nil }
            if take("^") != nil {
                guard let exponent = signed() else { return nil }
                hasWork = true
                return (pow(base.value, exponent.value), false)
            }
            return base
        }
        private mutating func ended() -> Part? {
            guard var out: Part = single().map({ ($0, false) }) else { return nil }
            while let sign = take("%!²³") {
                switch sign {
                case "%": out = (out.value / 100, true); continue
                case "²": out.value *= out.value
                case "³": out.value *= out.value * out.value
                default:
                    guard out.value >= 0, out.value <= 170, out.value == out.value.rounded() else { return nil }
                    out.value = (0..<Int(out.value)).reduce(1) { $0 * Double($1 + 1) }
                }
                hasWork = true
            }
            return out
        }
        private mutating func single() -> Double? {
            if take("(") != nil {
                guard let inside = sum() else { return nil }
                // The last one may be missing while it is being typed.
                skip()
                guard take(")") != nil || at == letters.count else { return nil }
                return inside.value
            }
            if take("√") != nil { hasWork = true; return single().map(sqrt) }
            if take("π") != nil { return .pi }
            skip()
            guard at < letters.count else { return nil }
            if letters[at].isLetter { return named(word()) }
            return number()
        }
        private mutating func named(_ name: String) -> Double? {
            switch name {
            case "pi": hasWork = true; return .pi
            case "e": return M_E
            default: break
            }
            let functions: [String: (Double) -> Double] = [
                "sqrt": sqrt, "cbrt": cbrt, "sin": sin, "cos": cos, "tan": tan, "asin": asin, "acos": acos, "atan": atan, "ln": log, "log": log10, "exp": exp,
                "abs": { abs($0) }, "round": { $0.rounded() }, "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) },
            ]
            guard let function = functions[name], let value = single() else { return nil }
            hasWork = true
            return function(value)
        }
        private mutating func number() -> Double? {
            var digits = ""
            let start = at
            while at < letters.count {
                let c = letters[at]
                if c.isASCII, c.isNumber { digits.append(c) }
                else if c == decimal, !digits.contains(".") { digits.append(".") }
                // Only between digits, and three of them follow.
                else if c == grouping, at > start, letters[(at + 1)...].prefix(while: { $0.isNumber }).count % 3 == 0, at + 1 < letters.count, letters[at + 1].isNumber {}
                else { break }
                at += 1
            }
            // 1e6, but not 2e.
            if at + 1 < letters.count, "eE".contains(letters[at]), !digits.isEmpty {
                let rest = letters[(at + 1)...], sign = rest.first == "-" || rest.first == "+"
                let exponent = rest.dropFirst(sign ? 1 : 0).prefix { $0.isASCII && $0.isNumber }
                if !exponent.isEmpty, rest.dropFirst((sign ? 1 : 0) + exponent.count).first?.isLetter != true {
                    digits += "e" + (rest.first == "-" ? "-" : "") + String(exponent)
                    at += 1 + (sign ? 1 : 0) + exponent.count
                }
            }
            return Double(digits)
        }
    }

    // MARK: Units

    private static func convert(_ text: String, _ locale: Locale) -> Answer? {
        let lower = text.lowercased()
        var source = lower, target: MeasuringUnit?
        for link in [" in ", " to ", " into ", " as ", " = "] {
            // From the end: in "5 in in cm" the first one is the unit.
            guard let range = lower.range(of: link, options: .backwards) else { continue }
            target = .named(lower[range.upperBound...].trimmingCharacters(in: .whitespaces))
            if target != nil { source = String(lower[..<range.lowerBound]).trimmingCharacters(in: .whitespaces); break }
        }
        // The longest name first, so that "fl oz" is not "oz".
        let names = MeasuringUnit.all.flatMap { unit in unit.words.map { ($0, unit) } }.filter { source.hasSuffix($0.0) }.sorted { $0.0.count > $1.0.count }
        for (word, from) in names {
            let amount = source.dropLast(word.count).trimmingCharacters(in: .whitespaces)
            // A single letter may be anything, unless one asks for a unit.
            guard amount.last?.isLetter != true, target != nil || word.count > 1 else { continue }
            var sum = Sum(amount, locale)
            guard let value = sum.whole(), let to = target ?? from.usual.flatMap({ MeasuringUnit.of(from.kind, $0) }), to.kind == from.kind, to != from else { continue }
            let result = from.convert(value, to: to)
            return Answer(question: "\(write(value, locale)) \(from.symbol)", result: "\(write(result, locale, digits: 6)) \(to.symbol)")
        }
        return nil
    }
}
