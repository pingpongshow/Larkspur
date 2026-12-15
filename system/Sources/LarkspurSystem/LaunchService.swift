import Foundation
@_spi(Shell) import LarkspurKit

/// Makes the apps that are bundles known to everything that starts apps: ours,
/// and those of other makers, which look for them where Linux desktops keep
/// them. The shell runs it, for one user.
public final class LaunchService {
    public static let shared = LaunchService()
    /// Where the descriptions are kept. The window server tells other programs.
    public static let folder: String = {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        return data + "/larkspur/apps"
    }()
    /// Apps came, went or changed.
    public var onChange: () -> Void = {}
    private var watches: [FolderWatch] = [], isWorking = false, isStale = false, tries = 0
    private init() {}

    public func start() {
        watches = AppsFolder.all.map { FolderWatch($0) { [weak self] in self?.tries = 0; self?.update() } }
        KnownApps.store.onChange = { [weak self] in self?.update() }
        update()
    }
    public func update() {
        if isWorking { isStale = true; return }
        (isWorking, isStale) = (true, false)
        let more = KnownApps.store.settings.elsewhere
        Application.shared.loop.inBackground({ () -> (changed: Bool, isWaiting: Bool) in
            let (apps, isWaiting) = Self.find(more)
            return (Self.write(apps, to: Self.folder), isWaiting)
        }) { [self] result in
            isWorking = false
            if result.changed { DesktopEntry.forget(); onChange() }
            if isStale { return update() }
            // One that is just being copied by a program that does not do it at once.
            if result.isWaiting, tries < 30 { tries += 1; Application.shared.loop.schedule(after: 2) { [weak self] in self?.update() } }
        }
    }

    /// Makes sure that an app is known, wherever it is, and tells by what name.
    public func keep(_ app: AppBundle) -> String? {
        guard case .success = app.program else { return nil }
        if let known = DesktopEntry.find(app.id) { return known.id }
        KnownApps.store.change { $0.note(app.path) }
        _ = Self.write(Self.find(KnownApps.store.settings.elsewhere).apps, to: Self.folder)
        DesktopEntry.forget()
        return DesktopEntry.find(app.id)?.id
    }

