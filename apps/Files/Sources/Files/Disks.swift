import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Disks that can be plugged in and out, and folders of other computers.
final class Disks {
    static let shared = Disks()
    struct Disk: Equatable {
        /// What the system calls it; empty for a folder of another computer.
        var object = "", drive = ""
        var name: String
        /// Nil while it is not in use.
        var mount: String?
        var canEject = false, isRemote = false
        /// The whole of a file that the user opened as a disk, or empty.
        var image = ""
        var isImage: Bool { !image.isEmpty }
    }
    private(set) var all: [Disk] = [] {
        didSet {
            guard all != oldValue else { return }
            onChange(oldValue.compactMap(\.mount).filter { old in !all.contains { $0.mount == old } })
        }
    }
    /// Gets the folders of those that are gone.
    var onChange: (_ gone: [String]) -> Void = { _ in }
    private var subscriptions: [Bus.Subscription] = [], timer: EventLoop.Timer?
    private var plugged: [Disk] = []
    private static let service = "org.freedesktop.UDisks2", prefix = "org.freedesktop.UDisks2."

    func name(of path: String) -> String? { all.first { $0.mount == path }?.name }
    /// The disk that holds a file.
    func disk(of path: String) -> Disk? { all.filter { $0.mount.map { (path + "/").hasPrefix($0 + "/") } ?? false }.max { $0.mount!.count < $1.mount!.count } }

    func start() {
        for (interface, signal) in [("org.freedesktop.DBus.ObjectManager", "InterfacesAdded"), ("org.freedesktop.DBus.ObjectManager", "InterfacesRemoved"),
                                    ("org.freedesktop.DBus.Properties", "PropertiesChanged")] {
            subscriptions.append(Bus.system.subscribe(Self.service, nil, interface, signal) { [weak self] _ in self?.updateSoon() })
        }
        // Their folder does not tell when one comes or goes, but the service does.
        for signal in ["Mounted", "Unmounted"] {
            subscriptions.append(Bus.session.subscribe("org.gtk.vfs.Daemon", nil, "org.gtk.vfs.MountTracker", signal) { [weak self] _ in
                self?.updateRemote()
                // The folder may come a moment later.
                Application.shared.loop.schedule(after: 1) { self?.updateRemote() }
            })
        }
        update()
    }
    private func updateSoon() {
        timer?.cancel()
        timer = Application.shared.loop.schedule(after: 0.15) { [weak self] in self?.update() }
    }
    private func update() {
        Bus.system.call(Self.service, "/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects") { [self] result in
            if case .success(let values) = result, let objects = values.first?.dictionary { plugged = Self.local(objects) } else { plugged = [] }
            updateRemote()
        }
    }
    func updateRemote() { all = plugged + Self.remote() }

    private static func bytes(_ value: BusValue?) -> String {
        String(decoding: (value?.plain.items ?? []).compactMap { $0.int }.prefix { $0 != 0 }.map { UInt8(truncatingIfNeeded: $0) }, as: UTF8.self)
    }
    /// Those that a user plugs in; the computer's own ones are no business of theirs.
    static func local(_ objects: [String: BusValue]) -> [Disk] {
        objects.compactMap { path, value -> Disk? in
            let faces = value.dictionary
            guard let block = faces[prefix + "Block"]?.dictionary, let system = faces[prefix + "Filesystem"]?.dictionary else { return nil }
            let drivePath = block["Drive"]?.string ?? "", drive = objects[drivePath]?.dictionary[prefix + "Drive"]?.dictionary ?? [:]
            guard block["HintIgnore"]?.bool != true, block["HintSystem"]?.bool != true || image(of: path, objects) != nil else { return nil }
            if let part = faces[prefix + "Partition"]?.dictionary, DiskTree.isForSystem(type: part["Type"]?.string ?? "", format: block["IdType"]?.string ?? "") { return nil }
            let mounts = (system["MountPoints"]?.plain.items ?? []).map { bytes($0) }
            let label = [block["HintName"]?.string, block["IdLabel"]?.string].compactMap { $0 }.first { !$0.isEmpty }
            let size = Int64(block["Size"]?.int ?? 0)
            return Disk(object: path, drive: drivePath, name: label ?? tr("\(FileSize.text(size)) Disk"), mount: mounts.first,
                        canEject: drive["Removable"]?.bool == true || drive["Ejectable"]?.bool == true || drive["CanPowerOff"]?.bool == true || mounts.first != nil,
                        image: image(of: path, objects) ?? "")
        }.sorted { ($0.name, $0.object) < ($1.name, $1.object) }
    }

