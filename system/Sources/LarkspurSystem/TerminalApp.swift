import Foundation
@_spi(Shell) import LarkspurKit

/// Our app for terminals. It is started if it does not run yet.
public enum TerminalApp {
    public static let id = "org.larkspur.Terminal", path = "/org/larkspur/Terminal"
    /// Nil if it is not installed. After `-e` it takes the words of a command.
    public static var program: String? {
        DesktopEntry.find(id)?.arguments()?.first.flatMap(Launcher.find)
    }
    /// Opens a window with a shell in this folder.
    public static func open(in folder: String) {
        Application.shared.activationToken(for: id) { token in
            Bus.session.call(id, path, FilesApp.standard, "Open", [.array("s", [.string(URL(fileURLWithPath: folder).absoluteString)]), FilesApp.platform(token)], timeout: 15) {
                if case .failure(let error) = $0 { Alert(tr("The terminal can’t be opened."), message: error.message, style: .warning).show() }
            }
        }
    }
}
