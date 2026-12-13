import XCTest
import LarkspurSystem
@testable import ActivityMonitor

final class ListingTests: XCTestCase {
    private func entry(_ pid: Int32, _ parent: Int32, _ name: String, user: UInt32 = 1000, load: Double = 0, app: String? = nil) -> Entry {
        var p = RunningProcess(pid: pid, parent: parent)
        (p.user, p.shortName, p.load, p.start) = (user, name, load, UInt64(pid))
        var out = Entry(process: p, name: name, user: user == 0 ? "root" : "me")
        if let app { out.app = DesktopEntry.parse("[Desktop Entry]\nType=Application\nName=\(app)\nExec=\(app)\n", id: app) }
        return out
    }
    private lazy var all = [entry(1, 0, "systemd", user: 0), entry(2, 0, "Kernel", user: 0), entry(10, 1, "shell", load: 0.1), entry(20, 10, "Browser", load: 0.2, app: "browser"),
                            entry(21, 20, "page", load: 0.5), entry(22, 21, "helper", load: 0.1), entry(30, 10, "Editor", load: 0.4, app: "editor")]
    private func listing(_ tab: Tab, _ filter: Filter, _ search: String = "", _ field: Field = .load, ascending: Bool = false) -> Listing {
        Listing(tab: tab, filter: filter, search: search, field: field, ascending: ascending, me: 1000)
    }
    private func names(_ listing: Listing) -> [String] { listing.rows(all).map(\.name) }

    func testSortsAndFilters() {
        XCTAssertEqual(names(listing(.cpu, .all)), ["page", "Editor", "Browser", "helper", "shell", "Kernel", "systemd"])
        XCTAssertEqual(names(listing(.cpu, .mine, "", .name, ascending: true)), ["Browser", "Editor", "helper", "page", "shell"])
        XCTAssertEqual(names(listing(.cpu, .system)), ["Kernel", "systemd"])
        XCTAssertEqual(names(listing(.cpu, .apps)), ["Editor", "Browser"])
        XCTAssertEqual(names(listing(.cpu, .all, "HELP")), ["helper"])
        XCTAssertEqual(names(listing(.cpu, .all, "21")), ["page"])
        XCTAssertEqual(names(listing(.cpu, .inactive)), ["Kernel", "systemd"])
    }
    func testTree() {
        var tree = listing(.cpu, .tree)
        XCTAssertEqual(tree.rows(all).map { "\($0.level)\($0.name)" }, ["0Kernel", "0systemd", "1shell", "2Editor", "2Browser", "3page", "4helper"])
        tree.folded = [all[3].process.key]
        XCTAssertEqual(names(tree), ["Kernel", "systemd", "shell", "Editor", "Browser"])
        XCTAssertEqual(tree.rows(all).map(\.isExpanded), [nil, true, true, nil, false])
        // What is found comes with all that it belongs to, folded or not.
        tree.search = "page"
        XCTAssertEqual(names(tree), ["systemd", "shell", "Browser", "page"])
    }
    func testAppsTogether() {
        var energy = listing(.energy, .all, "", .energy)
        XCTAssertEqual(names(energy).prefix(2), ["Browser", "Editor"])
        XCTAssertFalse(names(energy).contains("page"))
        XCTAssertEqual(energy.rows(all)[0].process.load, 0.8, accuracy: 0.001)
        energy.unfolded = [all[3].process.key]
        XCTAssertEqual(names(energy).prefix(4), ["Browser", "page", "helper", "Editor"])
        energy.unfolded = []
        energy.search = "page"
        XCTAssertEqual(names(energy), ["Browser"])
    }
    func testKernelIsOne() {
        var thread = RunningProcess(pid: 5, parent: 2)
        (thread.load, thread.threads) = (0.25, 1)
        var kernel = RunningProcess(pid: 2, parent: 0)
        (kernel.load, kernel.threads) = (0.25, 1)
        let joined = Monitor.joined([RunningProcess(pid: 1, parent: 0), kernel, thread])
        XCTAssertEqual(joined.map(\.pid), [2, 1])
        XCTAssertEqual(joined[0].load, 0.5)
        XCTAssertEqual(joined[0].threads, 2)
    }
    func testTexts() {
        XCTAssertEqual(Field.duration(62.345), "1:02.35")
        XCTAssertEqual(Field.duration(3723.4), "1:02:03.40")
        XCTAssertEqual(Field.pid.text(entry(12345, 1, "x")), "12345")
        XCTAssertEqual(Field.sent.text(entry(1, 1, "x")), "–")
    }
    func testProgramsOfApps() {
        func program(_ command: String) -> String? { Monitor.program(of: DesktopEntry.parse("[Desktop Entry]\nType=Application\nName=X\nExec=\(command)\n", id: "x")!) }
        XCTAssertEqual(program("/usr/bin/firefox-esr %u"), "firefox-esr")
        XCTAssertEqual(program("env GDK_BACKEND=x11 gimp %U"), "gimp")
        XCTAssertNil(program("python3 /usr/share/thing.py"))
        XCTAssertNil(program("flatpak run org.example.App"))
    }
}
