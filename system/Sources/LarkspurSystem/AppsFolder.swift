import Foundation
@_spi(Shell) import LarkspurKit

/// The folder Applications, and Utilities in it. Besides the apps that were put
/// there, they show those that came as packages of the system or from a store,
/// whose files are all over the disk.
public enum AppsFolder {
    public static let path = "/Applications", utilities = path + "/Utilities"
    /// For someone who may not change the one of all users. What is in it shows up there too.
    public static let own = NSHomeDirectory() + "/Applications"
    static let all = [path, utilities, own]

    /// Whether it is right in one of the folders for apps.
    public static func holds(_ file: String) -> Bool { all.contains((file as NSString).deletingLastPathComponent) }
    /// Where something goes that is put into a folder.
    public static func target(_ folder: String) -> String { folder == path && access(path, W_OK) != 0 ? own : folder }
    /// The description of an app that is no bundle, as these folders show it.
    public static func isEntry(_ file: String) -> Bool { file.hasSuffix(".desktop") && DesktopEntry.folders.contains((file as NSString).deletingLastPathComponent) }
    /// In which folder people find it.
    public static func place(of entry: DesktopEntry) -> String {
        if !entry.place.isEmpty { return entry.place == "Utilities" ? utilities : path }
        // Tools for the computer itself. Those for files and settings are for every day.
        let tools: Set = ["TerminalEmulator", "Monitor", "Filesystem", "PackageManager", "HardwareSettings", "Printing", "Network", "RemoteAccess", "Debugger", "Emulator"], own = Set(entry.categories)
        return !own.isDisjoint(with: tools) && (own.contains("System") || own.contains("Settings") || own.contains("Utility")) ? utilities : path
    }
    /// The folder of a file as people know it.
    public static func folder(of file: String) -> String {
        guard isEntry(file), let entry = DesktopEntry(contentsOf: file) else { return (file as NSString).deletingLastPathComponent }
        return place(of: entry)
    }

    /// What a folder holds, also if it is none of these.
    public static func listing(_ folder: String, order: FileOrder = FileOrder(), showsHidden: Bool = false) -> FolderListing {
        guard folder == path || folder == utilities else { return FolderListing(folder, order: order, showsHidden: showsHidden) }
        return FolderListing(folder, watching: [folder, own] + DesktopEntry.folders, order: order, showsHidden: showsHidden) { (read(folder), nil) }
    }
    static func read(_ folder: String) -> [FileEntry] {
        var files = FolderListing.read(folder).files, seen: Set<String> = []
        if folder == path { files += FolderListing.read(own).files.filter(\.isApp) }
        for place in DesktopEntry.folders where !place.hasPrefix(LaunchService.folder) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: place)) ?? [] where name.hasSuffix(".desktop") && seen.insert(name).inserted {
                guard let entry = DesktopEntry(contentsOf: place + "/" + name), !entry.isHidden, !entry.command.isEmpty, Self.place(of: entry) == folder, let file = FileEntry(place + "/" + name) else { continue }
                files.append(file)
            }
        }
        return files
    }
}
