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

    @Test func graphicsCardFiles() throws {
        let amd = "pos:\t0\nflags:\t02100002\ndrm-driver:\tamdgpu\ndrm-client-id:\t42\ndrm-pdev:\t0000:03:00.0\ndrm-memory-vram:\t1024 KiB\ndrm-engine-gfx:\t5000000 ns\ndrm-engine-compute:\t0 ns\ndrm-engine-capacity-gfx:\t1\n"
        let (client, engines) = try #require(GPUEngine.parse(fdinfo: amd))
        #expect(client == "0000:03:00.0/42" && engines == ["gfx": GPUEngine(busy: 5_000_000), "compute": GPUEngine(busy: 0)])
        let xe = "drm-client-id: 7\ndrm-cycles-rcs: 300\ndrm-total-cycles-rcs: 1000\n"
        #expect(GPUEngine.parse(fdinfo: xe)?.engines == ["rcs": GPUEngine(busy: 300, total: 1000)])
        let arm = "drm-client-id: 3\ndrm-cycles-fragment: 2000000\ndrm-maxfreq-fragment: 1000 MHz\n"
        #expect(GPUEngine.parse(fdinfo: arm)?.engines == ["fragment": GPUEngine(busy: 2_000_000)])
        #expect(GPUEngine.parse(fdinfo: "pos: 0\nflags: 0100002\nmnt_id: 3\n") == nil)
    }

    @Test func graphicsCardLoad() throws {
        let folder = NSTemporaryDirectory() + "larkspur-gpu-\(getpid())", cards = folder + "/drm"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let fm = FileManager.default
        func write(_ name: String, _ text: String) throws {
            let path = folder + "/" + name
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: false, encoding: .utf8)
        }
        func put(_ busy: Int) throws {
            for pid in [50, 51] { try write("\(pid)/stat", "\(pid) (game) R 1 1 1 0 -1 0 0 0 0 0 10 0 0 0 20 0 1 0 \(pid) 1 100 0") }
            // Opened twice by one, and shared with its child: one client.
            for (pid, fd) in [(50, 5), (50, 6), (51, 5)] { try write("\(pid)/fdinfo/\(fd)", "drm-client-id:\t9\ndrm-pdev:\t0000:03:00.0\ndrm-engine-gfx:\t\(busy) ns\n") }
            try write("stat", "cpu  10 0 10 1000 0 0 0 0 0 0\ncpu0 10 0 10 1000 0 0 0 0 0 0\n")
        }
        try put(0)
        for (pid, fd) in [(50, 5), (50, 6), (51, 5)] {
            try fm.createDirectory(atPath: folder + "/\(pid)/fd", withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: folder + "/\(pid)/fd/\(fd)", withDestinationPath: "/dev/dri/renderD128")
        }
        try fm.createSymbolicLink(atPath: folder + "/50/fd/1", withDestinationPath: "/dev/null")
        let watcher = ProcessWatcher(folder, cards: cards)
        let first = watcher.look(.gpu)
        // The child shares the card of its parent, so it has no time of its own on it.
        #expect(first.processes.map(\.gpuTime) == [0, nil] && first.load.gpu == 0, "\(first.processes.map { ($0.pid, $0.gpuTime) })")
        usleep(200_000)
        try put(100_000_000)
        let second = watcher.look(.gpu), span = try #require(second.span)
        let game = try #require(second.processes.first { $0.pid == 50 }), child = try #require(second.processes.first { $0.pid == 51 })
        #expect(abs(game.gpu - 0.1 / span) < 0.02, "\(game.gpu)")
        #expect(child.gpu == 0, "the child shares the card of its parent")
        #expect(abs((second.load.gpu ?? 0) - game.gpu) < 0.001 && (game.gpuTime ?? 0) > 90_000_000)
        // A card that tells how busy it is is believed.
        try write("drm/card0/device/gpu_busy_percent", "37\n")
        #expect(watcher.look(.gpu).load.gpu == 0.37)
        #expect(watcher.look().load.gpu == nil, "only when asked")
    }

    @Test func programsOfOneApp() {
        let all = [(10, 1), (11, 10), (12, 11), (20, 1), (30, 12), (1, 0)].map { RunningProcess(pid: $0.0, parent: $0.1) }
        let groups = ProcessGroups.gather(all) { $0.pid == 10 || $0.pid == 30 }
        #expect(Set(groups.keys) == [10, 30] && groups[10]?.map(\.pid).sorted() == [10, 11, 12] && groups[30]?.map(\.pid) == [30])
    }
}
