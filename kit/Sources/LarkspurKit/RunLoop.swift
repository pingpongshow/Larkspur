import CWayland
import Foundation

/// Waits for the window server, timers and other files at once.
@_spi(Shell) public final class EventLoop {
    public final class Timer {
        fileprivate var deadline: Double
        fileprivate let interval: Double?
        fileprivate let action: () -> Void
        fileprivate(set) var isValid = true
        fileprivate init(_ deadline: Double, _ interval: Double?, _ action: @escaping () -> Void) {
            self.deadline = deadline; self.interval = interval; self.action = action
        }
        public func cancel() { isValid = false }
    }

    private var timers: [Timer] = []
    private var readers: [Int32: () -> Void] = [:]

    // What other threads want done here.
    private let lock = NSLock()
    private var posted: [() -> Void] = []
    private lazy var wake: (read: Int32, write: Int32) = {
        var ends: [Int32] = [-1, -1]
        guard cwl_pipe(&ends) == 0 else { fatalError("Out of files") }
        for end in ends { _ = fcntl(end, F_SETFL, O_NONBLOCK) }
        whenReadable(ends[0]) { [unowned self] in runPosted(ends[0]) }
        return (ends[0], ends[1])
    }()
    private func runPosted(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 64)
        while read(fd, &bytes, bytes.count) > 0 {}
        let actions = lock.withLock { () -> [() -> Void] in
            defer { posted = [] }
            return posted
        }
        for action in actions { action() }
    }

    /// Runs `work` on another thread and then `done` with its result here.
    public func inBackground<T>(_ work: @escaping () -> T, then done: @escaping (T) -> Void) {
        let end = wake.write
        DispatchQueue.global().async { [self] in
            let result = work()
            lock.withLock { posted.append { done(result) } }
            var byte: UInt8 = 1
            _ = write(end, &byte, 1)
        }
    }

    /// Runs something here, from any thread. Call `acceptPosts` here before.
    public func post(_ action: @escaping () -> Void) {
        lock.withLock { posted.append(action) }
        var byte: UInt8 = 1
        _ = write(wake.write, &byte, 1)
    }
    /// Prepares the loop for `post`.
    public func acceptPosts() { _ = wake }

    public static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    @discardableResult
    public func schedule(after delay: Double, every interval: Double? = nil, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(Self.now + delay, interval, action)
        timers.append(timer)
        return timer
    }

    /// Another loop that lives in this one, such as that of GLib. `prepare` says which files
    /// it waits for and for how many milliseconds at most, or -1; `run` gets what became of them.
    public struct Guest {
        public var prepare: () -> (files: [pollfd], wait: Int32), run: ([pollfd]) -> Void
        public init(prepare: @escaping () -> (files: [pollfd], wait: Int32), run: @escaping ([pollfd]) -> Void) { (self.prepare, self.run) = (prepare, run) }
    }
    public var guest: Guest?
    private var guestFiles: [pollfd]?

    public func whenReadable(_ fd: Int32, _ action: @escaping () -> Void) { readers[fd] = action }
    public func stopReading(_ fd: Int32) { readers[fd] = nil }

    /// Sleeps until something happens, then runs what is due.
    /// Returns the poll events seen on `display`.
    func wait(display: Int32, events: Int16) -> Int16 {
        timers.removeAll { !$0.isValid }
        var timeout = timers.map(\.deadline).min().map { max(0, ($0 - Self.now) * 1000).rounded(.up) }
        let files = Array(readers.keys)
        var polls = [pollfd(fd: display, events: events, revents: 0)]
            + files.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        let own = polls.count
        if let (more, wait) = guest?.prepare() {
            polls += more
            if wait >= 0 { timeout = min(timeout ?? .infinity, Double(wait)) }
        }
        // It runs with the timers, when nobody is in the middle of reading from the window server.
        defer { if guest != nil { guestFiles = Array(polls[own...]) } }
        if poll(&polls, nfds_t(polls.count), timeout.map { Int32(min($0, 1e6)) } ?? -1) < 0 { return 0 }
        for p in polls[1..<own] where p.revents != 0 { readers[p.fd]?() }
        return polls[0].revents
    }

    func runTimers() {
        if let files = guestFiles { guestFiles = nil; guest?.run(files) }
        let now = Self.now
        for timer in timers where timer.isValid && timer.deadline <= now {
            if let interval = timer.interval {
                // After a long sleep, continue from now; do not catch up.
                timer.deadline = max(timer.deadline + interval, now)
            } else {
                timer.isValid = false
            }
            timer.action()
        }
    }
}

/// Runs something at a time of day. Other timers stand still while the computer
/// sleeps, and know nothing of a clock that is set; this one does not.
@_spi(Shell) public final class WakeUp {
    private let fd: Int32, action: () -> Void
    /// `action` also runs when the clock was set. Look at the time again then.
    public init(_ action: @escaping () -> Void) {
        (self.action, fd) = (action, cwl_wake_open())
        guard fd >= 0 else { return }
        Application.shared.loop.whenReadable(fd) { [weak self] in self?.fired() }
    }
    deinit { if fd >= 0 { Application.shared.loop.stopReading(fd); close(fd) } }
    public func set(_ date: Date?) { if fd >= 0 { cwl_wake_set(fd, date.map { max($0.timeIntervalSince1970, 1) } ?? 0) } }
    private func fired() {
        var count: UInt64 = 0
        _ = read(fd, &count, 8)
        action()
    }
}
