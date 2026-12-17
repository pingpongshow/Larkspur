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
        case general, storage

        public var title: String {
            switch self {
            case .wifi: tr("Wi-Fi")
            case .bluetooth: tr("Bluetooth")
            case .network: "Network"
            case .appearance: tr("Appearance")
            case .wallpaper: tr("Wallpaper")
            case .dock: tr("Desktop & Dock")
            case .displays: tr("Displays")
            case .menuBar: tr("Menu Bar")
            case .accessibility: tr("Accessibility")
            case .notifications: tr("Notifications")
            case .sound: tr("Sound")
            case .keyboard: tr("Keyboard")
            case .mouse: tr("Mouse")
            case .trackpad: tr("Trackpad")
            case .lock: tr("Lock Screen")
            case .privacy: tr("Privacy & Security")
            case .users: tr("Users")
            case .accounts: tr("Internet Accounts")
            case .printers: tr("Printers")
            case .login: tr("Login Items")
            case .dateTime: tr("Date & Time")
            case .language: tr("Language & Region")
            case .search: tr("Search")
            case .battery: tr("Battery")
            case .update: tr("Software Update")
            case .about: tr("About")
            case .general: tr("General")
            case .storage: tr("Storage")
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
            case .general: .gear
            case .storage: .internalDisk
            }
        }
        /// What people may look for instead, here and in the search.
        public var keywords: [String] {
            switch self {
            case .wifi: ["Wireless", "Internet", "WLAN", "Password", tr("Hotspot")]
            case .bluetooth: ["Headphones", "Pair", tr("Wireless Mouse")]
            case .network: ["Ethernet", "Internet", "VPN", "IP Address", "DNS", "Router", "Firewall", "802.1X", tr("Subnet Mask")]
            case .appearance: ["Dark Mode", "Light Mode", "Accent Color", tr("Theme")]
            case .wallpaper: ["Background", tr("Desktop Picture")]
            case .dock: ["Magnification", "Minimize", "Icon Size", tr("Hide the Dock")]
            case .displays: ["Resolution", "Monitor", "Screen", "Refresh Rate", "Brightness", "Scale", tr("Larger Text")]
            case .menuBar: ["Control Center", "Status", tr("Battery Percentage")]
            case .accessibility: ["Reduce Motion", "Screen Reader", "Orca", "Blind", "Animation", "Larger Text", tr("Zoom")]
            case .notifications: ["Banners", "Alerts", "Do Not Disturb", tr("Focus")]
            case .sound: ["Alert Sound", "Volume", "Audio", "Output", "Input", "Microphone", tr("Speaker")]
            case .keyboard: ["Shortcuts", "Modifier Keys", "Layout", "Language", "Key Repeat", tr("Caps Lock")]
            case .mouse: ["Pointer", "Scroll Direction", "Tracking Speed", tr("Left-Handed")]
            case .trackpad: ["Tap to Click", "Scroll Direction", "Gestures", tr("Tracking Speed")]
            case .lock: ["Password", "Turn Displays Off", "Screen Saver", "Require Password", "Sleep", tr("Security")]
            case .privacy: ["Camera", "Microphone", "Permissions", "Encryption", "Encrypt Disk", "Recovery Key", "Recovery Drive", "FileVault", "BitLocker", tr("Password")]
            case .users: ["Accounts", "Password", "Administrator", "People", tr("Family")]
            case .accounts: ["Calendar", "Contacts", "Reminders", "CalDAV", "CardDAV", "Nextcloud", "Fastmail", tr("Sync")]
            case .printers: ["Print", "Printing", "Scanner", tr("Paper")]
            case .login: ["Open at Login", "Startup", "Autostart", tr("Start Automatically")]
            case .dateTime: ["Clock", "Time Zone", "24-Hour Time", tr("Seconds")]
            case .language: ["Formats", "Country", "Locale", tr("First Day of the Week")]
            case .search: ["Privacy", "Index", tr("Excluded Folders")]
            case .battery: ["Energy", "Sleep", "Low Power", tr("Charging")]
            case .update: ["Upgrade", "New Version", "Update Larkspur", "Go Back", tr("Version Before")]
            case .about: ["System Information", "Version", "Memory", "Processor", "Computer Name", tr("Rename")]
            case .general: ["About", "Software Update", "Storage", "Login Items", "Language & Region", tr("Date & Time")]
            case .storage: ["Disk", "Space", "Free Space", "Documents", "Trash", "Downloads", tr("Recommendations")]
            }
        }
    }
    public static func open(_ page: Page? = nil) {
        Application.shared.activationToken(for: id) { token in
            let platform = FilesApp.platform(token)
            let (member, arguments): (String, [BusValue]) = page.map { ("ActivateAction", [.string($0.rawValue), .array("v", []), platform]) } ?? ("Activate", [platform])
            Bus.session.call(id, path, FilesApp.standard, member, arguments, timeout: 15) { result in
                guard case .failure(let error) = result else { return }
                Alert(tr("Settings can’t be opened."), message: error.message, style: .warning).show()
            }
        }
    }
}

extension Symbol {
    /// A disk inside the computer.
    public static let internalDisk = Symbol(path: "M3.2 11 L5.2 4.6 H14.8 L16.8 11 V15.4 H3.2 Z M3.2 11 H16.8 M13.6 13.2 H13.7 M11.4 13.2 H11.5")
}
