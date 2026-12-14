import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Lets the menu bar, the search and other apps open a page here.
enum Service {
    private static var isWaiting = false

    /// If it runs already, that one takes over and this one ends.
    static func start(_ page: String?, inBackground: Bool) {
        // Started by the bus, the call that it is for comes next.
        if inBackground {
            app.staysWithoutWindows = true
            serve()
            app.loop.schedule(after: 10) { app.staysWithoutWindows = false }
            return
        }
        let token = ProcessInfo.processInfo.environment["XDG_ACTIVATION_TOKEN"], platform = FilesApp.platform(token)
        let (member, arguments): (String, [BusValue]) = page.map { ("ActivateAction", [.string($0), .array("v", []), platform]) } ?? ("Activate", [platform])
        app.staysWithoutWindows = true
        Bus.session.call(SettingsApp.id, SettingsApp.path, FilesApp.standard, member, arguments, starts: false) { result in
            if case .success = result { return app.quit() }
            serve()
            SettingsWindow.open(page.flatMap(SettingsApp.Page.init), token: token)
            app.staysWithoutWindows = false
        }
    }
    private static func serve() {
        Bus.session.serve(SettingsApp.id, SettingsApp.path) { call in
            guard call.interface == FilesApp.standard else { return nil }
            let token = call.arguments.last?.dictionary["activation-token"]?.string
            switch call.member {
            case "Activate", "Open": SettingsWindow.open(nil, token: token)
            case "ActivateAction":
                // A page that there is not shows the window as it is. Refusing would open a second one.
                SettingsWindow.open(call.arguments.first?.string.flatMap(SettingsApp.Page.init), token: token)
            default: return nil
            }
            app.staysWithoutWindows = false
            return []
        }
    }
}
