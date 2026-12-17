import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Talks to the program that reads a PDF document. It does one thing after the
/// other, the most urgent first. If it ends, a new one takes over.
public final class PageReader {
    public enum Failure: Error, Equatable {
        /// What the program said, such as `password`.
        case said(String)
        /// The document brought it down, or took too long.
        case ended
        /// Nobody wanted to know any more.
        case dropped
    }
    private struct Job { var words: [String], urgency: Int, isWanted: () -> Bool, run: (Result<Data, Failure>) -> Void, drop: () -> Void }
    private let file: String
    private let queue = DispatchQueue(label: "pages", qos: .userInitiated)
    private var jobs: [Job] = [], isBusy = false

    // Only used on the queue.
    private var process: Process?, input: FileHandle?, output: FileHandle?
    private var password = ""
    /// What changed the document, to do it again in a new program.
    private var changes: [[String]] = []

    public init(_ file: String) { self.file = file }
    deinit { try? input?.close(); process?.terminate() }

    /// `make` turns the answer into something, not on the main thread.
    public func ask<T>(_ words: [String], urgency: Int = 0, isWanted: @escaping () -> Bool = { true }, _ make: @escaping (Data) -> T?, _ done: @escaping (Result<T, Failure>) -> Void) {
        let loop = Application.shared.loop
        jobs.append(Job(words: words, urgency: urgency, isWanted: isWanted, run: { answer in
            let made: Result<T, Failure> = answer.flatMap { data in make(data).map { .success($0) } ?? .failure(.said("answer")) }
            loop.post { done(made) }
        }, drop: { done(.failure(.dropped)) }))
        next()
    }
    private func next() {
        guard !isBusy else { return }
        while let best = jobs.indices.max(by: { (jobs[$0].urgency, -$0) < (jobs[$1].urgency, -$1) }) {
            let job = jobs.remove(at: best)
            guard job.isWanted() else { job.drop(); continue }
            isBusy = true
            queue.async { [weak self] in
                guard let self else { return }
                job.run(exchange(job.words))
                Application.shared.loop.post { [weak self] in self?.isBusy = false; self?.next() }
            }
            return
        }
    }

    // MARK: On the queue

    private func exchange(_ words: [String]) -> Result<Data, Failure> {
        if words[0] == "open" { password = words[1] }
        if process == nil {
            guard start() else { return .failure(.ended) }
            if words[0] != "open" {
                guard case .success = talk(["open", password]) else { return .failure(.ended) }
                for change in changes { _ = talk(change) }
            }
        }
        let answer = talk(words)
        if case .success = answer, words[0] == "mark" || words[0] == "unmark" { changes.append(words) }
        return answer
    }
    /// A reader ends when the thread that started it does, so that it never outlives the app. Those of
    /// the queue come and go, and so readers are started by one that stays.
    private static let spawning = NSCondition()
    nonisolated(unsafe) private static var spawns: [() -> Void] = []
    private static let spawner: Thread = {
        let thread = Thread {
            while true {
                spawning.lock()
                while spawns.isEmpty { spawning.wait() }
                let job = spawns.removeFirst()
                spawning.unlock()
                job()
            }
        }
        thread.name = "Page reader starter"
        thread.start()
        return thread
    }()
    private static func spawn(_ job: @escaping () -> Void) {
        _ = spawner
        let done = DispatchSemaphore(value: 0)
        spawning.lock()
        spawns.append { job(); done.signal() }
        spawning.signal()
        spawning.unlock()
        done.wait()
    }
    private func start() -> Bool {
        let new = Process(), toIt = Pipe(), fromIt = Pipe()
        new.executableURL = URL(fileURLWithPath: PictureFile.tool("larkspur-pages"))
        new.arguments = [file]
        (new.standardInput, new.standardOutput, new.standardError) = (toIt, fromIt, FileHandle.nullDevice)
        var started = false
        Self.spawn { started = (try? new.run()) != nil }
        guard started else { return false }
        (process, input, output) = (new, toIt.fileHandleForWriting, fromIt.fileHandleForReading)
        return true
    }
    private func talk(_ words: [String]) -> Result<Data, Failure> {
        guard let process, let input, let output else { return .failure(.ended) }
        // Some documents would keep it busy for ever.
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: limit)
        defer { limit.cancel() }
        func end() -> Result<Data, Failure> {
            process.terminate()
            (self.process, self.input, self.output) = (nil, nil, nil)
            return .failure(.ended)
        }
        let clean = words.map { String($0.map { $0 == "\t" || $0.isNewline ? " " : $0 }) }
        guard (try? input.write(contentsOf: Data((clean.joined(separator: "\t") + "\n").utf8))) != nil else { return end() }
        let fd = output.fileDescriptor
        func take(_ count: Int) -> Data? {
            var data = Data(count: count)
            let done = data.withUnsafeMutableBytes { bytes -> Bool in
                var at = 0
                while at < count {
                    let n = read(fd, bytes.baseAddress! + at, count - at)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { return false }
                    at += n
                }
                return true
            }
            return done ? data : nil
        }
        var head: [UInt8] = []
        while let byte = take(1)?.first, byte != 10, head.count < 100 { head.append(byte) }
        let parts = String(decoding: head, as: UTF8.self).split(separator: " ")
        guard parts.count == 2, let length = Int(parts[1]), length >= 0, let data = length == 0 ? Data() : take(length) else { return end() }
        return parts[0] == "ok" ? .success(data) : .failure(.said(String(decoding: data, as: UTF8.self)))
    }
}
