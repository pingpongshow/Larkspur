import Foundation
@_spi(Shell) import LarkspurKit

/// Our app for settings, which is started if it does not run yet.
public enum SettingsApp {
    public static let id = "org.larkspur.Settings", path = "/org/larkspur/Settings"
    /// What can be opened there directly. The order is that of the sidebar.
    public enum Page: String, CaseIterable {
        case wifi, bluetooth, network
        case appearance, wallpaper, dock, displays, menuBar, accessibility
        case notifications, sound
        case keyboard, mouse, trackpad
        case lock, privacy, users, accounts, printers, login, dateTime, language, search, battery, update, about

        public var title: String {
            switch self {
            case .wifi: "Wi-Fi"
            case .bluetooth: "Bluetooth"
            case .network: "Network"
            case .appearance: "Appearance"
            case .wallpaper: "Wallpaper"
            case .dock: "Desktop & Dock"
            case .displays: "Displays"
            case .menuBar: "Menu Bar"
            case .accessibility: "Accessibility"
            case .notifications: "Notifications"
            case .sound: "Sound"
            case .keyboard: "Keyboard"
            case .mouse: "Mouse"
            case .trackpad: "Trackpad"
            case .lock: "Lock Screen"
            case .privacy: "Privacy & Security"
            case .users: "Users"
            case .accounts: "Internet Accounts"
            case .printers: "Printers"
            case .login: "Login Items"
            case .dateTime: "Date & Time"
            case .language: "Language & Region"
            case .search: "Search"
            case .battery: "Battery"
            case .update: "Software Update"
            case .about: "About"
            }
        }
        public var symbol: Symbol {
            switch self {
            case .wifi: .wiFi
            case .bluetooth: .bluetooth
            case .network: .wired
            case .appearance: .contrast
            case .wallpaper: .picture
            case .dock: .dock
            case .displays: .display
            case .menuBar: .controls
            case .accessibility: .person
            case .notifications: .bell
            case .sound: .speaker
            case .keyboard: .keyboard
            case .mouse: .mouse
            case .trackpad: .trackpad
            case .lock: .lock
            case .privacy: .hand
            case .users: .people
            case .accounts: .cloud
            case .printers: .printer
            case .login: .list
            case .dateTime: .calendar
            case .language: .globe
            case .search: .search
            case .battery: .bolt
            case .update: .restart
            case .about: .computer
            }
        }
        /// What people may look for instead, here and in the search.
        public var keywords: [String] {
            switch self {
            case .wifi: ["Wireless", "Internet", "WLAN", "Password", "Hotspot"]
            case .bluetooth: ["Headphones", "Pair", "Wireless Mouse"]
            case .network: ["Ethernet", "Internet", "VPN", "IP Address", "DNS", "Router", "Firewall", "802.1X", "Subnet Mask"]
            case .appearance: ["Dark Mode", "Light Mode", "Accent Color", "Theme"]
            case .wallpaper: ["Background", "Desktop Picture"]
            case .dock: ["Magnification", "Minimize", "Icon Size", "Hide the Dock"]
            case .displays: ["Resolution", "Monitor", "Screen", "Refresh Rate", "Brightness", "Scale", "Larger Text"]
            case .menuBar: ["Control Center", "Status", "Battery Percentage"]
            case .accessibility: ["Reduce Motion", "Screen Reader", "Orca", "Blind", "Animation", "Larger Text", "Zoom"]
            case .notifications: ["Banners", "Alerts", "Do Not Disturb", "Focus"]
            case .sound: ["Alert Sound", "Volume", "Audio", "Output", "Input", "Microphone", "Speaker"]
            case .keyboard: ["Shortcuts", "Modifier Keys", "Layout", "Language", "Key Repeat", "Caps Lock"]
            case .mouse: ["Pointer", "Scroll Direction", "Tracking Speed", "Left-Handed"]
            case .trackpad: ["Tap to Click", "Scroll Direction", "Gestures", "Tracking Speed"]
            case .lock: ["Password", "Turn Displays Off", "Screen Saver", "Require Password", "Sleep", "Security"]
            case .privacy: ["Camera", "Microphone", "Permissions", "Encryption", "Encrypt Disk", "Recovery Key", "Recovery Drive", "FileVault", "BitLocker", "Password"]
            case .users: ["Accounts", "Password", "Administrator", "People", "Family"]
            case .accounts: ["Calendar", "Contacts", "Reminders", "CalDAV", "CardDAV", "Nextcloud", "iCloud", "Fastmail", "Sync"]
            case .printers: ["Print", "Printing", "Scanner", "Paper"]
            case .login: ["Open at Login", "Startup", "Autostart", "Start Automatically"]
            case .dateTime: ["Clock", "Time Zone", "24-Hour Time", "Seconds"]
            case .language: ["Formats", "Country", "Locale", "First Day of the Week"]
            case .search: ["Privacy", "Index", "Excluded Folders"]
            case .battery: ["Energy", "Sleep", "Low Power", "Charging"]
            case .update: ["Upgrade", "New Version", "Update Larkspur", "Go Back", "Version Before"]
            case .about: ["System Information", "Version", "Memory", "Processor", "Computer Name", "Rename"]
            }
        }
    }
    public static func open(_ page: Page? = nil) {
        Application.shared.activationToken(for: id) { token in
            let platform = FilesApp.platform(token)
            let (member, arguments): (String, [BusValue]) = page.map { ("ActivateAction", [.string($0.rawValue), .array("v", []), platform]) } ?? ("Activate", [platform])
            Bus.session.call(id, path, FilesApp.standard, member, arguments, timeout: 15) { result in
                guard case .failure(let error) = result else { return }
                Alert("Settings can’t be opened.", message: error.message, style: .warning).show()
            }
        }
    }
}
