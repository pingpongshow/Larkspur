import Foundation
import LarkspurDatabase

/// Where the user has been, for a year.
final class History {
    struct Visit: Equatable { var address: String, title: String, count: Int, last: Date }
    static let shared: History = {
        let folder = BrowserFiles.folder
        return History(folder + "/history") ?? History(":memory:")!
    }()
    private let db: Database
    var onChange: () -> Void = {}

    init?(_ path: String) {
        guard let db = Database(path) else { return nil }
        self.db = db
        if path != ":memory:" { chmod(path, 0o600) }
        _ = db.script("""
            PRAGMA journal_mode=WAL; PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS visits (address TEXT PRIMARY KEY, title TEXT NOT NULL, count INTEGER NOT NULL, typed INTEGER NOT NULL, last REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS visits_last ON visits (last);
            """)
        forget(before: Date().addingTimeInterval(-366 * 86400))
    }

    /// Only real places, and no names or passwords within them.
    static func cleaned(_ address: String) -> String? {
        guard var parts = URLComponents(string: address), let scheme = parts.scheme, ["http", "https"].contains(scheme), parts.host?.isEmpty == false else { return nil }
        (parts.user, parts.password) = (nil, nil)
        return parts.string
    }
    func add(_ address: String, title: String, typed: Bool = false, at now: Date = Date()) {
        guard let address = Self.cleaned(address) else { return }
        db.run("INSERT INTO visits VALUES (?1, ?2, 1, ?3, ?4) ON CONFLICT (address) DO UPDATE SET count=count+1, typed=typed+?3, last=?4, title=CASE WHEN ?2='' THEN title ELSE ?2 END",
               [.text(address), .text(title), .int(typed ? 1 : 0), .real(now.timeIntervalSince1970)])
        onChange()
    }
    /// Its title comes later than the page.
    func name(_ address: String, _ title: String) {
        guard !title.isEmpty, let address = Self.cleaned(address) else { return }
        db.run("UPDATE visits SET title=? WHERE address=? AND title<>?", [.text(title), .text(address), .text(title)])
        if db.changes > 0 { onChange() }
    }
    private func list(_ end: String, _ values: [Database.Value]) -> [Visit] {
        var all: [Visit] = []
        db.run("SELECT address, title, count, last FROM visits " + end, values) { all.append(Visit(address: $0.text(0), title: $0.text(1), count: $0.int(2), last: Date(timeIntervalSince1970: $0.real(3)))) }
        return all
    }
    func recent(_ words: String = "", limit: Int = 500) -> [Visit] {
        let parts = Self.parts(words)
        return list("WHERE 1" + parts.sql + " ORDER BY last DESC LIMIT \(limit)", parts.values)
    }
    private static func parts(_ words: String) -> (sql: String, values: [Database.Value]) {
        let all = words.split(whereSeparator: \.isWhitespace).prefix(6).map { "%" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%" }
        return (all.map { _ in " AND (address LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\')" }.joined(), all.flatMap { [.text($0), .text($0)] })
    }
    /// For what somebody begins to write: places one goes to often, and lately, come first.
    func matches(_ words: String, limit: Int, now: Date = Date()) -> [Visit] {
        let parts = Self.parts(words), first = words.lowercased()
        func rank(_ v: Visit) -> Double {
            let place = Address.short(v.address).lowercased(), isHome = URLComponents(string: v.address).map { $0.path.count < 2 && $0.query == nil } ?? false
            let age = max(0, now.timeIntervalSince(v.last) / 86400)
            return (place.hasPrefix(first) ? 4 : place.contains(first) ? 1.5 : 1) * (isHome ? 1.6 : 1) * log2(Double(v.count) + 1) / (1 + age / 14)
        }
        return list("WHERE 1" + parts.sql + " ORDER BY last DESC LIMIT 300", parts.values).sorted { rank($0) > rank($1) }.prefix(limit).map { $0 }
    }
    /// One page for each site.
    func often(_ limit: Int) -> [Visit] {
        var seen = Set<String>(), all: [Visit] = []
        for v in list("WHERE count>1 AND last>? ORDER BY count DESC LIMIT 200", [.real(Date().timeIntervalSince1970 - 60 * 86400)]) where all.count < limit {
            if seen.insert(Address.short(v.address)).inserted { all.append(v) }
        }
        return all
    }
    func remove(_ address: String) { db.run("DELETE FROM visits WHERE address=?", [.text(address)]); onChange() }
    /// What came in the last seconds, or all of it.
    func forget(last seconds: Double?) {
        db.run("DELETE FROM visits WHERE last>=?", [.real(seconds.map { Date().timeIntervalSince1970 - $0 } ?? 0)])
        // Nothing of it stays in the file.
        _ = db.script("PRAGMA wal_checkpoint(TRUNCATE); VACUUM;")
        onChange()
    }
    private func forget(before date: Date) { db.run("DELETE FROM visits WHERE last<?", [.real(date.timeIntervalSince1970)]) }
}

enum BrowserFiles {
    /// A web app keeps its own, beside its program.
    static let folder: String = {
        let path = WebApps.current.map { $0.folder + "/data" } ?? (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/larkspur/browser"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(path, 0o700)
        return path
    }()
    static let cache: String = (ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.cache") + "/larkspur/browser" + (WebApps.current.map { "/web-apps/" + $0.id } ?? "")
}
