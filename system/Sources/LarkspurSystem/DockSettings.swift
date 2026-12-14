import Foundation
@_spi(Shell) import LarkspurKit

/// What the user chose for the Dock.
public struct DockSettings: Codable, Equatable {
    public struct Stack: Codable, Equatable {
        public enum Display: String, Codable { case stack, folder }
        public enum Style: String, Codable { case automatic, fan, grid, list }
        public enum Order: String, Codable { case name, added, modified, kind }
        public var path: String
        public var display = Display.stack, style = Style.automatic, order = Order.added

        public init(path: String) { self.path = path }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            display = (try? c.decode(Display.self, forKey: .display)) ?? .stack
            style = (try? c.decode(Style.self, forKey: .style)) ?? .automatic
            order = (try? c.decode(Order.self, forKey: .order)) ?? .added
        }
    }
    public enum Edge: String, Codable, CaseIterable {
        case left, bottom, right
    }

    /// How windows go into the Dock. The window server reads this.
    public enum Effect: String, Codable, CaseIterable { case genie, scale }

    public static let store = SettingsStore<DockSettings>("dock", initial: .initial())

    public static let sizes = 16.0...128.0
    public var edge = Edge.bottom
    /// Of an icon, in points, as long as all of them fit.
    public var size = 50.0
    public var magnifies = true
    public var magnifiedSize = 112.0
    public var hides = false
    public var bounces = true
    public var minimizeEffect = Effect.genie
    public var showsIndicators = true
    /// Desktop entries, in order.
    public var apps: [String] = []
    public var stacks: [Stack] = []

    public init() {}
    /// A file of an older or newer version may lack some.
    public init(from decoder: Decoder) throws {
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

    /// How much of the screen windows leave free for a Dock with such icons.
    public static func reserved(for size: Double) -> Double { (size < 32 ? 4 : 6) + size + 2 * max(4, (size * 0.15).rounded()) + 4 }

    /// For somebody who has not chosen anything yet.
    public static func initial() -> DockSettings {
        var out = DockSettings()
        let groups = [["org.larkspur.Files", "org.gnome.Nautilus", "org.kde.dolphin", "thunar"],
                      // Only there while the system runs from its USB stick.
                      ["org.larkspur.Installer"], ["org.larkspur.Browser", "firefox", "firefox-esr", "org.mozilla.firefox", "chromium", "google-chrome"],
                      ["thunderbird", "org.gnome.Geary"],
                      ["org.larkspur.TextEditor", "org.gnome.TextEditor", "org.kde.kate"], ["org.larkspur.Terminal", "foot", "org.gnome.Console", "org.gnome.Terminal", "xterm"], ["org.larkspur.Settings"]]
        out.apps = groups.compactMap { $0.first { DesktopEntry.find($0) != nil } }
        let downloads = UserFolder.downloads.path ?? NSHomeDirectory() + "/Downloads"
        if FileManager.default.fileExists(atPath: downloads) { out.stacks = [Stack(path: downloads)] }
        return out
    }
}
