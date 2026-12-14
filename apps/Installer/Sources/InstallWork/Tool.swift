import Foundation

public struct Trouble: Error, Equatable { public var message: String; public init(_ message: String) { self.message = message } }

/// Runs the programs of the system that do the single steps.
public enum Tool {
    /// Each is written by one thread, and read when both are done.
    private final class Texts: @unchecked Sendable { var said = Data(), complaint = Data() }

    /// Returns what it says. `secret` goes in through a pipe, so nobody sees it
    /// in the list of processes. `more` is for programs that want theirs in the
    /// environment, which only the administrator can read.
    @discardableResult
    public static func run(_ words: [String], secret: Data? = nil, more: [String: String] = [:], while busy: (() -> Void)? = nil) throws -> Data {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = words
        process.environment = ["PATH": "/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C.UTF-8", "HOME": "/root", "SYSTEMD_LOG_LEVEL": "notice"].merging(more) { $1 }
        process.standardOutput = output
        process.standardError = errors
        let input = secret.map { _ in Pipe() }
        process.standardInput = input ?? FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        let texts = Texts()
        let reading = DispatchGroup()
        for (pipe, isError) in [(output, false), (errors, true)] {
            reading.enter()
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if isError { texts.complaint = data } else { texts.said = data }
                reading.leave()
            }
        }
        do { try process.run() } catch { throw Trouble("“\(words[0])” could not be started.") }
        if let secret, let input {
            try? input.fileHandleForWriting.write(contentsOf: secret)
            try? input.fileHandleForWriting.close()
        }
        while done.wait(timeout: .now() + 0.25) == .timedOut { busy?() }
        reading.wait()
        guard process.terminationStatus == 0 else {
            let last = String(decoding: texts.complaint, as: UTF8.self).split(separator: "\n").suffix(4).joined(separator: "\n")
            throw Trouble("“\(words[0])” failed\(last.isEmpty ? "." : ": \(last)")")
        }
        return texts.said
    }
}
