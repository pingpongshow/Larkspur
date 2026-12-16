import Foundation
import LarkspurKit

enum Operator: String, Codable {
    case add, subtract, multiply, divide, power, root, logBase, remainder
    // For whole numbers.
    case and, or, xor, nor, shiftLeft, shiftRight
    var sign: String {
        switch self {
        case .add: " + "
        case .subtract: " − "
        case .multiply: " × "
        case .divide: " ÷ "
        case .power: " ^ "
        case .root: " ʸ√ "
        case .logBase: " " + tr("log base") + " "
        case .remainder: " mod "
        case .and: " AND "
        case .or: " OR "
        case .xor: " XOR "
        case .nor: " NOR "
        case .shiftLeft: " << "
        case .shiftRight: " >> "
        }
    }
    /// Those with more come first.
    var strength: Int {
        switch self {
        case .or, .nor: 1
        case .xor: 2
        case .and: 3
        case .shiftLeft, .shiftRight: 4
        case .add, .subtract: 5
        case .multiply, .divide, .remainder: 6
        case .power, .root, .logBase: 8
        }
    }
}
enum Function: String, Codable, CaseIterable {
    case sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, asinh, acosh, atanh, ln, log, log2, sqrt, cbrt, not
    var sign: String {
        switch self {
        case .asin: "sin⁻¹"
        case .acos: "cos⁻¹"
        case .atan: "tan⁻¹"
        case .asinh: "sinh⁻¹"
        case .acosh: "cosh⁻¹"
        case .atanh: "tanh⁻¹"
        case .log: "log₁₀"
        case .log2: "log₂"
        case .sqrt: "√"
        case .cbrt: "∛"
        case .not: "NOT"
        default: rawValue
        }
    }
}
enum Ending: String, Codable {
    case percent, factorial, square, cube, inverse
    var sign: String {
        switch self { case .percent: "%"; case .factorial: "!"; case .square: "²"; case .cube: "³"; case .inverse: "⁻¹" }
    }
}
enum Token: Equatable, Codable {
    /// As typed so far.
    case number(String)
    /// One that is not typed: a result, or a constant with its name.
    case value(Value, String?)
    case bits(UInt64)
    case op(Operator)
    /// With its opening parenthesis.
    case function(Function)
    case open, close, minus
    case ending(Ending)

    /// Something may follow it as if it were a number.
    var endsOperand: Bool {
        switch self { case .number, .value, .bits, .close, .ending: true; default: false }
    }
    var opens: Bool {
        switch self { case .open, .function: true; default: false }
    }
}

struct Trouble: Error, Equatable {
    let message: String
    static let zero = Trouble(message: tr("Cannot divide by zero")), undefined = Trouble(message: tr("Not defined")), large = Trouble(message: tr("Too large")), incomplete = Trouble(message: tr("Not complete"))
}

/// What one can count with: numbers, or the bits of whole ones.
protocol Arithmetic {
    associatedtype Number
    func read(_ token: Token) throws -> Number
    func apply(_ op: Operator, _ a: Number, _ b: Number) throws -> Number
    func apply(_ function: Function, _ a: Number) throws -> Number
    func apply(_ ending: Ending, _ a: Number) throws -> Number
    func negate(_ a: Number) throws -> Number
}

extension Arithmetic {
    /// Works it out. Parentheses that are still open close at the end, and signs
    /// that nothing follows count for nothing.
    func evaluate(_ all: [Token]) throws -> Number {
        var tokens = all
        while let last = tokens.last, !last.endsOperand { tokens.removeLast() }
        guard !tokens.isEmpty else { throw Trouble.incomplete }
        var at = 0
        func sum(_ strength: Int) throws -> (value: Number, isPercent: Bool) {
            var left = try signed(strength)
            while at < tokens.count, case .op(let op) = tokens[at], op.strength >= strength {
                at += 1
                // 2 ^ 3 ^ 2 is 2 ^ 9.
                let right = try sum(op == .power ? op.strength : op.strength + 1)
                var amount = right.value
                // A part of what is before it: 200 + 10% are 220.
                if right.isPercent, !left.isPercent, op == .add || op == .subtract { amount = try apply(.multiply, left.value, amount) }
                left = (try apply(op, left.value, amount), false)
            }
            return left
        }
        func signed(_ strength: Int) throws -> (value: Number, isPercent: Bool) {
            guard at < tokens.count, tokens[at] == .minus else { return try operand() }
            at += 1
            // −2 ^ 2 is −4.
            let inner = try sum(max(strength, Operator.power.strength))
            return (try negate(inner.value), inner.isPercent)
        }
        func operand() throws -> (value: Number, isPercent: Bool) {
            guard at < tokens.count else { throw Trouble.incomplete }
            let first = tokens[at]
            at += 1
            var out: (value: Number, isPercent: Bool)
            switch first {
            case .number, .value, .bits: out = (try read(first), false)
            case .open, .function:
                let inside = try sum(0).value
                if at < tokens.count {
                    guard tokens[at] == .close else { throw Trouble.incomplete }
                    at += 1
                }
                out = (inside, false)
                if case .function(let function) = first { out.value = try apply(function, inside) }
            default: throw Trouble.incomplete
            }
            while at < tokens.count, case .ending(let ending) = tokens[at] {
                at += 1
                out = (try apply(ending, out.value), ending == .percent)
            }
            return out
        }
        let out = try sum(0).value
        guard at == tokens.count else { throw Trouble.incomplete }
        return out
    }
}

