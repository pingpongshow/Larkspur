import Foundation
@_spi(Shell) import LarkspurKit

/// Our app for files, which shows folders for all others. It is started if it
/// does not run yet.
public enum FilesApp {
    public static let id = "org.larkspur.Files", path = "/org/larkspur/Files"
    /// What Linux desktops call on apps to open something.
    public static let standard = "org.freedesktop.Application"

    public static func openTrash() { open(["trash:///"]) }
    /// Opens folders in windows of their own.
    public static func open(_ folders: [String]) {
        withToken { token in
            Bus.session.call(id, path, standard, "Open", [.array("s", folders.map(address)), platform(token)], timeout: 15) { report($0, folders) }
        }
    }
    /// Shows files where they are.
    public static func show(_ files: [String]) {
        withToken { token in
            Bus.session.call("org.freedesktop.FileManager1", "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1", "ShowItems",
                             [.array("s", files.map(address)), .string(token ?? "")], timeout: 15) { report($0, files) }
        }
    }
    /// Opens a window with all files that fit.
    public static func search(_ text: String) {
        withToken { token in
            Bus.session.call(id, path, standard, "ActivateAction", [.string("search"), .array("v", [.variant(.string(text))]), platform(token)], timeout: 15) { report($0, [tr("Search")]) }
        }
    }
    /// Passes on the right to come to the front.
    public static func platform(_ token: String?) -> BusValue {
        .array("{sv}", (token ?? "").isEmpty ? [] : [.entry(.string("activation-token"), .variant(.string(token!)))])
    }
    private static func withToken(_ then: @escaping (String?) -> Void) { Application.shared.activationToken(for: id, then) }
    private static func address(_ path: String) -> BusValue { .string(path.contains("://") ? path : URL(fileURLWithPath: path).absoluteString) }
    private static func report(_ result: Result<[BusValue], BusError>, _ files: [String]) {
        guard case .failure(let error) = result else { return }
        let name = files.first.map { ($0 as NSString).lastPathComponent } ?? ""
        Alert(tr("“\(name)” can’t be shown."), message: error.message, style: .warning).show()
    }
}
