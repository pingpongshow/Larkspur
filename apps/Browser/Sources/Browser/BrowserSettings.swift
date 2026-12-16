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
    /// Tabs in a bar above the page, or in the sidebar.
    var tabsInSidebar = false
    /// The color of the page behind its tab, and the icons of sites in tabs.
    var colorsTabBar = true, showsTabIcons = true
    /// Tabs not looked at for so many days close by themselves; 0 for never. Pinned ones stay.
    var closesTabs = 0
    var showsFavoritesBar = false
    /// What happens to windows a page opens by itself: "notify", "block" or "allow".
    var popUps = PopUps.notify
    var start = StartLook()
    /// What the start page shows.
    struct StartLook: Codable, Equatable {
        var favorites = true, often = true, later = true, privacy = true, closed = true
        /// "" for none, "wallpaper" for that of the desktop, or a picture's path.
        var background = ""
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self), first = StartLook()
            favorites = try c.decodeIfPresent(Bool.self, forKey: .favorites) ?? first.favorites
            often = try c.decodeIfPresent(Bool.self, forKey: .often) ?? first.often
            later = try c.decodeIfPresent(Bool.self, forKey: .later) ?? first.later
            privacy = try c.decodeIfPresent(Bool.self, forKey: .privacy) ?? first.privacy
            closed = try c.decodeIfPresent(Bool.self, forKey: .closed) ?? first.closed
            background = try c.decodeIfPresent(String.self, forKey: .background) ?? first.background
        }
    }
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
        tabsInSidebar = try c.decodeIfPresent(Bool.self, forKey: .tabsInSidebar) ?? first.tabsInSidebar
        colorsTabBar = try c.decodeIfPresent(Bool.self, forKey: .colorsTabBar) ?? first.colorsTabBar
        showsTabIcons = try c.decodeIfPresent(Bool.self, forKey: .showsTabIcons) ?? first.showsTabIcons
        closesTabs = try c.decodeIfPresent(Int.self, forKey: .closesTabs) ?? first.closesTabs
        showsFavoritesBar = try c.decodeIfPresent(Bool.self, forKey: .showsFavoritesBar) ?? first.showsFavoritesBar
        start = try c.decodeIfPresent(StartLook.self, forKey: .start) ?? first.start
        popUps = try c.decodeIfPresent(String.self, forKey: .popUps) ?? first.popUps
    }
}
