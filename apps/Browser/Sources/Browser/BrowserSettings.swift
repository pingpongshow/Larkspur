import Foundation
import LarkspurSystem

struct BrowserSettings: Codable, Equatable {
    var engine = "DuckDuckGo"
    var home = ""
    /// Asks the search engine for proposals while one writes.
    var suggests = true
    /// What starts with the app: "page" or the "tabs" of the last time.
    var opens = "page"
    var downloads = ""
    var blocks = true, keepsPasswords = true, showsSidebar = false, sidebarWidth = 260.0
    var reader = Reader.Look()
    static let store = SettingsStore<BrowserSettings>("browser", initial: .init())
    static var now: BrowserSettings { store.settings }

    init() {}
    /// What an older version did not know keeps its first value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), first = BrowserSettings()
        engine = try c.decodeIfPresent(String.self, forKey: .engine) ?? first.engine
        home = try c.decodeIfPresent(String.self, forKey: .home) ?? first.home
        suggests = try c.decodeIfPresent(Bool.self, forKey: .suggests) ?? first.suggests
        opens = try c.decodeIfPresent(String.self, forKey: .opens) ?? first.opens
        downloads = try c.decodeIfPresent(String.self, forKey: .downloads) ?? first.downloads
        blocks = try c.decodeIfPresent(Bool.self, forKey: .blocks) ?? first.blocks
        keepsPasswords = try c.decodeIfPresent(Bool.self, forKey: .keepsPasswords) ?? first.keepsPasswords
        showsSidebar = try c.decodeIfPresent(Bool.self, forKey: .showsSidebar) ?? first.showsSidebar
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? first.sidebarWidth
        reader = try c.decodeIfPresent(Reader.Look.self, forKey: .reader) ?? first.reader
    }
}