struct Numbers: Arithmetic {
    var usesDegrees = true

    func read(_ token: Token) throws -> Value {
        switch token {
        case .number(let text):
            // "1e" and "." are not finished.
            var text = text
            while let last = text.last, "e-".contains(last) { text.removeLast() }
            if text.hasPrefix(".") { text = "0" + text }
            return Value(typed: text) ?? .zero
        case .value(let value, _): return value
        case .bits(let bits): return Value(typed: "\(bits)")!
        default: throw Trouble.incomplete
        }
    }
    private func checked(_ value: Value) throws -> Value {
        let d = value.double
        if d.isNaN { throw Trouble.undefined }
        if d.isInfinite { throw Trouble.large }
        return value
    }
    func negate(_ a: Value) -> Value { -a }
    func apply(_ op: Operator, _ a: Value, _ b: Value) throws -> Value {
        switch op {
        case .add: return try checked(a + b)
        case .subtract: return try checked(a - b)
        case .multiply: return try checked(a * b)
        case .divide:
            if b.isZero { throw Trouble.zero }
            return try checked(a / b)
        case .remainder:
            if b.isZero { throw Trouble.zero }
            return try checked(a.remainder(b))
        case .power:
            if a.isZero, b.double < 0 { throw Trouble.zero }
            if a.isZero, b.isZero { throw Trouble.undefined }
            return try checked(a.power(b))
        case .root:
            guard !b.isZero else { throw Trouble.zero }
            // The third root of −8 is −2.
            if a.double < 0, let n = b.whole, n % 2 != 0 { return try checked(-(-a).power(Value(1) / b)) }
            return try checked(a.power(Value(1) / b))
        case .logBase:
            guard a.double > 0, b.double > 0, b.double != 1 else { throw Trouble.undefined }
            return try checked(Value(Foundation.log(a.double) / Foundation.log(b.double)).tidied)
        default: throw Trouble.undefined
        }
    }
    func apply(_ ending: Ending, _ a: Value) throws -> Value {
        switch ending {
        case .percent: return a / Value(100)
        case .square: return try checked(a * a)
        case .cube: return try checked(a * a * a)
        case .inverse:
            if a.isZero { throw Trouble.zero }
            return try checked(Value(1) / a)
        case .factorial:
            guard let out = a.factorial else { throw Trouble.undefined }
            return try checked(out)
        }
    }
    func apply(_ function: Function, _ a: Value) throws -> Value {
        let x = a.double
        func angle(_ radians: Double) -> Value { Value(usesDegrees ? radians * 180 / .pi : radians).tidied }
        let out: Value
        switch function {
        case .sin, .cos, .tan: out = try circle(function, a)
        case .asin: out = angle(Foundation.asin(x))
        case .acos: out = angle(Foundation.acos(x))
        case .atan: out = angle(Foundation.atan(x))
        case .sinh: out = Value(Foundation.sinh(x)).tidied
        case .cosh: out = Value(Foundation.cosh(x)).tidied
        case .tanh: out = Value(Foundation.tanh(x)).tidied
        case .asinh: out = Value(Foundation.asinh(x)).tidied
        case .acosh: out = Value(Foundation.acosh(x)).tidied
        case .atanh: out = Value(Foundation.atanh(x)).tidied
        case .ln, .log, .log2:
            guard x > 0 else { throw Trouble.undefined }
            out = Value(function == .ln ? Foundation.log(x) : function == .log ? Foundation.log10(x) : Foundation.log2(x)).tidied
        case .sqrt: out = a.isZero ? .zero : a.squareRoot
        case .cbrt: out = Value(Foundation.cbrt(x)).tidied
        case .not: throw Trouble.undefined
        }
        return try checked(out)
    }
    /// Where it is a known number, it is that one: the sine of 180° is 0.
    private func circle(_ function: Function, _ a: Value) throws -> Value {
        let degrees: Double
        if usesDegrees { degrees = a.remainder(Value(360)).double } else {
            let turns = a.double / .pi * 180, whole = (turns / 15).rounded() * 15
            // Only if it is as near as such a number can be.
            degrees = abs(turns - whole) <= 1e-13 * max(1, abs(turns)) ? whole - (whole / 360).rounded(.down) * 360 : .nan
        }
        let half = Value.exact(Decimal(string: "0.5")!)
        func sine(_ d: Double) -> Value? {
            switch d < 0 ? d + 360 : d >= 360 ? d - 360 : d {
            case 0, 180: .zero
            case 90: Value(1)
            case 270: Value(-1)
            case 30, 150: half
            case 210, 330: -half
            default: nil
            }
        }
        let radians = usesDegrees ? degrees * .pi / 180 : a.double
        switch function {
        case .sin: return sine(degrees) ?? Value(Foundation.sin(radians)).tidied
        case .cos: return sine(degrees + 90) ?? Value(Foundation.cos(radians)).tidied
        default:
            if [90, 270].contains(degrees) { throw Trouble.undefined }
            if [0, 180].contains(degrees) { return .zero }
            if [45, 225].contains(degrees) { return Value(1) }
            if [135, 315].contains(degrees) { return Value(-1) }
            return Value(Foundation.tan(radians)).tidied
        }
    }
}

