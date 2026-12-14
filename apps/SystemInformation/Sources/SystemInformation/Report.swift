import Foundation

/// One thing with what is known about it.
struct Item: Equatable, Sendable {
    var title: String, facts: [(String, String)] = []
    static func == (a: Item, b: Item) -> Bool { a.title == b.title && a.facts.elementsEqual(b.facts, by: ==) }
    mutating func add(_ name: String, _ value: String?) { if let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { facts.append((name, value)) } }
}
struct Table: Equatable, Sendable { var columns: [String], rows: [[String]] }

/// A page of the report.
enum Chapter: String, CaseIterable, Sendable {
    case overview, processor, memory, graphics, storage, usb, cards, sound, power, sensors, network, system, apps, drivers
    static let groups: [(String, [Chapter])] = [("Hardware", [.overview, .processor, .memory, .graphics, .storage, .usb, .cards, .sound, .power, .sensors]), ("Network", [.network]), ("Software", [.system, .apps, .drivers])]
    var title: String {
        switch self {
        case .overview: "Overview"
        case .processor: "Processor"
        case .memory: "Memory"
        case .graphics: "Graphics and Displays"
        case .storage: "Storage"
        case .usb: "USB"
        case .cards: "Cards and Chips"
        case .sound: "Sound"
        case .power: "Power"
        case .sensors: "Temperatures and Fans"
        case .network: "Connections"
        case .system: "System"
        case .apps: "Applications"
        case .drivers: "Drivers"
        }
    }
    /// What it says if there is nothing.
    var nothing: String {
        switch self {
        case .sensors: "This computer does not tell its temperatures."
        case .power: "This computer has no battery."
        case .sound: "No sound devices were found."
        case .usb: "No USB devices were found."
        default: "Nothing was found."
        }
    }
}
enum Content: Equatable, Sendable {
    case items([Item]), table(Table)
    var isEmpty: Bool { switch self { case .items(let items): items.isEmpty; case .table(let table): table.rows.isEmpty } }
    /// For a file or an e-mail.
    var text: String {
        switch self {
        case .items(let items): items.map { item in (item.title.isEmpty ? "" : "  \(item.title)\n") + item.facts.map { "    \($0.0): \($0.1.replacingOccurrences(of: "\n", with: ", "))\n" }.joined() }.joined(separator: "\n")
        case .table(let table): table.rows.map { "    " + $0.filter { !$0.isEmpty }.joined(separator: " · ") + "\n" }.joined()
        }
    }
}
func report(_ read: (Chapter) -> Content) -> String {
    Chapter.groups.flatMap(\.1).map { chapter in let content = read(chapter); return "\(chapter.title)\n\n" + (content.isEmpty ? "    \(chapter.nothing)\n" : content.text) }.joined(separator: "\n")
}
