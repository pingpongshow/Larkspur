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
    case all, tree, mine, system, others, active, inactive, gpu, apps, selected
    var title: String {
        switch self {
        case .all: tr("All Processes")
        case .tree: tr("All Processes, Hierarchically")
        case .mine: tr("My Processes")
        case .system: tr("System Processes")
        case .others: tr("Other User Processes")
        case .active: tr("Active Processes")
        case .inactive: tr("Inactive Processes")
        case .gpu: tr("GPU Processes")
        case .apps: tr("Apps")
        case .selected: tr("Selected Processes")
        }
    }
}

/// What the icon in the Dock shows while Activity Monitor runs.
enum DockIcon: String, Codable, CaseIterable {
    case app, network, disk, memory, cpu, cpuHistory
    var title: String {
        switch self {
        case .app: tr("Show Application Icon")
        case .network: tr("Show Network Usage")
        case .disk: tr("Show Disk Activity")
        case .memory: tr("Show Memory Usage")
        case .cpu: tr("Show CPU Usage")
        case .cpuHistory: tr("Show CPU History")
        }
    }
}

struct MonitorSettings: Codable, Equatable {
    struct Sorting: Codable, Equatable { var column: Field, ascending: Bool }
    var tab = Tab.cpu, filter = Filter.all
    var sorting: [String: Sorting] = [:]
    /// Of each tab, the columns that the user chose.
    var columns: [String: [Field]] = [:]
    /// Seconds from one look to the next.
    var interval = 2.0
    var dockIcon = DockIcon.app
    /// The CPU windows stay in front, also of other apps.
    var keepsOnTop = false

    static let store = SettingsStore("activity-monitor", initial: MonitorSettings())
    static var now: MonitorSettings { store.settings }
    static let intervals: [(title: String, seconds: Double)] = [(tr("Very Often (1 second)"), 1), (tr("Often (2 seconds)"), 2), (tr("Normally (5 seconds)"), 5)]

    /// The columns of a tab, in their usual order, the name always first.
    func shown(_ tab: Tab) -> [Field] {
        guard let chosen = columns[tab.rawValue] else { return Field.usual(tab) }
        return [.name] + Field.available(tab).filter { $0 != .name && chosen.contains($0) }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.tab, &tab); get(.filter, &filter); get(.sorting, &sorting); get(.interval, &interval)
        get(.columns, &columns); get(.dockIcon, &dockIcon); get(.keepsOnTop, &keepsOnTop)
        if !Self.intervals.contains(where: { $0.seconds == interval }) { interval = 2 }
        // Which ones were chosen is not kept, as numbers of processes are used again.
        if filter == .selected { filter = .all }
    }
}
