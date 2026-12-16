import Foundation
import LarkspurKit
import LarkspurSystem

enum Tab: String, Codable, CaseIterable {
    case cpu, memory, energy, disk, network
    var title: String {
        switch self { case .cpu: "CPU"; case .memory: tr("Memory"); case .energy: tr("Energy"); case .disk: tr("Disk"); case .network: tr("Network") }
    }
}

/// Which processes are listed.
enum Filter: String, Codable, CaseIterable {
    case all, tree, mine, system, others, active, inactive, apps
    var title: String {
        switch self {
        case .all: tr("All Processes")
        case .tree: tr("All Processes, Hierarchically")
        case .mine: tr("My Processes")
        case .system: tr("System Processes")
        case .others: tr("Other User Processes")
        case .active: tr("Active Processes")
        case .inactive: tr("Inactive Processes")
        case .apps: tr("Apps")
        }
    }
}

struct MonitorSettings: Codable, Equatable {
    struct Sorting: Codable, Equatable { var column: Field, ascending: Bool }
    var tab = Tab.cpu, filter = Filter.all
    var sorting: [String: Sorting] = [:]
    /// Seconds from one look to the next.
    var interval = 5.0

    static let store = SettingsStore("activity-monitor", initial: MonitorSettings())
    static var now: MonitorSettings { store.settings }
    static let intervals: [(title: String, seconds: Double)] = [(tr("Very Often (1 second)"), 1), (tr("Often (2 seconds)"), 2), (tr("Normally (5 seconds)"), 5)]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.tab, &tab); get(.filter, &filter); get(.sorting, &sorting); get(.interval, &interval)
        if !Self.intervals.contains(where: { $0.seconds == interval }) { interval = 5 }
    }
}
