import Foundation
import LarkspurKit

/// A number as exact as it can be had: with 38 decimal digits, so that 0.1 + 0.2
/// is 0.3, or as a floating-point number where it is too large for that or comes
/// from a function such as the sine.
enum Value: Equatable, Codable {
    case exact(Decimal), near(Double)

    static let zero = Value.exact(0), pi = Value.exact(Decimal(string: "3.1415926535897932384626433832795028842")!), e = Value.exact(Decimal(string: "2.7182818284590452353602874713526624978")!)
    private static let limit = 1e120

    init(_ value: Double) { self = .near(value) }
    init(_ value: Int) { self = .exact(Decimal(value)) }
    /// As it is typed, with a point and maybe an exponent.
    init?(typed: String) {
        guard let double = Double(typed) else { return nil }
        let isModerate = double == 0 || (abs(double) < Self.limit && abs(double) > 1e-100)
        if isModerate, let decimal = Decimal(string: typed, locale: Locale(identifier: "en_US_POSIX")), !decimal.isNaN { self = .exact(decimal) } else { self = .near(double) }
    }

    var double: Double {
        switch self { case .exact(let d): NSDecimalNumber(decimal: d).doubleValue; case .near(let d): d }
    }
    var isZero: Bool { double == 0 }
    var isFinite: Bool { double.isFinite }
    /// A whole number that is small enough to count with.
    var whole: Int? {
        let d = double
        guard d == d.rounded(), abs(d) < 1e15 else { return nil }
        if case .exact(let decimal) = self, decimal != Decimal(Int(d)) { return nil }
        return Int(d)
    }

    static prefix func - (a: Value) -> Value {
        switch a { case .exact(let d): .exact(d * -1); case .near(let d): .near(-d) }
    }
    private static func combine(_ a: Value, _ b: Value, size: Double, _ exact: (Decimal, Decimal) -> Decimal, _ near: (Double, Double) -> Double) -> Value {
        if case .exact(let x) = a, case .exact(let y) = b, abs(size) < limit, size == 0 || abs(size) > 1e-85 {
            let out = exact(x, y)
            if !out.isNaN { return .exact(out) }
        }
        return .near(near(a.double, b.double))
    }
    static func + (a: Value, b: Value) -> Value {
        let (x, y) = (a.double, b.double), out = combine(a, b, size: max(abs(x), abs(y)), +, +), largest = max(abs(x), abs(y))
        // What is left of two that should be the same, such as √2 × √2 − 2.
        var rest = 1e-15
        if case .exact = out { rest = 1e-34 }
        return largest > 0 && abs(out.double) < largest * rest ? .zero : out
    }
    static func - (a: Value, b: Value) -> Value { a + -b }
    static func * (a: Value, b: Value) -> Value { combine(a, b, size: a.double * b.double, *, *) }
    static func / (a: Value, b: Value) -> Value { combine(a, b, size: a.double / b.double, /, /) }

    func power(_ other: Value) -> Value {
        if let n = other.whole, abs(n) <= 4096, case .exact = self {
            var out = Value(1), base = self, left = abs(n)
            while left > 0 {
                if left & 1 == 1 { out = out * base }
                left >>= 1
                if left > 0 { base = base * base }
            }
            return n < 0 ? Value(1) / out : out
        }
        if other == .exact(Decimal(string: "0.5")!) { return squareRoot }
        return .near(pow(double, other.double)).tidied
    }
    /// With all digits, so that its square is the number again.
    var squareRoot: Value {
        guard case .exact(let d) = self, d > 0 else { return .near(double.squareRoot()) }
        var root = Decimal(double.squareRoot())
        for _ in 0..<3 { root = (root + d / root) / 2 }
        guard !root.isNaN else { return .near(double.squareRoot()) }
        // The root of 2.25 is 1.5, and not a little off in the last digit.
        let short = Value.near(double.squareRoot()).tidied
        if case .exact(let s) = short, s * s == d { return short }
        return .exact(root)
    }
    /// With the fifteen digits that a floating-point number is good for: 27 to the power of ⅓ is 3.
    var tidied: Value {
        guard case .near(let d) = self, d.isFinite, abs(d) < Self.limit, d == 0 || abs(d) > 1e-100 else { return self }
        return Value(typed: String(format: "%.14e", d)) ?? self
    }
    func remainder(_ other: Value) -> Value {
        let quotient = self / other
        if case .exact(let x) = self, case .exact(let y) = other, case .exact(var q) = quotient {
            var whole = Decimal()
            NSDecimalRound(&whole, &q, 0, .down)
            return .exact(x - whole * y)
        }
        let (x, y) = (double, other.double)
        return .near(x - (x / y).rounded(.down) * y)
    }
    var factorial: Value? {
        guard let n = whole else { return double > 0 && double < 170 ? Value.near(tgamma(double + 1)).tidied : nil }
        guard n >= 0 else { return nil }
        return n > 170 ? .near(.infinity) : (1...max(1, n)).reduce(Value(1)) { $0 * Value($1) }
    }
}

