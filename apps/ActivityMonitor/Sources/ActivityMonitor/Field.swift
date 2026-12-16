import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One line of the list: a process, or an app with all that belongs to it.
struct Entry {
    var process: RunningProcess
    var name: String, user: String
    var app: DesktopEntry?
    var traffic: ConnectionWatcher.Traffic?
    /// How much energy it took on average since the window is open.
    var averageEnergy = 0.0
    var keepsAwake = false
    /// In a tree.
    var level = 0, isExpanded: Bool?
}

/// What a column shows.
enum Field: String, Codable {
    case name, load, time, threads, wakeUps, gpu, gpuTime, pid, user, memory, shared, energy, average, awake
    case written, read, writeRate, readRate, sent, received, sentRate, receivedRate, connections

    static func of(_ tab: Tab) -> [Field] {
        switch tab {
        case .cpu: [.name, .load, .time, .threads, .wakeUps, .gpu, .gpuTime, .pid, .user]
        case .memory: [.name, .memory, .shared, .threads, .pid, .user]
        case .energy: [.name, .energy, .average, .awake, .user]
        case .disk: [.name, .written, .read, .writeRate, .readRate, .pid, .user]
        case .network: [.name, .sent, .received, .sentRate, .receivedRate, .connections, .pid, .user]
        }
    }
    static func first(_ tab: Tab) -> Field {
        switch tab { case .cpu: .load; case .memory: .memory; case .energy: .energy; case .disk: .written; case .network: .received }
    }
    var title: String {
        switch self {
        case .name: tr("Process Name")
        case .load: tr("% CPU")
        case .time: tr("CPU Time")
        case .threads: tr("Threads")
        case .wakeUps: tr("Idle Wake Ups")
        case .gpu: tr("% GPU")
        case .gpuTime: tr("GPU Time")
        case .pid: "PID"
        case .user: tr("User")
        case .memory: tr("Memory")
        case .shared: tr("Shared Memory")
        case .energy: tr("Energy Impact")
        case .average: tr("Average Impact")
        case .awake: tr("Preventing Sleep")
        case .written: tr("Bytes Written")
        case .read: tr("Bytes Read")
        case .writeRate: "Written/s"
        case .readRate: "Read/s"
        case .sent: tr("Sent Bytes")
        case .received: tr("Rcvd Bytes")
        case .sentRate: "Sent/s"
        case .receivedRate: "Rcvd/s"
        case .connections: tr("Connections")
        }
    }
    var width: Double {
        switch self { case .name: 200; case .pid, .load, .gpu: 76; case .threads: 78; case .writeRate, .readRate, .sentRate, .receivedRate: 92; case .awake, .shared: 122; default: 104 }
    }
    var isText: Bool { self == .name || self == .user || self == .awake }

    enum Value: Equatable { case text(String), number(Double), none }
    func value(_ entry: Entry) -> Value {
        func of(_ n: Int64?) -> Value { n.map { .number(Double($0)) } ?? .none }
        let p = entry.process
        return switch self {
        case .name: .text(entry.name)
        case .user: .text(entry.user)
        case .awake: .text(entry.keepsAwake ? tr("Yes") : tr("No"))
        case .load: .number(p.load * 100)
        case .time: .number(Double(p.time))
        case .threads: .number(Double(p.threads))
        case .wakeUps: p.wakeUps == nil ? .none : .number(p.wakeRate.rounded())
        // Only of those that use the graphics card.
        case .gpu: p.gpuTime == nil ? .none : .number(p.gpu * 100)
        case .gpuTime: p.gpuTime.map { .number(Double($0)) } ?? .none
        case .pid: .number(Double(p.pid))
        case .memory: .number(Double(p.memory))
        case .shared: .number(Double(p.shared))
        case .energy: .number(p.energy)
        case .average: .number(entry.averageEnergy)
        case .written: of(p.bytesWritten)
        case .read: of(p.bytesRead)
        case .writeRate: p.bytesWritten == nil ? .none : .number(p.writeRate)
        case .readRate: p.bytesRead == nil ? .none : .number(p.readRate)
        case .sent: of(entry.traffic?.sent)
        case .received: of(entry.traffic?.received)
        case .sentRate: entry.traffic.map { .number($0.sentRate) } ?? .none
        case .receivedRate: entry.traffic.map { .number($0.receivedRate) } ?? .none
        case .connections: entry.traffic.map { .number(Double($0.connections)) } ?? .none
        }
    }
    func text(_ entry: Entry) -> String {
        switch value(entry) {
        case .text(let text): return text
        case .none: return "–"
        case .number(let n):
            switch self {
            case .load, .gpu, .energy, .average: return n.formatted(.number.precision(.fractionLength(1)))
            case .time: return Self.duration(n / ticks)
            case .gpuTime: return Self.duration(n / 1e9)
            case .memory, .shared, .written, .read, .sent, .received: return FileSize.text(Int64(n))
            case .writeRate, .readRate, .sentRate, .receivedRate: return FileSize.text(Int64(n)) + "/s"
            // A number that names something has no marks for thousands.
            case .pid: return String(Int(n))
            default: return Int(n).formatted()
            }
        }
    }
    private static let ticks = Double(sysconf(Int32(_SC_CLK_TCK)))
    private var ticks: Double { Self.ticks }
    /// Such as 1:02:03.45.
    static func duration(_ seconds: Double) -> String {
        let hundredths = Int((seconds * 100).rounded()), whole = hundredths / 100
        let tail = String(format: "%02d.%02d", whole % 60, hundredths % 100)
        return whole >= 3600 ? String(format: "%d:%02d:", whole / 3600, whole / 60 % 60) + tail : "\(whole / 60):" + tail
    }

    /// Whether `a` comes before `b`. What is not known comes last in any case.
    func isBefore(_ a: Entry, _ b: Entry, ascending: Bool) -> Bool {
        switch (value(a), value(b)) {
        case (.number(let x), .number(let y)) where x != y: return (x < y) == ascending
        case (.text(let x), .text(let y)) where x != y:
            let order = x.localizedStandardCompare(y)
            if order != .orderedSame { return (order == .orderedAscending) == ascending }
        case (.none, .number): return false
        case (.number, .none): return true
        default: break
        }
        // Always the same order, or lines would dance.
        let names = a.name.localizedStandardCompare(b.name)
        return names != .orderedSame ? names == .orderedAscending : a.process.pid < b.process.pid
    }
}
