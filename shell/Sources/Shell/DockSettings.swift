import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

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

    /// How windows go into the Dock. The window server reads this.
    enum Effect: String, Codable, CaseIterable { case genie, scale }

    static let sizes = 16.0...128.0
    var edge = Edge.bottom
    /// Of an icon, in points, as long as all of them fit.
    var size = 50.0
    var magnifies = true
    var magnifiedSize = 112.0
    var hides = false
    var bounces = true
    var minimizeEffect = Effect.genie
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
        read(.hides, &hides); read(.bounces, &bounces); read(.minimizeEffect, &minimizeEffect); read(.showsIndicators, &showsIndicators); read(.apps, &apps); read(.stacks, &stacks)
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
        let groups = [["org.larkspur.Files", "org.gnome.Nautilus", "org.kde.dolphin", "thunar"], ["firefox", "firefox-esr", "org.mozilla.firefox", "chromium", "google-chrome"],
                      ["thunderbird", "org.gnome.Geary"],
                      ["org.gnome.TextEditor", "org.kde.kate"], ["foot", "org.gnome.Console", "org.gnome.Terminal", "xterm"]]
        out.apps = groups.compactMap { $0.first { DesktopEntry.find($0) != nil } }
        let downloads = UserFolder.downloads.path ?? NSHomeDirectory() + "/Downloads"
        if FileManager.default.fileExists(atPath: downloads) { out.stacks = [Stack(path: downloads)] }
        return out
    }
}

// Where the shell keeps its choices.
typealias WallpaperStore = SettingsStore<WallpaperSettings>
typealias DockStore = SettingsStore<DockSettings>
typealias KeyboardStore = SettingsStore<KeyboardSettings>
