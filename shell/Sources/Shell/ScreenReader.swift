import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Keeps the screen reader (Orca) running for as long as the user wants it.
final class ScreenReader {
    static let shared = ScreenReader()
    private var process: Process?, started = 0.0, failures = 0

    func start() {
        AppearanceSettings.store.onChange = { [unowned self] in update() }
        Application.shared.loop.acceptPosts()
        update()
    }
    private func update() {
        let wanted = AppearanceSettings.store.settings.screenReader == true
        if wanted, process == nil { failures = 0; run() }
        if !wanted, let process {
            self.process = nil
            process.terminate()
        }
    }
    private func run() {
        guard let orca = Launcher.find("orca") else { return }
        let new = Process()
        new.executableURL = URL(fileURLWithPath: orca)
        new.arguments = ["--replace"]
        (new.standardOutput, new.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        new.terminationHandler = { [weak self] ended in Application.shared.loop.post { self?.ended(ended) } }
        started = Date().timeIntervalSince1970
        guard (try? new.run()) != nil else { return }
        process = new
    }
    /// Somebody depends on it, so it comes back; but not for ever if it cannot run.
    private func ended(_ old: Process) {
        guard process === old else { return }
        process = nil
        failures = Date().timeIntervalSince1970 - started > 30 ? 0 : failures + 1
        guard failures < 5 else { return }
        Application.shared.loop.schedule(after: Double(failures) * 0.5 + 0.1) { [self] in if process == nil, AppearanceSettings.store.settings.screenReader == true { run() } }
    }
}
