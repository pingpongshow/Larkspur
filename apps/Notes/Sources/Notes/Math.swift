import Foundation
import LarkspurKit

/// Math Notes: a line that ends in “=” gets its result, and names given values earlier in the note can be used.
enum MathNotes {
    /// The result after an “=” at the end of a line, or nil.
    static func result(_ line: String, variables: [String: Double]) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("="), trimmed.count > 1 else { return nil }
        var expression = String(trimmed.dropLast())
        // “x = 3 + 4 =” gives the value of the right side.
        if let eq = expression.lastIndex(of: "=") { expression = String(expression[expression.index(after: eq)...]) }
        guard expression.contains(where: { $0.isNumber || $0.isLetter }), let value = evaluate(expression, variables) else { return nil }
        // A number alone is its own result.
        if Double(expression.trimmingCharacters(in: .whitespaces)) != nil { return nil }
        return format(value)
    }
    /// The values named in the lines given, in order: “rent = 1200”.
    static func variables(_ lines: [String]) -> [String: Double] {
        var out: [String: Double] = [:]
        for line in lines {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard isName(name) else { continue }
            var value = String(parts[1])
            // “x = 3 + 4 = 7”: the part before the last “=”.
            if let eq = value.firstIndex(of: "=") { value = String(value[..<eq]) }
            if let v = evaluate(value, out) { out[name.lowercased()] = v }
        }
        return out
    }
    static func isName(_ s: String) -> Bool {
        guard let first = s.first, first.isLetter || first == "_", s.count <= 40 else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == " " } && !reserved.contains(s.lowercased())
    }
    private static let reserved: Set<String> = ["pi", "e", "π"]

    static func format(_ v: Double) -> String {
        guard v.isFinite else { return v.isNaN ? "—" : (v > 0 ? "∞" : "−∞") }
        if v == v.rounded(), abs(v) < 1e15 { return grouped(Int64(v)) }
        let f = NumberFormatter()
        f.numberStyle = abs(v) >= 1e15 || abs(v) < 1e-6 ? .scientific : .decimal
        f.maximumSignificantDigits = 10
        f.usesSignificantDigits = true
        f.locale = Locale.current
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    private static func grouped(_ n: Int64) -> String {
        let f = NumberFormatter()
        (f.numberStyle, f.locale) = (.decimal, Locale.current)
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    // MARK: Reading expressions

    enum Token: Equatable { case number(Double), name(String), op(Character), open, close, comma }

    static func tokens(_ s: String) -> [Token]? {
        var out: [Token] = [], i = s.startIndex
        let separator = Locale.current.decimalSeparator ?? "."
        while i < s.endIndex {
            let c = s[i]
            if c.isWhitespace { i = s.index(after: i); continue }
            if c.isNumber || (c == "." || String(c) == separator) && s.index(after: i) < s.endIndex && s[s.index(after: i)].isNumber {
                var j = i, text = ""
                while j < s.endIndex {
                    let c = s[j]
                    if c.isNumber || c == "." || String(c) == separator { text.append(String(c) == separator ? "." : c) }
                    // A comma between thousands, as in 1,200, but not between numbers, as in max(3, 9).
                    else if c == ",", separator != ",", isGrouping(s, j) {}
                    else { break }
                    j = s.index(after: j)
                }
                guard let v = Double(text) else { return nil }
                out.append(.number(v)); i = j
                continue
            }
            if c.isLetter || c == "_" || c == "π" {
                var j = i, text = ""
                while j < s.endIndex, s[j].isLetter || s[j].isNumber || s[j] == "_" { text.append(s[j]); j = s.index(after: j) }
                out.append(.name(text.lowercased())); i = j
                continue
            }
            switch c {
            case "+", "-", "−", "*", "×", "·", "/", "÷", "^", "%", "!":
                let normal: Character = c == "−" ? "-" : c == "×" || c == "·" ? "*" : c == "÷" ? "/" : c
                out.append(.op(normal))
            case "(", "[": out.append(.open)
            case ")", "]": out.append(.close)
            case ";": out.append(.comma)
            case ",": out.append(.comma)
            case "$", "€", "£", "¥": break
            default: return nil
            }
            i = s.index(after: i)
        }
        return out
    }

    /// Three digits follow, and then no more.
    private static func isGrouping(_ s: String, _ at: String.Index) -> Bool {
        var k = s.index(after: at), n = 0
        while k < s.endIndex, s[k].isNumber { n += 1; k = s.index(after: k) }
        return n == 3
    }

    static func evaluate(_ s: String, _ variables: [String: Double]) -> Double? {
        guard var tokens = tokens(s), !tokens.isEmpty else { return nil }
        // Names of several words: “monthly rent”.
        var joined: [Token] = []
        for t in tokens {
            if case .name(let b) = t, case .name(let a)? = joined.last, variables[a + " " + b] != nil || variables.keys.contains(where: { $0.hasPrefix(a + " " + b) }) { joined[joined.count - 1] = .name(a + " " + b) }
            else { joined.append(t) }
        }
        tokens = joined
        var p = Parser(tokens: tokens, variables: variables)
        guard let v = p.sum(), p.i == tokens.count else { return nil }
        return v
    }

    struct Parser {
        let tokens: [Token], variables: [String: Double]
        var i = 0
        init(tokens: [Token], variables: [String: Double]) { (self.tokens, self.variables) = (tokens, variables) }
        var peek: Token? { i < tokens.count ? tokens[i] : nil }
        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while case .op(let o)? = peek, o == "+" || o == "-" {
                i += 1
                guard let r = product() else { return nil }
                // “50 + 10%” is fifty and a tenth of it.
                if lastWasPercent { v = o == "+" ? v * (1 + r) : v * (1 - r) }
                else { v = o == "+" ? v + r : v - r }
            }
            return v
        }
        var lastWasPercent = false
        mutating func product() -> Double? {
            guard var v = power() else { return nil }
            while true {
                if case .op(let o)? = peek, o == "*" || o == "/" {
                    i += 1
                    guard let r = power() else { return nil }
                    v = o == "*" ? v * r : v / r
                } else if case .name("of")? = peek, lastWasPercent {
                    // “20% of 50”.
                    i += 1
                    lastWasPercent = false
                    guard let r = power() else { return nil }
                    v *= r
                } else if let next = peek, next == .open || isValue(next) {
                    // Side by side they multiply: 2π, 3(4 + 1).
                    guard let r = power() else { return nil }
                    v *= r
                } else { return v }
            }
        }
        func isValue(_ t: Token) -> Bool { if case .number = t { return true }; if case .name(let n) = t { return n != "of" }; return false }
        mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if case .op("^")? = peek {
                i += 1
                guard let e = power() else { return nil }
                lastWasPercent = false
                return pow(base, e)
            }
            return base
        }
        mutating func unary() -> Double? {
            if case .op("-")? = peek { i += 1; return unary().map { -$0 } }
            if case .op("+")? = peek { i += 1; return unary() }
            return postfix()
        }
        mutating func postfix() -> Double? {
            guard var v = atom() else { return nil }
            lastWasPercent = false
            while case .op(let o)? = peek, o == "%" || o == "!" {
                i += 1
                if o == "%" { v /= 100; lastWasPercent = true }
                else {
                    guard v >= 0, v <= 170, v == v.rounded() else { return nil }
                    v = (1...max(1, Int(v))).reduce(1.0) { $0 * Double($1) }
                }
            }
            return v
        }
        mutating func atom() -> Double? {
            guard let t = peek else { return nil }
            i += 1
            switch t {
            case .number(let v): return v
            case .open:
                guard let v = sum(), peek == .close else { return nil }
                i += 1
                return v
            case .name(let n):
                if n == "pi" || n == "π" { return .pi }
                if n == "e", variables["e"] == nil { return M_E }
                if let v = variables[n] { return v }
                guard let f = Self.functions[n], peek == .open else { return nil }
                i += 1
                var args: [Double] = []
                if peek != .close {
                    repeat {
                        if peek == .comma { i += 1 }
                        guard let a = sum() else { return nil }
                        args.append(a)
                    } while peek == .comma
                }
                guard peek == .close else { return nil }
                i += 1
                return f(args)
            default: return nil
            }
        }
        static let functions: [String: ([Double]) -> Double?] = [
            "sqrt": { $0.count == 1 ? sqrt($0[0]) : nil }, "cbrt": { $0.count == 1 ? cbrt($0[0]) : nil },
            "abs": { $0.count == 1 ? abs($0[0]) : nil },
            "sin": { $0.count == 1 ? sin($0[0]) : nil }, "cos": { $0.count == 1 ? cos($0[0]) : nil }, "tan": { $0.count == 1 ? tan($0[0]) : nil },
            "asin": { $0.count == 1 ? asin($0[0]) : nil }, "acos": { $0.count == 1 ? acos($0[0]) : nil }, "atan": { $0.count == 1 ? atan($0[0]) : nil },
            "sinh": { $0.count == 1 ? sinh($0[0]) : nil }, "cosh": { $0.count == 1 ? cosh($0[0]) : nil }, "tanh": { $0.count == 1 ? tanh($0[0]) : nil },
            "ln": { $0.count == 1 ? log($0[0]) : nil }, "log": { $0.count == 1 ? log10($0[0]) : $0.count == 2 ? log($0[0]) / log($0[1]) : nil },
            "log2": { $0.count == 1 ? log2($0[0]) : nil }, "exp": { $0.count == 1 ? exp($0[0]) : nil },
            "round": { $0.count == 1 ? $0[0].rounded() : $0.count == 2 ? ($0[0] * pow(10, $0[1])).rounded() / pow(10, $0[1]) : nil },
            "floor": { $0.count == 1 ? floor($0[0]) : nil }, "ceil": { $0.count == 1 ? ceil($0[0]) : nil },
            "min": { $0.isEmpty ? nil : $0.min() }, "max": { $0.isEmpty ? nil : $0.max() },
            "sum": { $0.reduce(0, +) }, "avg": { $0.isEmpty ? nil : $0.reduce(0, +) / Double($0.count) }, "average": { $0.isEmpty ? nil : $0.reduce(0, +) / Double($0.count) },
        ]
    }
}
