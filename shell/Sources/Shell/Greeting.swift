import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// Once for each login, and not when the shell had to start again.
func greetOnce() {
    guard let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], SoundSettings.store.settings.startup else { return }
    let fd = open(folder + "/larkspur-greeted", O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return }
    close(fd)
    Application.shared.loop.schedule(after: 0.4) { Sound.startup.playAlways() }
}
