import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What currencies are worth, as the European Central Bank says once a day. It is
/// asked only while currencies are on the screen, and is not told what is converted.
final class Rates {
    struct Table: Codable, Equatable {
        /// The day, such as "2026-12-11", and how much of each one euro is.
        var day: String, rates: [String: Double], asked: Date
    }
    static let shared = Rates()
    private(set) var table: Table?
    private(set) var isAsking = false
    var onChange: () -> Void = {}
    private let file = (ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.cache") + "/larkspur/rates.json"

    private init() { table = FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(Table.self, from: $0) } }

    var codes: [String] { (table?.rates.keys.sorted { name($0).localizedCompare(name($1)) == .orderedAscending }) ?? [] }
    func name(_ code: String) -> String { Writing.locale.localizedString(forCurrencyCode: code) ?? code }
    func convert(_ value: Double, _ from: String, _ to: String) -> Double? {
        guard let a = table?.rates[from], let b = table?.rates[to], a > 0 else { return nil }
        return from == to ? value : value / a * b
    }
    func refresh() {
        guard !isAsking, table.map({ abs($0.asked.timeIntervalSinceNow) > 6 * 3600 }) ?? true else { return }
        isAsking = true
        Application.shared.loop.inBackground({ WebFile.load("https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml", instead: "LARKSPUR_RATES").flatMap(Self.parse) }) { [self] new in
            isAsking = false
            if let new {
                table = new
                try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? JSONEncoder().encode(new).write(to: URL(fileURLWithPath: file), options: .atomic)
            }
            onChange()
        }
    }
    static func parse(_ data: Data) -> Table? {
        let text = String(decoding: data, as: UTF8.self)
        func all(_ pattern: String) -> [[String]] {
            let search = try! NSRegularExpression(pattern: pattern), whole = text as NSString
            return search.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { m in (1..<m.numberOfRanges).map { whole.substring(with: m.range(at: $0)) } }
        }
        guard let day = all(#"time=['"](\d{4}-\d{2}-\d{2})['"]"#).first?[0] else { return nil }
        var rates = ["EUR": 1.0]
        for pair in all(#"currency=['"]([A-Z]{3})['"]\s+rate=['"]([0-9.]+)['"]"#) { if let rate = Double(pair[1]), rate > 0 { rates[pair[0]] = rate } }
        return rates.count > 5 ? Table(day: day, rates: rates, asked: Date()) : nil
    }
    /// Where they come from, and from when.
    var note: String {
        guard let table else { return isAsking ? tr("Asking for today’s rates…") : tr("Rates need a connection to the internet.") }
        let read = DateFormatter()
        (read.locale, read.timeZone, read.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"), "yyyy-MM-dd")
        guard let date = read.date(from: table.day) else { return tr("European Central Bank") }
        let write = RegionSettings.format("dMMMMyyyy")
        write.timeZone = read.timeZone
        return tr("European Central Bank, \(write.string(from: date))")
    }
}
