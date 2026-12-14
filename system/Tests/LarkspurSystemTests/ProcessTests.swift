import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct ProcessTests {
    /// The kernel gives this one in thousands of pieces.
    @Test func filesOfTheKernelAreReadToTheEnd() throws {
        let text = try #require(SafeFile.whole("/proc/kallsyms"))
        #expect(text.utf8.count > 1_000_000 && text.hasSuffix("\n"))
        #expect(SafeFile.whole("/proc/nothing") == nil)
        #expect(SafeFile.whole("/proc") == nil)
    }
    private func parse(_ line: String) -> RunningProcess? { Array(line.utf8).withUnsafeBufferPointer { RunningProcess.parse(stat: $0, page: 4096) } }
    private static let line = "812 (Web (x) y) S 700 812 812 0 -1 4194304 9000 0 12 0 350 150 0 0 20 0 31 0 98765 2400000000 5000 18446744073709551615 1 1 0"

    @Test func aLineOfTheKernel() throws {
        let process = try #require(parse(Self.line))
        #expect(process.pid == 812 && process.parent == 700 && process.shortName == "Web (x) y" && process.state == .sleeping)
        #expect(process.time == 500 && process.threads == 31 && process.start == 98765 && process.memory == 5000 * 4096)
        #expect(parse("12 (cut off) S 1 2") == nil && parse("") == nil && parse("nonsense") == nil)
    }

    @Test func names() {
        func name(_ short: String, _ program: String, _ words: String...) -> String {
            var process = RunningProcess(pid: 1, parent: 0)
            (process.shortName, process.program, process.words) = (short, program, words)
            return process.name
        }
        #expect(name("kworker/0:1", "") == "kworker/0:1")
        #expect(name("larkspur-search", "/usr/lib/larkspur/bin/larkspur-search", "larkspur-search") == "larkspur-search")
        #expect(name("xdg-desktop-por", "/usr/libexec/xdg-desktop-portal", "/usr/libexec/xdg-desktop-portal") == "xdg-desktop-portal")
        #expect(name("python3", "/usr/bin/python3.13", "python3", "-u", "/home/a/tool.py", "x") == "tool.py")
        #expect(name("bash", "/usr/bin/bash", "bash") == "bash")
        #expect(name("Web Content", "/usr/lib/firefox/firefox", "/usr/lib/firefox/firefox", "-contentproc") == "Web Content")
    }

    @Test func memory() {
        let memory = ComputerLoad.Memory.parse("MemTotal: 1000 kB\nMemFree: 200 kB\nMemAvailable: 600 kB\nBuffers: 50 kB\nCached: 400 kB\nShmem: 30 kB\nSReclaimable: 20 kB\nSUnreclaim: 40 kB\nSwapTotal: 500 kB\nSwapFree: 450 kB\n")
        #expect(memory.total == 1000 * 1024 && memory.used == 400 * 1024 && memory.cached == 440 * 1024 && memory.swapUsed == 50 * 1024)
        #expect(memory.apps == (1000 - 200 - 440 - 40) * 1024)
    }

    @Test func wholeDisks() {
        for name in ["sda", "nvme0n1", "vda", "mmcblk0"] { #expect(ProcessWatcher.isWholeDisk(name[...])) }
        for name in ["sda1", "nvme0n1p2", "mmcblk0p1", "dm-0", "loop3", "zram0", "sr0"] { #expect(!ProcessWatcher.isWholeDisk(name[...])) }
    }

    /// A pretended `/proc` with one program that works half of the time.
    @Test func ratesBetweenTwoLooks() throws {
        let folder = NSTemporaryDirectory() + "larkspur-proc-\(getpid())"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        func write(_ name: String, _ text: String) throws {
            let path = folder + "/" + name
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: false, encoding: .utf8)
        }
        func put(_ time: Int, _ read: Int) throws {
            try write("77/stat", "77 (worker) R 1 1 1 0 -1 0 0 0 0 0 \(time) 0 0 0 20 0 2 0 500 1 100 0")
            try write("77/statm", "900 100 40 1 0 1 0")
            try write("77/cmdline", "/usr/bin/worker\0--fast\0")
            try write("77/io", "rchar: 1\nread_bytes: \(read)\nwrite_bytes: 0\n")
            try write("stat", "cpu  \(time) 0 100 \(1000 - time) 0 0 0 0 0 0\ncpu0 \(time) 0 100 \(1000 - time) 0 0 0 0 0 0\nintr 1\n")
        }
        let watcher = ProcessWatcher(folder)
        try put(100, 0)
        let first = watcher.look(.disk)
        #expect(first.span == nil && first.processes.count == 1 && first.processes[0].load == 0)
        usleep(200_000)
        try put(110, 1_000_000)
        let second = watcher.look(.disk), span = try #require(second.span), process = try #require(second.processes.first)
        #expect(abs(process.load - 0.1 / span) < 0.01 && abs(process.readRate - 1_000_000 / span) < 1)
        #expect(process.name == "worker" && process.words == ["/usr/bin/worker", "--fast"] && process.shared == 40 * Int64(sysconf(Int32(_SC_PAGESIZE))))
        try FileManager.default.removeItem(atPath: folder + "/77")
        #expect(watcher.look().processes.isEmpty)
    }

    @Test func programsOfOneApp() {
        let all = [(10, 1), (11, 10), (12, 11), (20, 1), (30, 12), (1, 0)].map { RunningProcess(pid: $0.0, parent: $0.1) }
        let groups = ProcessGroups.gather(all) { $0.pid == 10 || $0.pid == 30 }
        #expect(Set(groups.keys) == [10, 30] && groups[10]?.map(\.pid).sorted() == [10, 11, 12] && groups[30]?.map(\.pid) == [30])
    }
}
