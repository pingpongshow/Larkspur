import Foundation
import Testing
@testable import SnapshotWork

@Suite struct SnapshotTests {
    private let now = Snapshot("2026-12-14T12-00-00Z")!.date
    private func hourly(_ hours: Int) -> [Snapshot] { (0..<hours).map { Snapshot(at: now.addingTimeInterval(-3600 * Double($0))) } }

    @Test func namesAreTimes() {
        let s = Snapshot("2026-12-14T08-30-05Z")!
        #expect(Snapshot(at: s.date) == s)
        #expect(Snapshot(at: s.date.addingTimeInterval(0.7)) == s)
        for name in ["", "home", "2026-12-14", "2026-12-14T08-30-05", "../2026-12-14T08-30-05Z", "2026-13-14T08-30-05Z", "2026-12-14T08-30-05Z/x"] { #expect(Snapshot(name) == nil, "\(name)") }
    }
    @Test func theLastDayStays() { #expect(Snapshot.old(hourly(24), now: now, weeks: 8).isEmpty) }
    @Test func thenOneForEachDay() {
        let all = hourly(24 * 10), gone = Set(Snapshot.old(all, now: now, weeks: 8)), kept = all.filter { !gone.contains($0) }
        #expect(kept.count >= 24 + 9 && kept.count <= 24 + 10)
        // It does not depend on when somebody looks: what stays today is there tomorrow.
        let later = Snapshot.old(kept, now: now.addingTimeInterval(3600), weeks: 8)
        #expect(later.count <= 1)
    }
    @Test func thenOneForEachWeek() {
        var kept: [Snapshot] = []
        // As it really goes: every hour one comes, and the old ones go.
        for hour in stride(from: 24 * 100, through: 0, by: -1) {
            let at = now.addingTimeInterval(-3600 * Double(hour))
            kept.append(Snapshot(at: at))
            let gone = Set(Snapshot.old(kept, now: at, weeks: nil))
            kept.removeAll { gone.contains($0) }
        }
        let ages = kept.map { now.timeIntervalSince($0.date) / 86_400 }
        #expect(ages.filter { $0 < 1 }.count == 24)
        #expect((28...31).contains(ages.filter { $0 >= 1 && $0 < 30 }.count))
        #expect((9...11).contains(ages.filter { $0 >= 30 }.count))
        // Those older than some weeks go where the space is needed for other things.
        #expect(Snapshot.old(kept, now: now, weeks: 8).allSatisfy { now.timeIntervalSince($0.date) > 8 * 7 * 86_400 })
    }
    @Test func requestsArriveAsTheyWere() throws {
        for r in [SnapshotRequest.take, .openDisk, .closeDisk, .turn(on: false), .delete("x"), .useDisk(path: "/dev/sdb", fingerprint: "f", password: nil), .adoptDisk(path: "/dev/sdb", password: "p"), .forgetDisk] {
            #expect(try JSONDecoder().decode(SnapshotRequest.self, from: JSONEncoder().encode(r)) == r)
        }
        #expect(!SnapshotRequest.forgetDisk.isHarmless && !SnapshotRequest.delete("x").isHarmless && !SnapshotRequest.turn(on: false).isHarmless && SnapshotRequest.take.isHarmless)
    }
}
