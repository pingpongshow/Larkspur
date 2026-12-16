import Foundation
import LarkspurKit

enum Mode: String, Codable, CaseIterable {
    case basic, scientific, programmer, convert
    var title: String {
        switch self { case .basic: tr("Basic"); case .scientific: tr("Scientific"); case .programmer: tr("Programmer"); case .convert: tr("Convert") }
    }
}

enum Key: Hashable {
    /// 0 to 15, and 255 and 0 twice as one key.
    case digit(Int), twoDigits(String)
    case point, exponent, clear, delete, sign, equals
    case op(Operator), function(Function), ending(Ending), open, close
    /// 10, 2 or e to the power of what there is.
    case raise(String)
    case pi, e, random
    case memoryClear, memoryAdd, memorySubtract, memoryRead
    case second, degrees
    case onesComplement, twosComplement, rotateLeft, rotateRight, shiftLeft, shiftRight, flipBytes, flipWords
}

/// What was worked out, for the history.
struct Entry: Equatable, Codable {
    var formula: String, result: String
    /// What goes on from it.
    var value: Token
    var date = Date()
}

/// The formula being typed, and what comes out. It knows nothing of windows.
final class Engine {
    struct State: Equatable {
        var tokens: [Token] = []
        /// Shown after =. Then `tokens` are what it came from.
        var answer: Token?
        var trouble: Trouble?
        var repeated: [Token] = []
    }
    private(set) var state = State() { didSet { if state != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    var onResult: (Entry) -> Void = { _ in }
    private(set) var memory: Value? { didSet { onChange() } }

    var mode = Mode.basic { didSet { if mode != oldValue { modeChanged(from: oldValue) } } }
    var numbers = Numbers() { didSet { onChange() } }
    private(set) var bits = Bits()
    private var isProgrammer: Bool { mode == .programmer }

    private var undone: [State] = [], done: [State] = []
    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    func undo() { if let last = done.popLast() { undone.append(state); state = last } }
    func redo() { if let next = undone.popLast() { done.append(state); state = next } }
    /// Everything that a key does is one step back.
    private func change(_ edit: (inout State) -> Void) {
        var new = state
        edit(&new)
        guard new != state else { return }
        done.append(state)
        if done.count > 200 { done.removeFirst() }
        undone = []
        state = new
    }

    // MARK: What there is to see

    /// Nothing typed, nothing worked out.
    var isClear: Bool { state.tokens.isEmpty && state.answer == nil && state.trouble == nil }
    /// The large line: the formula, or the result.
    var main: String { state.trouble?.message ?? (state.answer.map(text) ?? (state.tokens.isEmpty ? "0" : formula(state.tokens))) }
    /// The small one above it, once there is a result.
    var above: String { state.answer == nil && state.trouble == nil ? "" : formula(state.tokens) }
    /// Parentheses that still have to be closed.
    var openCount: Int { state.answer == nil ? Self.opens(state.tokens) : 0 }
    private static func opens(_ tokens: [Token]) -> Int { tokens.reduce(0) { $0 + ($1.opens ? 1 : $1 == .close ? -1 : 0) } }

    /// For the clipboard, and the other mode: what is there, worked out.
    var value: Value? { value(asBits: isProgrammer) }
    private func value(asBits: Bool) -> Value? {
        if state.trouble != nil { return nil }
        let tokens = state.answer.map { [$0] } ?? state.tokens
        if tokens.isEmpty { return .zero }
        if asBits { return (try? bits.evaluate(tokens)).map { Value(typed: bits.isSigned ? "\(bits.signed($0))" : "\($0)")! } }
        return try? numbers.evaluate(tokens)
    }
    /// The number at the end, whose bits are shown.
    var lastBits: UInt64 {
        guard state.trouble == nil else { return 0 }
        if let answer = state.answer { return (try? bits.read(answer)) ?? 0 }
        guard let start = Self.operand(state.tokens) else { return 0 }
        return (try? bits.evaluate(Array(state.tokens[start...]))) ?? 0
    }
    /// What the clipboard gets: without groups, so that any program can read it.
    var copied: String {
        if isProgrammer { return bits.text((try? bits.evaluate(state.answer.map { [$0] } ?? state.tokens)) ?? 0, isGrouped: false).replacingOccurrences(of: "−", with: "-") }
        return value.map { Writing.text($0, isGrouped: false).replacingOccurrences(of: "−", with: "-") } ?? ""
    }

    func text(_ token: Token) -> String {
        switch token {
        case .number(let typed): isProgrammer ? (bits.base == 10 ? Writing.typed(typed) : Bits.grouped(typed, bits.base)) : Writing.typed(typed)
        case .value(let value, let name): name ?? (isProgrammer ? bits.text((try? bits.read(token)) ?? 0) : Writing.text(value))
        case .bits(let b): isProgrammer ? bits.text(bits.cut(b)) : Writing.typed("\(b)")
        case .op(let op): op.sign
        case .function(let function): function.sign + "("
        case .open: "("
        case .close: ")"
        case .minus: "−"
        case .ending(let ending): ending.sign
        }
    }
    func formula(_ tokens: [Token]) -> String {
        tokens.enumerated().map { i, token in
            // What is below zero gets parentheses where it would be read wrong.
            if i > 0, case .value(_, nil) = token, case let t = text(token), t.hasPrefix("−") { return "(\(t))" }
            return text(token)
        }.joined()
    }

    // MARK: Keys

    /// Where the last number, or what counts as one, begins. Nil if a sign is last.
    static func operand(_ tokens: [Token]) -> Int? {
        var i = tokens.count - 1
        while i >= 0, case .ending = tokens[i] { i -= 1 }
        guard i >= 0, tokens[i].endsOperand else { return nil }
        if tokens[i] == .close {
            var depth = 0
            while i >= 0 {
                if tokens[i] == .close { depth += 1 } else if tokens[i].opens { depth -= 1 }
                if depth == 0 { break }
                i -= 1
            }
        }
        return i > 0 && tokens[i - 1] == .minus ? i - 1 : max(i, 0)
    }
    /// Goes on from the result, if there is one.
    private func resume(_ s: inout State, keeps: Bool) {
        if let answer = s.answer { s.tokens = keeps ? [answer] : [] }
        if s.trouble != nil, !keeps { s.tokens = [] }
        (s.answer, s.trouble, s.repeated) = (nil, nil, [])
    }
    private func isNegative(_ token: Token) -> Bool { if case .value(let v, _) = token { v.double < 0 } else { false } }
    /// −3 squared is 9, so its sign goes into parentheses with it.
    private func protect(_ tokens: inout [Token]) {
        guard let start = Self.operand(tokens), tokens[start] == .minus || isNegative(tokens[start]) else { return }
        tokens.insert(.open, at: start)
        tokens.append(.close)
    }
    private func append(_ token: Token, to s: inout State) {
        resume(&s, keeps: false)
        if s.tokens.last?.endsOperand == true { s.tokens.append(.op(.multiply)) }
        s.tokens.append(token)
    }

    func press(_ key: Key) {
        switch key {
        case .digit(let n): change { type(String(n, radix: 16).uppercased(), &$0) }
        case .twoDigits(let digits): change { type(digits, &$0) }
        case .point: change { s in
            if s.answer != nil || s.trouble != nil { resume(&s, keeps: false) }
            if case .number(let n)? = s.tokens.last { if !n.contains("."), !n.contains("e") { s.tokens[s.tokens.count - 1] = .number(n + ".") } } else { append(.number("0."), to: &s) }
        }
        case .exponent: change { s in
            guard s.answer == nil, case .number(let n)? = s.tokens.last, !n.contains("e"), Double(n) != 0 else { return }
            s.tokens[s.tokens.count - 1] = .number((n.hasSuffix(".") ? String(n.dropLast()) : n) + "e")
        }
        case .op(let op): change { self.add(op, &$0) }
        case .open: change { append(.open, to: &$0) }
        case .close: change { s in if s.answer == nil, Self.opens(s.tokens) > 0, s.tokens.last?.endsOperand == true { s.tokens.append(.close) } }
        case .function(let function): change { s in
            resume(&s, keeps: true)
            if let start = Self.operand(s.tokens) {
                // Around what is in parentheses already, no second ones.
                if s.tokens[start] == .open, s.tokens.last == .close { s.tokens[start] = .function(function) } else { s.tokens.insert(.function(function), at: start); s.tokens.append(.close) }
            } else { s.tokens.append(.function(function)) }
        }
        case .raise(let base): change { s in
            resume(&s, keeps: true)
            let first: Token = base == "e" ? .value(.e, "e") : .number(base)
            if let start = Self.operand(s.tokens) { s.tokens.insert(contentsOf: [first, .op(.power)], at: start) } else { s.tokens += [first, .op(.power)] }
        }
        case .ending(let ending): change { s in
            resume(&s, keeps: true)
            guard Self.operand(s.tokens) != nil else { return }
            if ending != .percent { protect(&s.tokens) }
            s.tokens.append(.ending(ending))
        }
        case .pi: change { append(.value(.pi, "π"), to: &$0) }
        case .e: change { append(.value(.e, "e"), to: &$0) }
        case .random: change { append(.value(Value(typed: String(format: "%.10f", Double.random(in: 0..<1)))!, nil), to: &$0) }
        case .sign: change(turn)
        case .delete: change(delete)
        case .clear: change { $0 = State() }
        case .equals: work()
        case .memoryClear: memory = nil
        case .memoryRead: if let memory { change { append(.value(memory, nil), to: &$0) } }
        case .memoryAdd: if let value { memory = (memory ?? .zero) + value }
        case .memorySubtract: if let value { memory = (memory ?? .zero) - value }
        case .degrees: numbers.usesDegrees.toggle()
        case .second: break
        case .onesComplement: replace { self.bits.cut(~$0) }
        case .twosComplement: replace { self.bits.negate($0) }
        case .rotateLeft: replace { self.bits.rotated($0, left: true) }
        case .rotateRight: replace { self.bits.rotated($0, left: false) }
        case .shiftLeft: replace { (try? self.bits.apply(.shiftLeft, $0, 1)) ?? $0 }
        case .shiftRight: replace { (try? self.bits.apply(.shiftRight, $0, 1)) ?? $0 }
        case .flipBytes: replace { self.bits.flipped($0, by: 8) }
        case .flipWords: replace { self.bits.flipped($0, by: 16) }
        }
    }

    private func type(_ digits: String, _ s: inout State) {
        if s.answer != nil || s.trouble != nil { resume(&s, keeps: false) }
        guard case .number(let old)? = s.tokens.last else {
            if digits.allSatisfy({ $0 == "0" }) { append(.number("0"), to: &s) } else { append(.number(isProgrammer ? fitting(digits) ?? "0" : digits), to: &s) }
            return
        }
        var new = old == "0" ? digits : old + digits
        if new.allSatisfy({ $0 == "0" }) { new = "0" }
        if isProgrammer { guard let fits = fitting(new) else { return }; new = fits } else {
            let parts = new.split(separator: "e", omittingEmptySubsequences: false)
            guard parts[0].filter(\.isNumber).count <= 30, parts.count < 2 || parts[1].filter(\.isNumber).count <= 3 else { return }
        }
        s.tokens[s.tokens.count - 1] = .number(new)
    }
    /// Nil if it does not fit into so many bits.
    private func fitting(_ digits: String) -> String? {
        guard let value = UInt64(digits, radix: bits.base), value <= (bits.isSigned && bits.base == 10 ? bits.mask >> 1 : bits.mask) else { return nil }
        return digits
    }
    private func add(_ op: Operator, _ s: inout State) {
        // The exponent may be below zero.
        if op == .subtract, s.answer == nil, case .number(let n)? = s.tokens.last, n.hasSuffix("e") { s.tokens[s.tokens.count - 1] = .number(n + "-"); return }
        resume(&s, keeps: true)
        if s.tokens.last?.endsOperand != true {
            let after = s.tokens.last
            switch after {
            case nil:
                if op == .subtract { s.tokens = [.minus]; return }
                s.tokens = [.number("0")]
            case .op(let old)?:
                // 5 × − 3, but 5 + − only changes its mind.
                if op == .subtract, old.strength > Operator.add.strength { s.tokens.append(.minus); return }
                s.tokens.removeLast()
            case .minus?:
                s.tokens.removeLast()
                guard op != .subtract else { return }
                if case .op? = s.tokens.last { s.tokens.removeLast() } else { return }
            default:
                // After an opening parenthesis only a sign.
                if op == .subtract { s.tokens.append(.minus) }
                return
            }
        }
        if op == .power { protect(&s.tokens) }
        s.tokens.append(.op(op))
    }
    private func turn(_ s: inout State) {
        if let answer = s.answer {
            if case .value(let v, _) = answer { s = State(tokens: [.value(-v, nil)]) } else if case .bits(let b) = answer { s = State(tokens: [.bits(bits.negate(b))]) }
            return
        }
        resume(&s, keeps: true)
        if case .number(let n)? = s.tokens.last, let e = n.firstIndex(of: "e") {
            let rest = n[n.index(after: e)...]
            s.tokens[s.tokens.count - 1] = .number(n[...e] + (rest.hasPrefix("-") ? String(rest.dropFirst()) : "-" + rest))
            return
        }
        guard let start = Self.operand(s.tokens) else {
            if s.tokens.last == .minus { s.tokens.removeLast() } else { s.tokens.append(.minus) }
            return
        }
        if s.tokens[start] == .minus { s.tokens.remove(at: start) } else if start == s.tokens.count - 1, case .value(let v, nil) = s.tokens[start] { s.tokens[start] = .value(-v, nil) } else { s.tokens.insert(.minus, at: start) }
    }
    private func delete(_ s: inout State) {
        // First only the result goes, and what it came from can be changed.
        if s.answer != nil || s.trouble != nil { (s.answer, s.trouble, s.repeated) = (nil, nil, []); return }
        guard let last = s.tokens.popLast() else { return }
        if case .number(let n) = last, n.count > 1 { s.tokens.append(.number(String(n.dropLast()))) }
    }
    /// The last number changes at once.
    private func replace(_ work: (UInt64) -> UInt64) {
        guard isProgrammer else { return }
        change { s in
            let new = Token.bits(work(lastBits))
            resume(&s, keeps: true)
            s.tokens.removeSubrange((Self.operand(s.tokens) ?? s.tokens.count)...)
            s.tokens.append(new)
        }
    }
    func flip(bit: Int) { replace { $0 ^ (1 << UInt64(bit)) } }

    private func evaluate(_ tokens: [Token]) throws -> Token { isProgrammer ? .bits(try bits.evaluate(tokens)) : .value(try numbers.evaluate(tokens), nil) }
    private func work() {
        var s = state
        if s.trouble != nil { return }
        if let answer = s.answer {
            // = again does the last step again.
            guard !s.repeated.isEmpty else { return }
            s.tokens = [answer] + s.repeated
        } else {
            while let last = s.tokens.last, !last.endsOperand { s.tokens.removeLast() }
            guard !s.tokens.isEmpty else { return }
            s.tokens += Array(repeating: .close, count: max(0, Self.opens(s.tokens)))
            s.repeated = []
            if let start = Self.operand(s.tokens), start > 0, case .op = s.tokens[start - 1] { s.repeated = Array(s.tokens[(start - 1)...]) }
        }
        do {
            let result = try evaluate(s.tokens)
            (s.answer, s.trouble) = (result, nil)
            // A number by itself is no calculation.
            if s.tokens.count > 1 { onResult(Entry(formula: formula(s.tokens), result: text(result), value: result)) }
        } catch { (s.answer, s.trouble) = (nil, error as? Trouble ?? .undefined) }
        change { $0 = s }
    }

    // MARK: From elsewhere

    /// Puts a number in, such as one from the clipboard or the history.
    func put(_ token: Token) {
        change { s in
            if s.answer == nil, s.trouble == nil, s.tokens.last?.endsOperand == true, let start = Self.operand(s.tokens) { s.tokens.removeSubrange(start...) }
            append(token, to: &s)
        }
    }
    /// Whether the text was a number.
    func paste(_ text: String) -> Bool {
        if isProgrammer {
            var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().filter { !" _".contains($0) }, base = bits.base
            for (prefix, other) in [("0x", 16), ("0b", 2), ("0o", 8), ("#", 16)] where t.hasPrefix(prefix) { t.removeFirst(prefix.count); base = other }
            if base == 10 { t = t.filter { !",.'".contains($0) } }
            if base == 10, t.hasPrefix("-"), let n = Int64(t) { put(.bits(bits.cut(UInt64(bitPattern: n)))); return true }
            guard let n = UInt64(t, radix: base), n <= bits.mask else { return false }
            put(.bits(n))
            return true
        }
        guard let typed = Writing.read(text), let value = Value(typed: typed) else { return false }
        put(value.double < 0 ? .value(value, nil) : .number(typed))
        return true
    }
    func setBits(_ edit: (inout Bits) -> Void) {
        var new = bits
        edit(&new)
        guard new.base != bits.base || new.width != bits.width || new.isSigned != bits.isSigned else { return }
        // What was typed in one base means the same in the other.
        func moved(_ token: Token) -> Token { if case .number = token { .bits(new.cut((try? bits.read(token)) ?? 0)) } else if case .bits(let b) = token { .bits(new.cut(b)) } else { token } }
        var s = state
        (s.tokens, s.repeated) = (s.tokens.map(moved), s.repeated.map(moved))
        if let answer = s.answer { s.answer = moved(answer) }
        bits = new
        (done, undone) = ([], [])
        state = s
        onChange()
    }
    private func modeChanged(from old: Mode) {
        defer { onChange() }
        // A formula goes along where the same keys are there; between numbers and bits only the number.
        guard old == .programmer || mode == .programmer || mode == .convert || (old == .scientific && mode == .basic) else { return }
        let value = isClear ? nil : value(asBits: old == .programmer)
        (done, undone) = ([], [])
        state = State()
        guard let value, !value.isZero else { return }
        if mode == .programmer { if let b = try? bits.read(.value(value, nil)) { state = State(tokens: [.bits(b)]) } } else { state = State(tokens: [.value(value, nil)]) }
    }
}