/// How a value is written.
enum Writing {
    static var locale = Language.locale
    /// Whether people want to see thousands apart.
    static var groups = true
    /// So many digits after the point, always; nil for as many as there are.
    static var places: Int?
    static var point: String { locale.decimalSeparator ?? "." }
    /// Whole numbers show all digits that they have; others fifteen at most.
    static func text(_ value: Value, digits: Int = 15, isGrouped: Bool = true) -> String {
        let d = value.double
        guard d.isFinite else { return d.isNaN ? tr("Not a number") : d < 0 ? "−∞" : "∞" }
        if d == 0 { return "0" }
        if abs(d) >= 1e21 || abs(d) < 1e-9 { return scientific(d, digits: min(digits, 12)) }
        var decimal: Decimal
        switch value.tidied {
        case .exact(let exact): decimal = exact
        case .near: return scientific(d, digits: min(digits, 12))
        }
        let magnitude = Int(log10(abs(d)).rounded(.down)) + 1
        var rounded = Decimal()
        if let places, digits >= 15 {
            NSDecimalRound(&rounded, &decimal, max(0, min(places, 30)), .plain)
            var text = NSDecimalNumber(decimal: rounded).description(withLocale: Locale(identifier: "en_US_POSIX"))
            // Zeros at the end are shown, so that all results have as many places.
            if places > 0 {
                let have = text.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count
                text += (have == nil ? "." : "") + String(repeating: "0", count: max(0, places - (have ?? 0)))
            }
            return typed(text, isGrouped: isGrouped)
        }
        NSDecimalRound(&rounded, &decimal, max(0, min(digits - magnitude, 30)), .plain)
        return plain(rounded, isGrouped: isGrouped)
    }
    private static func plain(_ decimal: Decimal, isGrouped: Bool) -> String {
        let text = NSDecimalNumber(decimal: decimal).description(withLocale: Locale(identifier: "en_US_POSIX"))
        return typed(text, isGrouped: isGrouped)
    }
    /// What is being typed: with groups and the point of the region, and all zeros at the end.
    static func typed(_ text: String, isGrouped: Bool = true) -> String {
        let parts = text.split(separator: "e", omittingEmptySubsequences: false), number = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        var whole = String(number[0]), sign = ""
        if whole.hasPrefix("-") { whole.removeFirst(); sign = "−" }
        if isGrouped, groups, whole.allSatisfy(\.isNumber), let separator = locale.groupingSeparator, !separator.isEmpty { whole = grouped(whole, by: separator) }
        var out = sign + whole
        if number.count > 1 { out += point + number[1] }
        if parts.count > 1 { out += "E" + parts[1].replacingOccurrences(of: "-", with: "−") }
        return out
    }
    private static func grouped(_ digits: String, by separator: String) -> String {
        // India counts in thousands, and from there in hundreds.
        let next = ["hi", "bn", "ta", "te", "mr", "gu", "kn", "ml", "pa"].contains(locale.language.languageCode?.identifier ?? "") || ["IN", "BD", "PK", "NP"].contains(locale.region?.identifier ?? "") ? 2 : 3
        var rest = digits, out = ""
        var size = 3
        while rest.count > size { out = separator + rest.suffix(size) + out; rest.removeLast(size); size = next }
        return rest + out
    }
    private static func scientific(_ d: Double, digits: Int) -> String {
        var text = String(format: "%.\(digits - 1)e", d)
        guard let e = text.firstIndex(of: "e") else { return text }
        let exponent = Int(text[text.index(after: e)...]) ?? 0
        text = String(text[..<e])
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return typed(text + "e\(exponent)")
    }
    /// What somebody pasted, in the way of the region or of programs.
    static func read(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")
        guard !t.isEmpty, t.count < 60 else { return nil }
        if let group = locale.groupingSeparator { t = t.replacingOccurrences(of: group, with: "") }
        t = t.replacingOccurrences(of: "\u{a0}", with: "").replacingOccurrences(of: "\u{202f}", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: point, with: ".").lowercased()
        guard t.range(of: #"^-?([0-9]+\.?[0-9]*|\.[0-9]+)(e[+-]?[0-9]{1,3})?$"#, options: .regularExpression) != nil else { return nil }
        return t.replacingOccurrences(of: "+", with: "")
    }
}
