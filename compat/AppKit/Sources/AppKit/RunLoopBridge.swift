import Foundation
import CBridge
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Runs the main dispatch queue and Foundation's timers (`Timer.scheduledTimer`,
/// `perform(_:with:afterDelay:)`) inside LarkspurKit's event loop, as AppKit does on a Mac.
enum RunLoopBridge {
    nonisolated(unsafe) private static var joined = false
    static func join() {
        guard !joined else { return }
        joined = true
        let loop = Application.shared.loop
        let queue = _dispatch_get_main_queue_handle_4CF()
        loop.guest = EventLoop.Guest(
            prepare: {
                // Until the next of Foundation's timers, at most.
                let next = CFRunLoopGetNextTimerFireDate(CFRunLoopGetMain(), kCFRunLoopDefaultMode)
                var wait: Int32 = -1
                if next > 0 {
                    let ms = (next - CFAbsoluteTimeGetCurrent()) * 1000
                    wait = Int32(max(0, min(ms.rounded(.up), 3_600_000)))
                }
                return ([pollfd(fd: queue, events: Int16(POLLIN), revents: 0)], wait)
            },
            run: { files in
                if files.first.map({ $0.revents & Int16(POLLIN) != 0 }) ?? false { _dispatch_main_queue_callback_4CF(nil) }
                // Timers that are due, and sources of the run loop.
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: -1))
            })
    }
}

/// LarkspurKit's application, once AppKit needs the window server. Code that only makes
/// views, images or colors, such as tests, then runs without one.
var kitApp: Application {
    RunLoopBridge.join()
    return Application.shared
}
