import Foundation
@_spi(Shell) import LarkspurKit

/// What the user chose for the Dock.
struct DockSettings: Codable, Equatable {
    struct Stack: Codable, Equatable {
        enum Display: String, Codable { case stack, folder }
        enum Style: String, Codable { case automatic, fan, grid, list }
        enum Order: String, Codable { case name, added, modified, kind }
        var path: String
        var display = Display.stack, style = Style.automatic, order = Order.added

        init(path: String) { self.path = path }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            display = (try? c.decode(Display.self, forKey: .display)) ?? .stack
            style = (try? c.decode(Style.self, forKey: .style)) ?? .automatic
            order = (try? c.decode(Order.self, forKey: .order)) ?? .added
        }
    }
    enum Edge: String, Codable, CaseIterable {
        case left, bottom, right
        var screen: ScreenEdge { switch self { case .left: .left; case .bottom: .bottom; case .right: .right } }
    }

    static let sizes = 16.0...128.0
    var edge = Edge.bottom
    /// Of an icon, in points, as long as all of them fit.
    var size = 50.0
    var magnifies = true
    var magnifiedSize = 112.0
    var hides = false
    var bounces = true
    var showsIndicators = true
    /// Desktop entries, in order.
    var apps: [String] = []
    var stacks: [Stack] = []

    init() {}
    /// A file of an older or newer version may lack some.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.edge, &edge); read(.size, &size); read(.magnifies, &magnifies); read(.magnifiedSize, &magnifiedSize)
        read(.hides, &hides); read(.bounces, &bounces); read(.showsIndicators, &showsIndicators); read(.apps, &apps); read(.stacks, &stacks)
        func fit(_ v: Double, _ usual: Double) -> Double { v.isFinite ? max(Self.sizes.lowerBound, min(Self.sizes.upperBound, v)) : usual }
        (size, magnifiedSize) = (fit(size, 50), fit(magnifiedSize, 112))
        // The same thing twice would be one icon in two places.
        var seen: Set<String> = []
        apps = apps.filter { !$0.isEmpty && seen.insert($0).inserted }
        seen = []
        stacks = stacks.filter { $0.path.hasPrefix("/") && seen.insert($0.path).inserted }
    }

    /// For somebody who has not chosen anything yet.
    static func initial() -> DockSettings {
        var out = DockSettings()
        let groups = [["firefox", "firefox-esr", "org.mozilla.firefox", "chromium", "google-chrome"],
                      ["org.gnome.Nautilus", "org.kde.dolphin", "thunar"], ["thunderbird", "org.gnome.Geary"],
                      ["org.gnome.TextEditor", "org.kde.kate"], ["foot", "org.gnome.Console", "org.gnome.Terminal", "xterm"]]
        out.apps = groups.compactMap { $0.first { DesktopEntry.find($0) != nil } }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory() + "/Downloads"
        if FileManager.default.fileExists(atPath: downloads) { out.stacks = [Stack(path: downloads)] }
        return out
    }
}

/// Keeps them in a file, which other programs may change too.
final class DockStore {
    private(set) var settings: DockSettings
    /// Runs after every change, whoever made it.
    var onChange: () -> Void = {}
    private let file: String
    private var watch: FolderWatch?
    private var saving: EventLoop.Timer?

    init() {
        let config = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config"
        file = config + "/larkspur/dock.json"
        settings = Self.read(file) ?? .initial()
        try? FileManager.default.createDirectory(atPath: config + "/larkspur", withIntermediateDirectories: true)
        watch = FolderWatch(config + "/larkspur") { [unowned self] in
            // What was changed here and not saved yet is newer.
            guard saving == nil, let new = Self.read(file), new != settings else { return }
            settings = new
            onChange()
        }
    }
    private static func read(_ file: String) -> DockSettings? {
        FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(DockSettings.self, from: $0) }
    }

    func change(_ edit: (inout DockSettings) -> Void) {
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
        do { try encoder.encode(settings).write(to: URL(fileURLWithPath: file), options: .atomic) }
        catch { FileHandle.standardError.write(Data("cannot save \(file): \(error)\n".utf8)) }
    }
}
