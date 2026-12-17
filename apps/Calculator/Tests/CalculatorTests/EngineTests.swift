import Foundation
import Testing
@testable import Calculator

/// Types as on the keyboard: letters stand for the keys that have no sign of their own.
private func keys(_ text: String) -> [Key] {
    text.compactMap { c -> Key? in
        switch c {
        case " ": nil
        case "0"..."9": .digit(Int(String(c))!)
        case "A"..."F": .digit(Int(String(c), radix: 16)!)
        case ".": .point
        case "+": .op(.add)
        case "-": .op(.subtract)
        case "*": .op(.multiply)
        case "/": .op(.divide)
        case "^": .op(.power)
        case "m": .op(.remainder)
        case "&": .op(.and)
        case "|": .op(.or)
        case "x": .op(.xor)
        case "r": .op(.root)
        case "(": .open
        case ")": .close
        case "%": .ending(.percent)
        case "!": .ending(.factorial)
        case "²": .ending(.square)
        case "i": .ending(.inverse)
        case "n": .sign
        case "e": .exponent
        case "p": .pi
        case "s": .function(.sin)
        case "c": .function(.cos)
        case "t": .function(.tan)
        case "q": .function(.sqrt)
        case "l": .function(.ln)
        case "L": .function(.log)
        case "T": .raise("10")
        case "=": .equals
        case "<": .delete
        case "~": .function(.not)
        default: nil
        }
    }
}
private func engine(_ text: String, _ mode: Mode = .scientific, _ setUp: (Engine) -> Void = { _ in }) -> Engine {
    Writing.locale = Locale(identifier: "en_US")
    let engine = Engine()
    engine.mode = mode
    setUp(engine)
    keys(text).forEach(engine.press)
    return engine
}
private func result(_ text: String, _ mode: Mode = .scientific) -> String { engine(text + "=", mode).main }

