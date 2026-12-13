import Foundation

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

    private struct Measure { var unit: Dimension, name: String, words: [String], other: String? = nil }
    /// Foundation's own are rounded, so that a thousand miles are four meters short.
    private static func exact<U: Dimension>(_: U.Type, _ size: Double) -> U { U(symbol: "", converter: UnitConverterLinear(coefficient: size)) }
    private static let measures: [Measure] = [
        .init(unit: UnitLength.kilometers, name: "km", words: ["km", "kilometer", "kilometers", "kilometre", "kilometres"], other: "mi"),
        .init(unit: UnitLength.meters, name: "m", words: ["m", "meter", "meters", "metre", "metres"], other: "ft"),
        .init(unit: UnitLength.centimeters, name: "cm", words: ["cm", "centimeter", "centimeters", "centimetre", "centimetres"], other: "in"),
        .init(unit: UnitLength.millimeters, name: "mm", words: ["mm", "millimeter", "millimeters", "millimetre", "millimetres"], other: "in"),
        .init(unit: exact(UnitLength.self, 1609.344), name: "mi", words: ["mi", "mile", "miles"], other: "km"), .init(unit: UnitLength.yards, name: "yd", words: ["yd", "yard", "yards"], other: "m"),
        .init(unit: UnitLength.feet, name: "ft", words: ["ft", "foot", "feet", "'"], other: "m"), .init(unit: UnitLength.inches, name: "in", words: ["in", "inch", "inches", "\""], other: "cm"),
        .init(unit: UnitLength.nauticalMiles, name: "nmi", words: ["nmi", "nautical miles"], other: "km"), .init(unit: UnitLength.lightyears, name: "ly", words: ["ly", "light years", "lightyears"], other: "km"),
        .init(unit: UnitMass.kilograms, name: "kg", words: ["kg", "kilo", "kilos", "kilogram", "kilograms"], other: "lb"), .init(unit: UnitMass.grams, name: "g", words: ["g", "gram", "grams"], other: "oz"),
        .init(unit: UnitMass.milligrams, name: "mg", words: ["mg", "milligram", "milligrams"]), .init(unit: UnitMass.metricTons, name: "t", words: ["t", "ton", "tons", "tonne", "tonnes"], other: "lb"),
        .init(unit: exact(UnitMass.self, 0.45359237), name: "lb", words: ["lb", "lbs", "pound", "pounds"], other: "kg"), .init(unit: exact(UnitMass.self, 0.028349523125), name: "oz", words: ["oz", "ounce", "ounces"], other: "g"),
        .init(unit: exact(UnitMass.self, 6.35029318), name: "st", words: ["st", "stone", "stones"], other: "kg"),
        .init(unit: UnitTemperature.celsius, name: "°C", words: ["°c", "c", "celsius"], other: "°f"), .init(unit: UnitTemperature.fahrenheit, name: "°F", words: ["°f", "f", "fahrenheit"], other: "°c"),
        .init(unit: UnitTemperature.kelvin, name: "K", words: ["k", "kelvin"], other: "°c"),
        .init(unit: UnitVolume.liters, name: "L", words: ["l", "liter", "liters", "litre", "litres"], other: "gal"), .init(unit: UnitVolume.milliliters, name: "mL", words: ["ml", "milliliter", "milliliters", "millilitres"], other: "fl oz"),
        .init(unit: exact(UnitVolume.self, 3.785411784), name: "gal", words: ["gal", "gallon", "gallons"], other: "l"), .init(unit: exact(UnitVolume.self, 0.473176473), name: "pt", words: ["pt", "pint", "pints"], other: "ml"),
        .init(unit: exact(UnitVolume.self, 0.2365882365), name: "cups", words: ["cup", "cups"], other: "ml"), .init(unit: exact(UnitVolume.self, 0.0295735295625), name: "fl oz", words: ["fl oz", "floz", "fluid ounces"], other: "ml"),
        .init(unit: exact(UnitVolume.self, 0.01478676478125), name: "tbsp", words: ["tbsp", "tablespoon", "tablespoons"], other: "ml"), .init(unit: exact(UnitVolume.self, 0.00492892159375), name: "tsp", words: ["tsp", "teaspoon", "teaspoons"], other: "ml"),
        .init(unit: exact(UnitSpeed.self, 1 / 3.6), name: "km/h", words: ["km/h", "kmh", "kph"], other: "mph"), .init(unit: exact(UnitSpeed.self, 0.44704), name: "mph", words: ["mph", "mi/h"], other: "km/h"),
        .init(unit: UnitSpeed.metersPerSecond, name: "m/s", words: ["m/s"], other: "km/h"), .init(unit: exact(UnitSpeed.self, 1852.0 / 3600), name: "kn", words: ["kn", "knot", "knots"], other: "km/h"),
        .init(unit: UnitArea.squareMeters, name: "m²", words: ["m²", "m2", "sqm", "square meters", "square metres"], other: "ft²"), .init(unit: exact(UnitArea.self, 0.09290304), name: "ft²", words: ["ft²", "ft2", "sqft", "square feet"], other: "m²"),
        .init(unit: UnitArea.squareKilometers, name: "km²", words: ["km²", "km2"], other: "mi²"), .init(unit: exact(UnitArea.self, 2589988.110336), name: "mi²", words: ["mi²", "mi2"], other: "km²"),
        .init(unit: UnitArea.hectares, name: "ha", words: ["ha", "hectare", "hectares"], other: "acres"), .init(unit: exact(UnitArea.self, 4046.8564224), name: "acres", words: ["acre", "acres"], other: "ha"),
        .init(unit: UnitDuration.seconds, name: "s", words: ["s", "sec", "second", "seconds"]), .init(unit: UnitDuration.minutes, name: "min", words: ["min", "mins", "minute", "minutes"]),
        .init(unit: UnitDuration.hours, name: "h", words: ["h", "hr", "hrs", "hour", "hours"]),
        .init(unit: UnitEnergy.kilocalories, name: "kcal", words: ["kcal", "calories"], other: "kj"), .init(unit: UnitEnergy.kilojoules, name: "kJ", words: ["kj", "kilojoules"], other: "kcal"),
        .init(unit: UnitEnergy.kilowattHours, name: "kWh", words: ["kwh"], other: "kj"), .init(unit: UnitPower.kilowatts, name: "kW", words: ["kw", "kilowatts"], other: "hp"), .init(unit: exact(UnitPower.self, 745.69987158227), name: "hp", words: ["hp", "horsepower"], other: "kw"),
        .init(unit: UnitPressure.bars, name: "bar", words: ["bar", "bars"], other: "psi"), .init(unit: exact(UnitPressure.self, 6894.757293168), name: "psi", words: ["psi"], other: "bar"),
        .init(unit: UnitInformationStorage.kilobytes, name: "kB", words: ["kb", "kilobytes"]), .init(unit: UnitInformationStorage.megabytes, name: "MB", words: ["mb", "megabytes"]),
        .init(unit: UnitInformationStorage.gigabytes, name: "GB", words: ["gb", "gigabytes"]), .init(unit: UnitInformationStorage.terabytes, name: "TB", words: ["tb", "terabytes"]),
        .init(unit: UnitInformationStorage.mebibytes, name: "MiB", words: ["mib"]), .init(unit: UnitInformationStorage.gibibytes, name: "GiB", words: ["gib"]),
    ]
    private static func measure(_ word: String) -> Measure? { measures.first { $0.words.contains(word) } }

    private static func convert(_ text: String, _ locale: Locale) -> Answer? {
        let lower = text.lowercased()
        var source = lower, target: Measure?
        for link in [" in ", " to ", " into ", " as ", " = "] {
            // From the end: in "5 in in cm" the first one is the unit.
            guard let range = lower.range(of: link, options: .backwards) else { continue }
            target = measure(lower[range.upperBound...].trimmingCharacters(in: .whitespaces))
            if target != nil { source = String(lower[..<range.lowerBound]).trimmingCharacters(in: .whitespaces); break }
        }
        // The longest name first, so that "fl oz" is not "oz".
        let names = measures.flatMap { measure in measure.words.map { ($0, measure) } }.filter { source.hasSuffix($0.0) }.sorted { $0.0.count > $1.0.count }
        for (word, from) in names {
            let amount = source.dropLast(word.count).trimmingCharacters(in: .whitespaces)
            // A single letter may be anything, unless one asks for a unit.
            guard amount.last?.isLetter != true, target != nil || word.count > 1 else { continue }
            var sum = Sum(amount, locale)
            guard let value = sum.whole(), let to = target ?? from.other.flatMap(measure), type(of: to.unit) == type(of: from.unit), to.name != from.name else { continue }
            let result = Measurement(value: value, unit: from.unit).converted(to: to.unit).value
            return Answer(question: "\(write(value, locale)) \(from.name)", result: "\(write(result, locale, digits: 6)) \(to.name)")
        }
        return nil
    }
}