/// Whole numbers of so many bits, which start again from the other end.
struct Bits: Arithmetic {
    var width = 64, isSigned = true, base = 10

    var mask: UInt64 { width == 64 ? .max : (1 << UInt64(width)) - 1 }
    func cut(_ bits: UInt64) -> UInt64 { bits & mask }
    func signed(_ bits: UInt64) -> Int64 { let shift = 64 - width; return Int64(bitPattern: bits << UInt64(shift)) >> Int64(shift) }
    func read(_ token: Token) throws -> UInt64 {
        switch token {
        case .number(let text): return cut(UInt64(text, radix: base) ?? 0)
        case .bits(let bits): return cut(bits)
        case .value(let value, _):
            let d = value.double.rounded(.towardZero)
            guard abs(d) < 1.8e19 else { throw Trouble.large }
            return cut(d < 0 ? UInt64(bitPattern: Int64(max(d, -9.2e18))) : value.whole.map { UInt64($0) } ?? UInt64(d))
        default: throw Trouble.incomplete
        }
    }
    func negate(_ a: UInt64) -> UInt64 { cut(0 &- a) }
    func apply(_ op: Operator, _ a: UInt64, _ b: UInt64) throws -> UInt64 {
        switch op {
        case .add: return cut(a &+ b)
        case .subtract: return cut(a &- b)
        case .multiply: return cut(a &* b)
        case .divide, .remainder:
            if b == 0 { throw Trouble.zero }
            if !isSigned { return op == .divide ? a / b : a % b }
            let (x, y) = (signed(a), signed(b))
            return cut(UInt64(bitPattern: op == .divide ? x.dividedReportingOverflow(by: y).partialValue : x.remainderReportingOverflow(dividingBy: y).partialValue))
        case .and: return a & b
        case .or: return a | b
        case .xor: return a ^ b
        case .nor: return cut(~(a | b))
        case .shiftLeft: return b >= UInt64(width) ? 0 : cut(a << b)
        case .shiftRight:
            if isSigned { return cut(UInt64(bitPattern: signed(a) >> Int64(min(b, 63)))) }
            return b >= UInt64(width) ? 0 : a >> b
        default: throw Trouble.undefined
        }
    }
    func apply(_ function: Function, _ a: UInt64) throws -> UInt64 {
        guard function == .not else { throw Trouble.undefined }
        return cut(~a)
    }
    func apply(_ ending: Ending, _ a: UInt64) throws -> UInt64 { throw Trouble.undefined }

    func rotated(_ a: UInt64, left: Bool) -> UInt64 {
        let last = UInt64(width - 1)
        return left ? cut(a << 1) | a >> last : a >> 1 | (a & 1) << last
    }
    /// The bytes, or pairs of them, in the other order.
    func flipped(_ a: UInt64, by size: Int) -> UInt64 {
        guard width > size else { return a }
        let part: UInt64 = (1 << UInt64(size)) - 1
        return stride(from: 0, to: width, by: size).reduce(0) { $0 << UInt64(size) | a >> UInt64($1) & part }
    }
    func text(_ bits: UInt64, isGrouped: Bool = true) -> String {
        if base == 10 { return Writing.typed(isSigned ? "\(signed(bits))" : "\(bits)", isGrouped: isGrouped) }
        let digits = String(bits, radix: base).uppercased()
        return isGrouped ? Self.grouped(digits, base) : digits
    }
    static func grouped(_ digits: String, _ base: Int) -> String {
        let size = base == 8 ? 3 : 4
        var out = "", rest = digits
        while rest.count > size { out = " " + rest.suffix(size) + out; rest.removeLast(size) }
        return rest + out
    }
}