@Suite(.serialized) struct EngineTests {
    @Test func exact() {
        #expect(result("0.1+0.2") == "0.3")
        #expect(result("0.1+0.2-0.3") == "0")
        #expect(result("1/3*3") == "1")
        #expect(result("1/3") == "0.333333333333333")
        #expect(result("2/3") == "0.666666666666667")
        #expect(result("2^64") == "18,446,744,073,709,551,616")
        #expect(result("1234567.891*2") == "2,469,135.782")
        #expect(result("2q*2q-2") == "0")
        #expect(result("2.25q") == "1.5")
        #expect(result("144q") == "12")
        #expect(result("27r3") == "3")
        #expect(result("8nr3") == "−2")
        #expect(result("1/7*7-1") == "0")
        #expect(result("999999999999999+1") == "1,000,000,000,000,000")
    }
    @Test func order() {
        #expect(result("2+3*4") == "14")
        #expect(result("(2+3)*4") == "20")
        #expect(result("2^3^2") == "512")
        #expect(result("10-4-3") == "3")
        #expect(result("100/10/5") == "2")
        #expect(result("3n²") == "9")
        #expect(result("3n^2") == "9")
        #expect(result("5*-3") == "−15")
        #expect(result("2^-1") == "0.5")
        #expect(result("2(3+4") == "14")
        #expect(result("7m4") == "3")
        #expect(result("5+") == "5")
    }
    @Test func percent() {
        #expect(result("200+10%") == "220")
        #expect(result("200-25%") == "150")
        #expect(result("200*10%") == "20")
        #expect(result("50%") == "0.5")
        #expect(result("100+10%+10%") == "121")
    }
    @Test func functions() {
        #expect(result("30s") == "0.5")
        #expect(result("s30") == "0.5")
        #expect(result("180s") == "0")
        #expect(result("60c") == "0.5")
        #expect(result("45t") == "1")
        #expect(result("90t") == "Not defined")
        #expect(result("750s") == "0.5")
        #expect(result("1000L") == "3")
        #expect(result("0l") == "Not defined")
        #expect(result("5!") == "120")
        #expect(result("25!") == "1.55112100433E25")
        #expect(result("20!") == "2,432,902,008,176,640,000")
        #expect(result("100!") == "9.33262154439E157")
        #expect(result("171!") == "Too large")
        #expect(result("4i") == "0.25")
        #expect(result("3T") == "1,000")
        #expect(result("T3") == "1,000")
        #expect(result("1nq") == "Not defined")
        let radians = engine("ps=") { $0.numbers.usesDegrees = false }
        #expect(radians.main == "0")
        #expect(engine("p/2=s=") { $0.numbers.usesDegrees = false }.main == "1")
    }
    @Test func typing() {
        #expect(engine("1234.50").main == "1,234.50")
        #expect(engine("007").main == "7")
        #expect(engine("1..5").main == "1.5")
        #expect(engine(".5").main == "0.5")
        #expect(engine("5+*3").main == "5 × 3")
        #expect(engine("5*-").main == "5 × −")
        #expect(engine("5*-+3").main == "5 + 3")
        #expect(engine("-5").main == "−5")
        #expect(engine("12n").main == "−12")
        #expect(engine("12nn").main == "12")
        #expect(engine("12<").main == "1")
        #expect(engine("1<").main == "0")
        #expect(engine("1.5e3=").main == "1,500")
        #expect(engine("1.5e-3=").main == "0.0015")
        #expect(engine("30s").main == "sin(30)")
        #expect(engine("2p=").above == "2 × π")
        #expect(engine("3n²").main == "(−3)²")
    }
    @Test func goingOn() {
        #expect(engine("5+3=+2=").main == "10")
        #expect(engine("5+3==").main == "11")
        #expect(engine("5+3===").main == "14")
        #expect(engine("5+3=2").main == "2")
        #expect(engine("5+3=<").main == "5 + 3")
        #expect(engine("2*3+4==").main == "14")
        #expect(engine("5-8=²=").main == "9")
        #expect(engine("8/0=").main == "Cannot divide by zero")
        #expect(engine("8/0=<<2=").main == "4")
        #expect(engine("8/0=7").main == "7")
        let e = engine("5+3")
        e.undo(); e.undo()
        #expect(e.main == "5")
        e.redo()
        #expect(e.main == "5 + ")
    }
    @Test func historyAndMemory() {
        Writing.locale = Locale(identifier: "en_US")
        let e = Engine()
        var all: [Entry] = []
        e.onResult = { all.append($0) }
        keys("5+3=7=2*4=").forEach(e.press)
        #expect(all.map(\.formula) == ["5 + 3", "2 × 4"] && all.map(\.result) == ["8", "8"])
        e.press(.memoryAdd); keys("2").forEach(e.press); e.press(.memorySubtract); keys("9").forEach(e.press); e.press(.clear); e.press(.memoryRead)
        #expect(e.main == "6")
        e.press(.memoryClear)
        #expect(e.memory == nil)
    }
    @Test func programmer() {
        func bits(_ text: String, base: Int = 10, width: Int = 64, isSigned: Bool = true) -> String {
            engine(text, .programmer) { $0.setBits { ($0.base, $0.width, $0.isSigned) = (base, width, isSigned) } }.main
        }
        #expect(bits("255") == "255")
        #expect(bits("DEADBEEF", base: 16) == "DEAD BEEF")
        #expect(bits("F0&3C=", base: 16) == "30")
        #expect(bits("6x3=") == "5")
        #expect(bits("7/2=") == "3")
        #expect(bits("0~=", width: 8) == "−1")
        #expect(bits("0~=", width: 8, isSigned: false) == "255")
        #expect(bits("200", width: 8) == "20")
        #expect(bits("127+1=", width: 8) == "−128")
        #expect(bits("1|2*4=") == "9")
        let e = engine("255", .programmer)
        e.setBits { $0.base = 16 }
        #expect(e.main == "FF")
        e.press(.flipBytes)
        #expect(e.main == "FF00 0000 0000 0000")
        e.press(.rotateLeft)
        #expect(e.main == "FE00 0000 0000 0001")
        e.setBits { $0.base = 2; $0.width = 8 }
        #expect(e.main == "1")
        e.flip(bit: 7)
        #expect(e.main == "1000 0001")
        e.mode = .basic
        #expect(e.main == "−127")
    }
    @Test func regions() {
        let e = engine("1234567.5")
        Writing.locale = Locale(identifier: "de_DE")
        #expect(e.main == "1.234.567,5")
        #expect(e.copied == "1234567,5")
        #expect(e.paste("1.000,25") && e.main == "1.000,25")
        Writing.locale = Locale(identifier: "en_IN")
        #expect(Writing.text(Value(12345678)) == "1,23,45,678")
        Writing.locale = Locale(identifier: "en_US")
        #expect(e.paste("$5") == false)
        #expect(e.paste("-1,000") && e.main == "−1,000")
        // A number of decimal places, as the View menu sets it.
        Writing.places = 2
        #expect(Writing.text(Value(1234)) == "1,234.00" && Writing.text(Value(1)) == "1.00" && engine("2/3=").main == "0.67")
        Writing.places = 0
        #expect(engine("2/3=").main == "1")
        Writing.places = nil
    }
}
