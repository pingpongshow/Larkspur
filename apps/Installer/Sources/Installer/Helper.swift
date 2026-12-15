import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit

/// Talks to the part with the administrator's rights. That one is a program of
/// its own, which only the live system lets us start.
enum Helper {
    /// Tests put one here that does nothing.
    private static var command: [String] {
        if let test = ProcessInfo.processInfo.environment["LARKSPUR_INSTALL_TOOL"] { return [test] }
        return ["/usr/bin/sudo", "-n", "/usr/lib/larkspur/bin/larkspur-install"]
    }
    static var hasChip: Bool {
        let given = ProcessInfo.processInfo.environment
        return given["LARKSPUR_INSTALL_TOOL"] == nil ? DiskKeys.hasChip : given["FAKE_INSTALL_CHIP"] != nil
    }
    private static func process(_ words: [String]) -> Process {
        let process = Process(), all = command + words
        (process.executableURL, process.arguments) = (URL(fileURLWithPath: all[0]), Array(all.dropFirst()))
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// Nil if they cannot be read.
    static func disks(_ done: @escaping ([Disk]?) -> Void) {
        Application.shared.loop.inBackground({ () -> [Disk]? in
            let process = process(["--list"]), pipe = Pipe()
            (process.standardOutput, process.standardInput) = (pipe, FileHandle.nullDevice)
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return try? JSONDecoder().decode([Disk].self, from: data)
        }, then: done)
    }

    /// For a Larkspur that is on a disk already.
    static func repair(_ request: RepairRequest, _ done: @escaping (RepairState) -> Void) {
        Application.shared.loop.inBackground({ () -> RepairState in
            var failed = RepairState()
            failed.trouble = tr("The program for it could not be started.")
            let process = process(["--repair"]), input = Pipe(), output = Pipe()
            (process.standardInput, process.standardOutput) = (input, output)
            do {
                try process.run()
                try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request))
                try input.fileHandleForWriting.close()
            } catch { return failed }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard var state = try? JSONDecoder().decode(RepairState.self, from: data) else { return failed }
            state.trouble = state.trouble.map(Trouble.translated)
            return state
        }, then: done)
    }

    /// `tell` hears everything, and at the end always that it is done or what went wrong.
    static func install(_ order: Order, _ tell: @escaping (News) -> Void) {
        let loop = Application.shared.loop
        Thread.detachNewThread {
            let process = process([]), input = Pipe(), output = Pipe()
            (process.standardInput, process.standardOutput) = (input, output)
            var last = News(), hasEnded = false
            func pass(_ news: News) {
                if news.isDone || news.trouble != nil { hasEnded = true }
                last = news
                loop.post { tell(news) }
            }
            do {
                try process.run()
                try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(order))
                try input.fileHandleForWriting.close()
            } catch { return pass(News(trouble: tr("The installer’s helper could not be started."))) }
            var rest = Data()
            while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
                rest.append(data)
                while let end = rest.firstIndex(of: 10) {
                    if var news = try? JSONDecoder().decode(News.self, from: rest[..<end]) { news.trouble = news.trouble.map(Trouble.translated); pass(news) }
                    rest = Data(rest[rest.index(after: end)...])
                }
            }
            process.waitUntilExit()
            if !hasEnded { pass(News(trouble: tr("The installer’s helper stopped in the middle."), hasChangedDisk: (last.part ?? 0) > 0)) }
        }
    }
}