    /// The apps in all places, the first of several with the same identifier.
    static func find(_ more: [String], in folders: [String] = AppsFolder.all) -> (apps: [AppBundle], isWaiting: Bool) {
        var seen: Set<String> = [], out: [AppBundle] = [], isWaiting = false
        let paths = folders.flatMap { folder in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }.map { folder + "/" + $0 } }
        for path in paths + more {
            guard let app = AppBundle(path) else { if !more.contains(path) { isWaiting = true }; continue }
            if case .failure = app.program { continue }
            if seen.insert(app.id).inserted { out.append(app) }
        }
        return (out, isWaiting)
    }

    /// Returns whether anything is new.
    static func write(_ apps: [AppBundle], to folder: String) -> Bool {
        let files = FileManager.default, entries = folder + "/applications", kinds = folder + "/mime", packages = kinds + "/packages"
        try? files.createDirectory(atPath: entries, withIntermediateDirectories: true)
        var hasChanged = false
        func put(_ text: String, _ path: String) {
            guard (try? String(contentsOfFile: path, encoding: .utf8)) != text else { return }
            hasChanged = true
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        // What the system knows without these apps, or their own kinds would vanish again.
        let known = FileKinds(roots: FileKinds.usual)
        var wanted: Set<String> = ["mimeinfo.cache"], byKind: [String: [String]] = [:], own: [(kind: String, ending: String, name: String)] = []
        for app in apps {
            put(app.desktopFile(known.kind(ofFileNamed:)), "\(entries)/\(app.id).desktop")
            wanted.insert(app.id + ".desktop")
            for kind in app.kinds(known.kind(ofFileNamed:)) { byKind[kind, default: []].append(app.id + ".desktop") }
            for documents in app.documents {
                for ending in documents.endings where known.kind(ofFileNamed: "a." + ending) == nil {
                    own.append((documents.kinds.first ?? app.kind(ofEnding: ending), ending, documents.name.isEmpty ? tr("\(app.name) document") : documents.name))
                }
            }
        }
        for file in (try? files.contentsOfDirectory(atPath: entries)) ?? [] where !wanted.contains(file) {
            hasChanged = true
            try? files.removeItem(atPath: entries + "/" + file)
        }
        put("[MIME Cache]\n" + byKind.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.joined(separator: ";"));\n" }.joined(), entries + "/mimeinfo.cache")

        // Kinds of documents that nobody else has heard of.
        func xml(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        let types = Dictionary(grouping: own, by: \.kind).sorted { $0.key < $1.key }.map { kind, all in
            "  <mime-type type=\"\(xml(kind))\">\n    <comment>\(xml(all[0].name))</comment>\n" + Set(all.map(\.ending)).sorted().map { "    <glob pattern=\"*.\(xml($0))\"/>\n" }.joined() + "  </mime-type>\n"
        }
        let list = packages + "/larkspur-apps.xml", text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<mime-info xmlns=\"http://www.freedesktop.org/standards/shared-mime-info\">\n" + types.joined() + "</mime-info>\n"
        if files.fileExists(atPath: list) || !types.isEmpty, (try? String(contentsOfFile: list, encoding: .utf8)) != text {
            try? files.createDirectory(atPath: packages, withIntermediateDirectories: true)
            put(text, list)
            let update = Process()
            update.executableURL = URL(fileURLWithPath: "/usr/bin/update-mime-database")
            update.arguments = [kinds]
            (update.standardOutput, update.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            if (try? update.run()) != nil { update.waitUntilExit() }
        }
        return hasChanged
    }
}

/// The apps that the user has opened once, and so trusts.
public struct KnownApps: Codable, Equatable {
    public internal(set) var trusted: [String] = []
    /// Those that are not in a folder for apps.
    public internal(set) var elsewhere: [String] = []
    public static let store = SettingsStore("known-apps", initial: KnownApps())

    /// What an app is remembered by that did not come with the system, or from
    /// its stores. Nil for all others.
    static func stranger(_ entry: DesktopEntry) -> String? {
        if !entry.bundle.isEmpty {
            // Those that belong to the system were put there by an administrator's own hand.
            var info = stat()
            if entry.bundle.hasPrefix(AppsFolder.path + "/"), stat(entry.bundle, &info) == 0, info.st_uid == 0 { return nil }
            return AppBundle(entry.bundle)?.fingerprint
        }
        let path = URL(fileURLWithPath: entry.path).resolvingSymlinksInPath().path, folder = (path as NSString).deletingLastPathComponent
        if folder.hasPrefix("/usr/") || folder.hasPrefix("/var/lib/") || DesktopEntry.folders.contains(where: { $0 == folder || URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == folder }) { return nil }
        // From a store, which checked that it is what its maker gave it. Only what Flatpak
        // itself has unpacked for this user, and not a file that was put next to it.
        for store in DesktopEntry.stores where folder.hasPrefix(store + "/app/\(entry.id)/") { return nil }
        // These are short, so all of it is remembered.
        return String(decoding: (FileManager.default.contents(atPath: path) ?? Data()).prefix(65536), as: UTF8.self)
    }
    /// Those of these files that are apps which were opened before.
    public static func trusted(_ files: [String]) -> Set<String> {
        Set(files.filter { path in AppBundle(path)?.fingerprint.map(store.settings.trusted.contains) ?? false })
    }
    /// What trusted apps became when they were copied, or moved to another disk,
    /// is trusted, too. Those in the trash are not made known.
    public static func keepTrust(_ trusted: Set<String>, _ moves: [(from: String, to: String)]) {
        for (from, to) in moves where trusted.contains(from) {
            guard let app = AppBundle(to), let print = app.fingerprint else { continue }
            store.change {
                $0.trust(print)
                if Trash.origin(of: to) == nil { $0.note(app.path) }
            }
        }
    }
    static func trust(_ stranger: String, _ entry: DesktopEntry) {
        store.change {
            $0.trust(stranger)
            $0.note(entry.bundle)
        }
    }
    private mutating func trust(_ stranger: String) { trusted = (trusted.filter { $0 != stranger } + [stranger]).suffix(1000) }
    /// Makes one known that is not in a folder for apps, so that the Dock can keep it.
    public mutating func note(_ bundle: String) {
        elsewhere.removeAll { $0 == bundle || !AppBundle.isBundle($0) }
        if !bundle.isEmpty, !AppsFolder.all.contains((bundle as NSString).deletingLastPathComponent) { elsewhere = (elsewhere + [bundle]).suffix(200) }
    }
}
