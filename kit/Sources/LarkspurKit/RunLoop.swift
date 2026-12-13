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

    public static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    @discardableResult
    public func schedule(after delay: Double, every interval: Double? = nil, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(Self.now + delay, interval, action)
        timers.append(timer)
        return timer
    }

    public func whenReadable(_ fd: Int32, _ action: @escaping () -> Void) { readers[fd] = action }
    public func stopReading(_ fd: Int32) { readers[fd] = nil }

    /// Sleeps until something happens, then runs what is due.
    /// Returns the poll events seen on `display`.
    func wait(display: Int32, events: Int16) -> Int16 {
        timers.removeAll { !$0.isValid }
        let timeout = timers.map(\.deadline).min().map { max(0, ($0 - Self.now) * 1000).rounded(.up) }
        let files = Array(readers.keys)
        var polls = [pollfd(fd: display, events: events, revents: 0)]
            + files.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        if poll(&polls, nfds_t(polls.count), timeout.map { Int32(min($0, 1e6)) } ?? -1) < 0 { return 0 }
        for p in polls.dropFirst() where p.revents != 0 { readers[p.fd]?() }
        return polls[0].revents
    }

    func runTimers() {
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
