import Foundation
@_spi(Shell) import LarkspurKit

/// One running app for everything it is asked to open, whoever asks: the Dock,
/// Files, or a command line.
public enum AppService {
    public enum Request: Equatable {
        /// Come to the front.
        case activate
        case open([String])
        /// Something else the app can do, with words that say more.
        case action(String, [String])
    }

    /// If the app runs already, that one takes over and this one ends. `handle`
    /// gets this request and later ones, each with the right to come to the front.
    /// With `starts`, the app may be one that the bus starts as a service, which
    /// then takes over. Use `serve` there.
    public static func start(_ id: String, _ request: Request, starts: Bool = false, _ handle: @escaping (Request, _ token: String?) -> Void) {
        let app = Application.shared, path = "/" + id.replacingOccurrences(of: ".", with: "/"), token = ProcessInfo.processInfo.environment["XDG_ACTIVATION_TOKEN"]
        let platform = FilesApp.platform(token)
        let (member, arguments): (String, [BusValue]) = switch request {
        case .activate: ("Activate", [platform])
        case .open(let files): ("Open", [.array("s", files.map { .string(URL(fileURLWithPath: $0).absoluteString) }), platform])
        case .action(let name, let words): ("ActivateAction", [.string(name), .array("v", words.map { .variant(.string($0)) }), platform])
        }
        // The answer may come before there is a window.
        let stays = app.staysWithoutWindows
        app.staysWithoutWindows = true
        Bus.session.call(id, path, FilesApp.standard, member, arguments, timeout: starts ? 15 : 3, starts: starts) { result in
            if case .success = result { return app.quit() }
            serve(id, handle)
            handle(request, token)
            app.staysWithoutWindows = stays
        }
    }
    /// For the one that the bus started: the request comes next.
    public static func serve(_ id: String, _ handle: @escaping (Request, _ token: String?) -> Void) {
        Bus.session.serve(id, "/" + id.replacingOccurrences(of: ".", with: "/")) { call in
            guard call.interface == FilesApp.standard, let request = read(call.member, call.arguments) else { return nil }
            handle(request, call.arguments.last?.dictionary["activation-token"]?.string)
            return []
        }
    }
    static func read(_ member: String, _ arguments: [BusValue]) -> Request? {
        switch member {
        case "Activate": return .activate
        case "Open": return .open((arguments.first?.items ?? []).compactMap { $0.string.flatMap(local) })
        case "ActivateAction": return arguments.first?.string.map { .action($0, arguments.dropFirst().first?.items.compactMap(\.string) ?? []) }
        default: return nil
        }
    }
    /// The path of a `file:` address.
    public static func local(_ address: String) -> String? {
        if address.hasPrefix("/") { return address }
        guard let url = URL(string: address), url.isFileURL else { return nil }
        return url.standardizedFileURL.path
    }
    /// The files named on the command line, from where it was typed.
    public static func files(_ words: [String]) -> [String] {
        let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return words.compactMap { local($0) ?? URL(fileURLWithPath: $0, relativeTo: here).standardizedFileURL.path }
    }
}
