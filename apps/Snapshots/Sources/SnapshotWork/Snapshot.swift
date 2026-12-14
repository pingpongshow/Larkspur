import Foundation

/// How the home folders were at one moment. The folder's name is the time, the same everywhere.
public struct Snapshot: Equatable, Hashable, Sendable {
    public var name: String, date: Date
    public init?(_ name: String) {
        guard name.count == 20, name.hasSuffix("Z"), let date = Self.format.date(from: name) else { return nil }
        (self.name, self.date) = (name, date)
    }
    public init(at date: Date) { (name, self.date) = (Self.format.string(from: date), Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))) }
    private static let format: DateFormatter = {
        let f = DateFormatter()
        (f.locale, f.timeZone, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"), "yyyy-MM-dd'T'HH-mm-ss'Z'")
        return f
    }()
    /// The newest first.
    public static func all(in folder: String) -> [Snapshot] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap(Snapshot.init).sorted { $0.date > $1.date } }

    /// Those that may go: one for every hour of the last day, one for every day of
    /// the last month, and one for every week before that. `weeks` nil is for ever.
    public static func old(_ all: [Snapshot], now: Date, weeks: Int?) -> [Snapshot] {
        var kept: Set<Int> = [], out: [Snapshot] = []
        // The first of each time stays, so that it does not move on every hour.
        for s in all.sorted(by: { $0.date < $1.date }) {
            let age = now.timeIntervalSince(s.date), seconds = Int(s.date.timeIntervalSince1970)
            if age < 86_400 { continue }
            let place: Int
            if age < 30 * 86_400 { place = seconds / 86_400 } else {
                if let weeks, age > Double(weeks) * 7 * 86_400 { out.append(s); continue }
                place = -(seconds / (7 * 86_400)) - 1
            }
            if !kept.insert(place).inserted { out.append(s) }
        }
        return out
    }
}

public enum SnapshotPlace {
    public static let here = "/.snapshots/home", disk = "/run/larkspur/backup", backup = disk + "/home", state = "/var/lib/larkspur/snapshots.json", settings = "/etc/larkspur/snapshots.json"
    /// The partition of a backup disk is called this.
    public static let partition = "larkspur-backup"
}

public struct SnapshotSettings: Codable, Equatable, Sendable {
    public struct Disk: Codable, Equatable, Sendable {
        public var id: String, title: String, isEncrypted: Bool
        public init(id: String, title: String, isEncrypted: Bool) { (self.id, self.title, self.isEncrypted) = (id, title, isEncrypted) }
    }
    public var isOn = true, disk: Disk?
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        (isOn, disk) = ((try? c.decode(Bool.self, forKey: .isOn)) ?? true, try? c.decode(Disk.self, forKey: .disk))
    }
    public static func read(_ path: String = SnapshotPlace.settings) -> SnapshotSettings { FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self() }
}
/// What everybody may know about it.
public struct SnapshotState: Codable, Equatable, Sendable {
    /// In seconds since 1970.
    public var taken = 0.0, backedUp = 0.0
    public var isWorking = false
    public var problem = ""
    public init() {}
    public static func read(_ path: String = SnapshotPlace.state) -> SnapshotState { FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self() }
}
public enum SnapshotRequest: Codable, Equatable, Sendable {
    case take, openDisk, closeDisk
    case turn(on: Bool), delete(String), useDisk(path: String, fingerprint: String, password: String?), adoptDisk(path: String, password: String?), forgetDisk
    /// Nothing is lost or given away by these, so nobody has to prove who they are.
    public var isHarmless: Bool { switch self { case .take, .openDisk, .closeDisk: true; default: false } }
}
public struct SnapshotAnswer: Codable, Equatable, Sendable { public var trouble: String?; public init(_ trouble: String? = nil) { self.trouble = trouble } }
