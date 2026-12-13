import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Lets other programs show files here, also this one started again.
enum Service {
    private static let name = FilesApp.id, path = FilesApp.path
    private static let standard = "org.freedesktop.FileManager1", standardPath = "/org/freedesktop/FileManager1"

    /// If it runs already, that one takes over and this one ends.
    static func start(_ places: [String], inBackground: Bool, inNewWindow: Bool) {
        let here = FileManager.default.currentDirectoryPath
        let addresses = places.map { $0.contains("://") ? $0 : URL(fileURLWithPath: $0, relativeTo: URL(fileURLWithPath: here)).absoluteString }
        let token = ProcessInfo.processInfo.environment["XDG_ACTIVATION_TOKEN"], platform = FilesApp.platform(token)
        let (member, arguments): (String, [BusValue]) = inBackground ? ("ActivateAction", [.string("wait"), .array("v", []), platform])
            : inNewWindow ? ("ActivateAction", [.string("new-window"), .array("v", []), platform])
            : addresses.isEmpty ? ("Activate", [platform]) : ("Open", [.array("s", addresses.map { .string($0) }), platform])
        // Not one that is only about to start: that would be this one.
        Bus.session.call(name, path, FilesApp.standard, member, arguments, starts: false) { result in
            if case .success = result { return Application.shared.quit() }
            serve()
            if inNewWindow { newWindow() } else if !inBackground || !addresses.isEmpty { open(addresses, token) }
        }
    }
    private static func newWindow() { Browser.open(.folder(Place.home)) }
    private static func serve() {
        Chooser.serve()
        Bus.session.serve(name, path) { call in
            guard call.interface == FilesApp.standard else { return nil }
            let token = call.arguments.last?.dictionary["activation-token"]?.string
            switch call.member {
            case "Activate": open([], token)
            case "Open": open(call.arguments.first?.items.compactMap(\.string) ?? [], token)
            case "ActivateAction":
                switch call.arguments.first?.string {
                case "new-window": newWindow()
                case "search":
                    guard let text = call.arguments.dropFirst().first?.items.first?.string, !text.isEmpty else { (Browser.front ?? Browser.open(.folder(Place.home))).beginSearch(); break }
                    Browser.open(.search(Search(text: text)))
                default: break
                }
            default: return nil
            }
            return []
        }
        Bus.session.serve(standard, standardPath) { call in
            guard call.interface == standard, let files = call.arguments.first?.items.compactMap({ $0.string.flatMap(local) }), !files.isEmpty else { return nil }
            let token = call.arguments.last?.string
            switch call.member {
            case "ShowFolders": for file in files { show(.folder(file), token) }
            case "ShowItems":
                for (folder, files) in Dictionary(grouping: files, by: { ($0 as NSString).deletingLastPathComponent }) { show(.folder(folder), selecting: Set(files), token) }
            case "ShowItemProperties": InfoWindow.show(files)
            default: return nil
            }
            return []
        }
    }
    private static func local(_ address: String) -> String? {
        guard let url = URL(string: address), url.isFileURL else { return nil }
        let path = url.standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    private static func open(_ addresses: [String], _ token: String?) {
        if addresses.isEmpty {
            if let front = Browser.front ?? Browser.all.last { front.window.activate(token: token) } else { Browser.open(.folder(Place.home)) }
            return
        }
        for address in addresses {
            if address.hasPrefix("trash:") { show(.trash, token) }
            else if let path = local(address) {
                if Trash.shared.contains(path) { show(.trash, token) }
                else if FileEntry(path)?.isFolder == true { show(.folder(path), token) }
                else if FileEntry(path) != nil { show(.folder((path as NSString).deletingLastPathComponent), selecting: [path], token) }
                else { Alert("“\((path as NSString).lastPathComponent)” can’t be found.", style: .warning).show() }
            } else if address.contains("://") {
                Servers.connect(address, on: nil) { if let path = $0 { show(.folder(path), token) } }
            }
        }
    }
    /// In the window that has it open already, or in a new one.
    private static func show(_ place: Place, selecting files: Set<String> = [], _ token: String?) {
        if let open = Browser.all.first(where: { $0.place == place }) {
            open.window.activate(token: token)
            if !files.isEmpty { open.go(to: place, selecting: files) }
        } else { Browser.open(place, selecting: files) }
    }
}
