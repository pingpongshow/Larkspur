import Foundation
@_spi(Shell) import LarkspurKit

/// How everything looks. The window server reads this and tells the apps.
public struct AppearanceSettings: Codable, Equatable {
    public enum Mode: String, Codable, CaseIterable {
        /// Dark between sunset and sunrise.
        case light, dark, automatic
        public var title: String {
            switch self {
            case .light: tr("Light")
            case .dark: tr("Dark")
            case .automatic: tr("Automatic")
            }
        }
    }
    /// None of them is there until it was chosen.
    public var mode: Mode?, accent: String?, reduceMotion: Bool?, screenReader: Bool?
    /// The keyboard on the screen shows at all times, not only for typing by touch.
    public var screenKeyboard: Bool?

    public static let store = SettingsStore<AppearanceSettings>("appearance", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try? c.decode(Mode.self, forKey: .mode)
        accent = try? c.decode(String.self, forKey: .accent)
        screenReader = try? c.decode(Bool.self, forKey: .screenReader)
        reduceMotion = try? c.decode(Bool.self, forKey: .reduceMotion)
        screenKeyboard = try? c.decode(Bool.self, forKey: .screenKeyboard)
    }
}

/// What the search leaves out. Its service watches the file.
public struct SearchSettings: Codable, Equatable {
    public var excluded: [String] = []
    /// It also reads what is in documents.
    public var contents = true
    public static let store = SettingsStore<SearchSettings>("search", initial: .init())
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        excluded = (try? c.decode([String].self, forKey: .excluded)) ?? []
        contents = (try? c.decode(Bool.self, forKey: .contents)) ?? true
    }
}

extension SoundSettings { public static let store = SettingsStore<SoundSettings>("sound", initial: .init()) }

/// Linux apps look elsewhere for what the user chose.
public enum LinuxSettings {
    private static var waiting: [String: [(key: String, value: String)]] = [:]
    private static var isBusy = false

    /// Values as GSettings writes them, so text needs quotes.
    public static func set(_ schema: String, _ values: [(key: String, value: String)]) {
        let keys = Set(values.map(\.key))
        waiting[schema] = (waiting[schema] ?? []).filter { !keys.contains($0.key) } + values
        carryOn()
    }
    /// One after the other, so that the last one counts.
    private static func carryOn() {
        guard !isBusy, !waiting.isEmpty else { return }
        isBusy = true
        let now = waiting
        waiting = [:]
        Application.shared.loop.inBackground({
            for (schema, values) in now {
                for (key, value) in values {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/gsettings")
                    process.arguments = ["set", schema, key, value]
                    (process.standardError, process.standardOutput) = (FileHandle.nullDevice, FileHandle.nullDevice)
                    if (try? process.run()) != nil { process.waitUntilExit() }
                }
            }
        }) { _ in
            isBusy = false
            carryOn()
        }
    }

    /// What the window server said, for them too.
    public static func followTheme() {
        let dark = Theme.appearance == .dark
        set("org.gnome.desktop.interface", [
            ("color-scheme", dark ? "'prefer-dark'" : "'default'"), ("gtk-theme", dark ? "'Adwaita-dark'" : "'Adwaita'"),
            ("accent-color", "'\(Theme.accentColor.rawValue)'"), ("enable-animations", Theme.reducesMotion ? "false" : "true"),
        ])
    }
}
