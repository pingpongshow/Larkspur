import Foundation
import LarkspurKit

/// What can be measured, for the search and the Calculator. Foundation's own units
/// are rounded, so that a thousand miles are four meters short; these are exact
/// wherever the unit itself is defined by a number.
public struct MeasuringUnit: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case length, area, volume, weight, temperature, speed, time, angle, data, energy, power, pressure, force, fuel
        public var title: String {
            switch self {
            case .length: tr("Length")
            case .area: tr("Area")
            case .volume: tr("Volume")
            case .weight: tr("Weight")
            case .temperature: tr("Temperature")
            case .speed: tr("Speed")
            case .time: tr("Time")
            case .angle: tr("Angle")
            case .data: tr("Data")
            case .energy: tr("Energy")
            case .power: tr("Power")
            case .pressure: tr("Pressure")
            case .force: tr("Force")
            case .fuel: tr("Fuel Consumption")
            }
        }
        public var units: [MeasuringUnit] { MeasuringUnit.all.filter { $0.kind == self } }
    }
    public let kind: Kind
    /// Short and full, such as "km" and "Kilometers".
    public let symbol: String, name: String
    /// What people type for it, in small letters. One that may mean too much has none.
    public let words: [String]
    /// The symbol of what one mostly wants instead.
    public let usual: String?
    /// How much of the kind's first measure one of it is, and where it starts.
    private let size: Double, start: Double
    /// Less is more: miles per gallon against liters per 100 km.
    private let isInverse: Bool

    private init(_ kind: Kind, _ symbol: String, _ name: String, _ size: Double, start: Double = 0, isInverse: Bool = false, to usual: String? = nil, _ words: [String] = []) {
        (self.kind, self.symbol, self.name, self.size, self.start, self.isInverse, self.usual, self.words) = (kind, symbol, name, size, start, isInverse, usual, words)
    }

    public func convert(_ value: Double, to other: MeasuringUnit) -> Double {
        if other == self { return value }
        // At once, so that a factor of a thousand stays one.
        if !isInverse, !other.isInverse, start == 0, other.start == 0 { return size >= other.size ? value * (size / other.size) : value / (other.size / size) }
        let base = isInverse ? size / value : value * size + start
        return other.isInverse ? other.size / base : (base - other.start) / other.size
    }
    public static func named(_ word: String) -> MeasuringUnit? { all.first { $0.words.contains(word) } }
    public static func of(_ kind: Kind, _ symbol: String) -> MeasuringUnit? { all.first { $0.kind == kind && $0.symbol == symbol } }

    public static let all: [MeasuringUnit] = [
        .init(.length, "km", tr("Kilometers"), 1000, to: "mi", ["km", "kilometer", "kilometers", "kilometre", "kilometres"]),
        .init(.length, "m", tr("Meters"), 1, to: "ft", ["m", "meter", "meters", "metre", "metres"]),
        .init(.length, "cm", tr("Centimeters"), 0.01, to: "in", ["cm", "centimeter", "centimeters", "centimetre", "centimetres"]),
        .init(.length, "mm", tr("Millimeters"), 0.001, to: "in", ["mm", "millimeter", "millimeters", "millimetre", "millimetres"]),
        .init(.length, "µm", tr("Micrometers"), 1e-6, to: "mm", ["µm", "um", "micrometers", "micrometer", "microns"]),
        .init(.length, "nm", tr("Nanometers"), 1e-9, to: "µm", ["nm", "nanometer", "nanometers"]),
        .init(.length, "mi", tr("Miles"), 1609.344, to: "km", ["mi", "mile", "miles"]),
        .init(.length, "yd", tr("Yards"), 0.9144, to: "m", ["yd", "yard", "yards"]),
        .init(.length, "ft", tr("Feet"), 0.3048, to: "m", ["ft", "foot", "feet", "'"]),
        .init(.length, "in", tr("Inches"), 0.0254, to: "cm", ["in", "inch", "inches", "\""]),
        .init(.length, "nmi", tr("Nautical Miles"), 1852, to: "km", ["nmi", "nautical miles"]),
        .init(.length, "au", tr("Astronomical Units"), 149_597_870_700, to: "km", ["au", "astronomical units"]),
        .init(.length, "ly", tr("Light Years"), 9_460_730_472_580_800, to: "km", ["ly", "light years", "lightyears"]),
        .init(.area, "m²", tr("Square Meters"), 1, to: "ft²", ["m²", "m2", "sqm", "square meters", "square metres"]),
        .init(.area, "km²", tr("Square Kilometers"), 1e6, to: "mi²", ["km²", "km2"]),
        .init(.area, "cm²", tr("Square Centimeters"), 1e-4, to: "in²", ["cm²", "cm2"]),
        .init(.area, "ha", tr("Hectares"), 10000, to: "acres", ["ha", "hectare", "hectares"]),
        .init(.area, "acres", tr("Acres"), 4046.8564224, to: "ha", ["acre", "acres"]),
        .init(.area, "mi²", tr("Square Miles"), 2_589_988.110336, to: "km²", ["mi²", "mi2"]),
        .init(.area, "yd²", tr("Square Yards"), 0.83612736, to: "m²", ["yd²", "yd2"]),
        .init(.area, "ft²", tr("Square Feet"), 0.09290304, to: "m²", ["ft²", "ft2", "sqft", "square feet"]),
        .init(.area, "in²", tr("Square Inches"), 0.00064516, to: "cm²", ["in²", "in2"]),
        .init(.volume, "L", tr("Liters"), 1, to: "gal", ["l", "liter", "liters", "litre", "litres"]),
        .init(.volume, "mL", tr("Milliliters"), 0.001, to: "fl oz", ["ml", "milliliter", "milliliters", "millilitres"]),
        .init(.volume, "m³", tr("Cubic Meters"), 1000, to: "L", ["m³", "m3", "cubic meters", "cubic metres"]),
        .init(.volume, "gal", tr("Gallons"), 3.785411784, to: "L", ["gal", "gallon", "gallons"]),
        .init(.volume, "qt", tr("Quarts"), 0.946352946, to: "L", ["qt", "quart", "quarts"]),
        .init(.volume, "pt", tr("Pints"), 0.473176473, to: "mL", ["pt", "pint", "pints"]),
        .init(.volume, "cups", tr("Cups"), 0.2365882365, to: "mL", ["cup", "cups"]),
        .init(.volume, "fl oz", tr("Fluid Ounces"), 0.0295735295625, to: "mL", ["fl oz", "floz", "fluid ounces"]),
        .init(.volume, "tbsp", tr("Tablespoons"), 0.01478676478125, to: "mL", ["tbsp", "tablespoon", "tablespoons"]),
        .init(.volume, "tsp", tr("Teaspoons"), 0.00492892159375, to: "mL", ["tsp", "teaspoon", "teaspoons"]),
        .init(.volume, "imp gal", tr("Imperial Gallons"), 4.54609, to: "L", ["imp gal", "imperial gallons"]),
        .init(.volume, "imp pt", tr("Imperial Pints"), 0.56826125, to: "mL", ["imp pt", "imperial pints"]),
        .init(.volume, "ft³", tr("Cubic Feet"), 28.316846592, to: "L", ["ft³", "ft3", "cubic feet"]),
        .init(.weight, "kg", tr("Kilograms"), 1, to: "lb", ["kg", "kilo", "kilos", "kilogram", "kilograms"]),
        .init(.weight, "g", tr("Grams"), 0.001, to: "oz", ["g", "gram", "grams"]),
        .init(.weight, "mg", tr("Milligrams"), 1e-6, ["mg", "milligram", "milligrams"]),
        .init(.weight, "t", tr("Metric Tons"), 1000, to: "lb", ["t", "ton", "tons", "tonne", "tonnes"]),
        .init(.weight, "lb", tr("Pounds"), 0.45359237, to: "kg", ["lb", "lbs", "pound", "pounds"]),
        .init(.weight, "oz", tr("Ounces"), 0.028349523125, to: "g", ["oz", "ounce", "ounces"]),
        .init(.weight, "st", tr("Stones"), 6.35029318, to: "kg", ["st", "stone", "stones"]),
        .init(.weight, "US t", tr("Short Tons"), 907.18474, to: "t", ["short tons"]),
        .init(.weight, "ct", tr("Carats"), 0.0002, to: "g", ["ct", "carat", "carats"]),
        .init(.temperature, "°C", tr("Celsius"), 1, start: 273.15, to: "°F", ["°c", "c", "celsius"]),
        .init(.temperature, "°F", tr("Fahrenheit"), 5.0 / 9, start: 273.15 - 32 * 5.0 / 9, to: "°C", ["°f", "f", "fahrenheit"]),
        .init(.temperature, "K", tr("Kelvin"), 1, to: "°C", ["k", "kelvin"]),
        .init(.speed, "km/h", tr("Kilometers per Hour"), 1 / 3.6, to: "mph", ["km/h", "kmh", "kph"]),
        .init(.speed, "mph", tr("Miles per Hour"), 0.44704, to: "km/h", ["mph", "mi/h"]),
        .init(.speed, "m/s", tr("Meters per Second"), 1, to: "km/h", ["m/s"]),
        .init(.speed, "ft/s", tr("Feet per Second"), 0.3048, to: "m/s", ["ft/s"]),
        .init(.speed, "kn", tr("Knots"), 1852.0 / 3600, to: "km/h", ["kn", "knot", "knots"]),
        .init(.time, "ms", tr("Milliseconds"), 0.001, ["ms", "millisecond", "milliseconds"]),
        .init(.time, "s", tr("Seconds"), 1, ["s", "sec", "second", "seconds"]),
        .init(.time, "min", tr("Minutes"), 60, ["min", "mins", "minute", "minutes"]),
        .init(.time, "h", tr("Hours"), 3600, ["h", "hr", "hrs", "hour", "hours"]),
        .init(.time, "d", tr("Days"), 86400, ["d", "day", "days"]),
        .init(.time, "wk", tr("Weeks"), 604_800, ["wk", "week", "weeks"]),
        .init(.time, "yr", tr("Years"), 31_557_600, ["yr", "year", "years"]),
        .init(.angle, "°", tr("Degrees"), 1, to: "rad", ["°", "deg", "degree", "degrees"]),
        .init(.angle, "rad", tr("Radians"), 180 / Double.pi, to: "°", ["rad", "radian", "radians"]),
        .init(.angle, "gon", tr("Gradians"), 0.9, to: "°", ["gon", "gradian", "gradians"]),
        .init(.angle, "turns", tr("Turns"), 360, to: "°", ["turn", "turns"]),
        .init(.data, "B", tr("Bytes"), 1, ["byte", "bytes"]),
        .init(.data, "kB", tr("Kilobytes"), 1e3, ["kb", "kilobyte", "kilobytes"]),
        .init(.data, "MB", tr("Megabytes"), 1e6, ["mb", "megabyte", "megabytes"]),
        .init(.data, "GB", tr("Gigabytes"), 1e9, ["gb", "gigabyte", "gigabytes"]),
        .init(.data, "TB", tr("Terabytes"), 1e12, ["tb", "terabyte", "terabytes"]),
        .init(.data, "KiB", tr("Kibibytes"), 1024, ["kib"]),
        .init(.data, "MiB", tr("Mebibytes"), 1_048_576, ["mib"]),
        .init(.data, "GiB", tr("Gibibytes"), 1_073_741_824, ["gib"]),
        .init(.data, "TiB", tr("Tebibytes"), 1_099_511_627_776, ["tib"]),
        .init(.data, "bit", tr("Bits"), 0.125, ["bit", "bits"]),
        .init(.data, "Mbit", tr("Megabits"), 125_000, ["mbit", "megabit", "megabits"]),
        .init(.data, "Gbit", tr("Gigabits"), 125_000_000, ["gbit", "gigabit", "gigabits"]),
        .init(.energy, "kcal", tr("Kilocalories"), 4184, to: "kJ", ["kcal", "calories"]),
        .init(.energy, "kJ", tr("Kilojoules"), 1000, to: "kcal", ["kj", "kilojoules"]),
        .init(.energy, "J", tr("Joules"), 1, to: "kcal", ["joule", "joules"]),
        .init(.energy, "kWh", tr("Kilowatt Hours"), 3_600_000, to: "kJ", ["kwh"]),
        .init(.energy, "BTU", tr("British Thermal Units"), 1055.05585262, to: "kJ", ["btu"]),
        .init(.energy, "eV", tr("Electronvolts"), 1.602176634e-19, to: "J", ["ev"]),
        .init(.power, "kW", tr("Kilowatts"), 1000, to: "hp", ["kw", "kilowatts"]),
        .init(.power, "W", tr("Watts"), 1, to: "hp", ["watt", "watts"]),
        .init(.power, "MW", tr("Megawatts"), 1e6, to: "kW", ["megawatts"]),
        .init(.power, "hp", tr("Horsepower"), 745.69987158227, to: "kW", ["hp", "horsepower"]),
        .init(.power, "PS", tr("Metric Horsepower"), 735.49875, to: "kW", ["ps"]),
        .init(.pressure, "bar", tr("Bars"), 100_000, to: "psi", ["bar", "bars"]),
        .init(.pressure, "psi", tr("Pounds per Square Inch"), 6894.757293168, to: "bar", ["psi"]),
        .init(.pressure, "hPa", tr("Hectopascals"), 100, to: "mmHg", ["hpa", "mbar"]),
        .init(.pressure, "kPa", tr("Kilopascals"), 1000, to: "psi", ["kpa"]),
        .init(.pressure, "atm", tr("Atmospheres"), 101_325, to: "bar", ["atm"]),
        .init(.pressure, "mmHg", tr("Millimeters of Mercury"), 133.322387415, to: "hPa", ["mmhg"]),
        .init(.force, "N", tr("Newtons"), 1, to: "lbf", ["newton", "newtons"]),
        .init(.force, "kN", tr("Kilonewtons"), 1000, to: "lbf", ["kilonewtons"]),
        .init(.force, "kgf", tr("Kilograms of Force"), 9.80665, to: "N", ["kgf"]),
        .init(.force, "lbf", tr("Pounds of Force"), 4.4482216152605, to: "N", ["lbf"]),
        .init(.fuel, "L/100 km", tr("Liters per 100 Kilometers"), 1, to: "mpg", ["l/100km", "l/100 km"]),
        .init(.fuel, "mpg", tr("Miles per Gallon"), 235.214583333333, isInverse: true, to: "L/100 km", ["mpg"]),
        .init(.fuel, "mpg (imp)", tr("Miles per Imperial Gallon"), 282.480936331822, isInverse: true, to: "L/100 km", ["imp mpg"]),
        .init(.fuel, "km/L", tr("Kilometers per Liter"), 100, isInverse: true, to: "L/100 km", ["km/l"]),
    ]
}