    /// Parts of an image belong to the image as a whole.
    private static func image(of path: String, _ objects: [String: BusValue]) -> String? {
        let faces = objects[path]?.dictionary ?? [:]
        if let loop = faces[prefix + "Loop"]?.dictionary { return loop["SetupByUID"]?.int == Int(getuid()) && getuid() != 0 ? path : nil }
        return faces[prefix + "Partition"]?.dictionary["Table"]?.string.flatMap { $0 == path ? nil : image(of: $0, objects) }
    }

    /// Where the system shows folders of other computers.
    static let remoteFolder = (ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"] ?? "/run/user/\(getuid())") + "/gvfs"
    private static func remote() -> [Disk] {
        ((try? FileManager.default.contentsOfDirectory(atPath: remoteFolder)) ?? []).sorted().map { entry in
            // Such as `smb-share:server=192.168.1.5,share=music`.
            let facts = Dictionary(entry.drop { $0 != ":" }.dropFirst().split(separator: ",").map { pair -> (String, String) in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return (parts.first ?? "", (parts.count > 1 ? parts[1] : "").removingPercentEncoding ?? "")
            }) { a, _ in a }
            let server = facts["server"] ?? facts["host"] ?? tr("Server")
            return Disk(name: facts["share"].map { tr("\($0) on \(server)") } ?? server, mount: remoteFolder + "/" + entry, canEject: true, isRemote: true)
        }
    }

    // MARK: Use

    /// Makes a disk usable and tells where it is.
    func mount(_ disk: Disk, on window: Window?, _ done: @escaping (String) -> Void) {
        if let mount = disk.mount { return done(mount) }
        Bus.system.call(Self.service, disk.object, Self.prefix + "Filesystem", "Mount", [.array("{sv}", [])], timeout: 60, canAsk: true) { [self] result in
            switch result {
            case .success(let values):
                updateSoon()
                if let path = values.first?.string { done(path) }
            case .failure(let error): Self.tell("“\(disk.name)” can’t be opened.", error, window)
            }
        }
    }
    func eject(_ disk: Disk, on window: Window?) {
        if disk.isRemote, let mount = disk.mount { return Servers.disconnect(mount, name: disk.name, on: window) }
        // All parts of a disk go together.
        let parts = all.filter { disk.isImage ? $0.image == disk.image : disk.drive != "/" && !disk.drive.isEmpty ? $0.drive == disk.drive : $0.object == disk.object }.filter { $0.mount != nil }
        func next(_ rest: ArraySlice<Disk>) {
            guard let part = rest.first else {
                if disk.isImage {
                    // The file itself is let go too, unless another part of it is in use.
                    Bus.system.call(Self.service, disk.image, Self.prefix + "Loop", "Delete", [.array("{sv}", [])], timeout: 30, canAsk: true) { [self] _ in updateSoon() }
                    return
                }
                guard !disk.drive.isEmpty, disk.drive != "/" else { return updateSoon() }
                // Not every disk can do this, and it is safe to pull out already.
                Bus.system.call(Self.service, disk.drive, Self.prefix + "Drive", "Eject", [.array("{sv}", [])], timeout: 30) { [self] _ in updateSoon() }
                return
            }
            Bus.system.call(Self.service, part.object, Self.prefix + "Filesystem", "Unmount", [.array("{sv}", [])], timeout: 120, canAsk: true) { result in
                if case .failure(let error) = result {
                    if error.name.hasSuffix("DeviceBusy") {
                        Alert(tr("“\(disk.name)” wasn’t ejected because one or more apps may be using it."), message: tr("Quit apps that have files of this disk open, and try again."), style: .warning)
                            .show(on: Operations.usable(window))
                    } else { Self.tell(tr("“\(disk.name)” can’t be ejected."), error, window) }
                    return
                }
                next(rest.dropFirst())
            }
        }
        next(parts[...])
    }
    private static func tell(_ title: String, _ error: BusError, _ window: Window?) {
        // The user closed the question for a password.
        if error.name.hasSuffix("NotAuthorizedDismissed") { return }
        Alert(title, message: error.message, style: .warning).show(on: Operations.usable(window))
    }
}
