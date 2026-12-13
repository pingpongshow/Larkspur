import Foundation
@_spi(Shell) import LarkspurKit

/// Keeps choices of the user in a file, which other programs may change too.
final class SettingsStore<Settings: Codable & Equatable> {
    private(set) var settings: Settings
    /// Runs after every change, whoever made it.
    var onChange: () -> Void = {}
    /// Runs once the file has changed.
    var onStored: () -> Void = {}
    private let file: String
    private var watch: FolderWatch?
    private var saving: EventLoop.Timer?

    /// `name` is that of the file, in `~/.config/larkspur`.
    init(_ name: String, initial: @autoclosure () -> Settings) {
        let config = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config"
        file = config + "/larkspur/\(name).json"
        settings = Self.read(file) ?? initial()
        try? FileManager.default.createDirectory(atPath: config + "/larkspur", withIntermediateDirectories: true)
        watch = FolderWatch(config + "/larkspur") { [unowned self] in
            // What was changed here and not saved yet is newer.
            guard saving == nil, let new = Self.read(file), new != settings else { return }
            settings = new
            onChange()
            onStored()
        }
    }
    private static func read(_ file: String) -> Settings? {
        FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
    }

    func change(_ edit: (inout Settings) -> Void) {
        var new = settings
        edit(&new)
        guard new != settings else { return }
        settings = new
        onChange()
        saving?.cancel()
        saving = Application.shared.loop.schedule(after: 0.3) { [unowned self] in save() }
    }
    private func save() {
        saving = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(settings).write(to: URL(fileURLWithPath: file), options: .atomic)
            onStored()
        } catch { FileHandle.standardError.write(Data("cannot save \(file): \(error)\n".utf8)) }
    }
}
typealias WallpaperStore = SettingsStore<WallpaperSettings>
typealias DockStore = SettingsStore<DockSettings>
typealias KeyboardStore = SettingsStore<KeyboardSettings>
