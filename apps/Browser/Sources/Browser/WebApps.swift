import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A site as an app of its own, as Safari's Add to Dock makes: in the Dock and
/// Applications, in a window without the browser's tabs, with its own
/// cookies and history. Links to other sites open in the browser.
struct WebApp: Codable, Equatable {
    var name: String, address: String
    /// Letters, digits and "_" only, so that it can be part of a name on the bus.
    var id: String
    /// The desktop entry, the bus name and the program are named after it.
    var entryID: String { "org.larkspur.WebApp." + id }
    var program: String { "webapp-" + id }
    var folder: String { WebApps.folder + "/" + id }
    var site: String { Address.short(address) }
}

enum WebApps {
    /// The one this process is, if it is one.
    nonisolated(unsafe) static var current: WebApp?
    static var folder: String { (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/larkspur/web-apps" }
    private static var entries: String { (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/applications" }

    /// Started as `--web-app ID`.
    static func load(_ arguments: [String]) -> WebApp? {
        guard let i = arguments.firstIndex(of: "--web-app"), i + 1 < arguments.count else { return nil }
        let id = arguments[i + 1]
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }), let data = FileManager.default.contents(atPath: folder + "/" + id + "/app.json") else { return nil }
        return try? JSONDecoder().decode(WebApp.self, from: data)
    }

    /// Asks for the name, then makes it and keeps it in the Dock.
    static func ask(_ owner: BrowserWindow) {
        let tab = owner.tab
        guard !tab.isEmpty else { return }
        let here = tab.address, name = TextField(String(tab.title.prefix(40)), placeholder: tr("Name"))
        let alert = Alert(tr("Add to Dock"), message: tr("“\(Address.short(here))” opens as an app of its own, in a window without tabs. It keeps its own cookies, so you sign in there once more."))
        alert.extra = name
        alert.button(tr("Add")) {
            let title = name.text.trimmingCharacters(in: .whitespaces)
            do {
                let app = try make(title.isEmpty ? Address.short(here) : title, here)
                DockSettings.store.change { if !$0.apps.contains(app.entryID) { $0.apps.append(app.entryID) } }
            } catch {
                Alert(tr("The app can’t be made."), message: error.localizedDescription, style: .warning).show(on: owner.window)
            }
        }.button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }

    static func make(_ name: String, _ address: String) throws -> WebApp {
        let fm = FileManager.default
        var base = String(name.lowercased().unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0)) ? Character($0) : "_" }.prefix(30))
        if base.isEmpty || base.allSatisfy({ $0 == "_" }) { base = "app" }
        // A part of a name on the bus does not begin with a digit.
        if base.first?.isNumber == true { base = "app_" + base }
        var id = base, n = 2
        while fm.fileExists(atPath: folder + "/" + id) { id = base + "_\(n)"; n += 1 }
        let app = WebApp(name: name, address: address, id: id)
        try fm.createDirectory(atPath: app.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(app).write(to: URL(fileURLWithPath: app.folder + "/app.json"))
        // The window server knows a window by the name of its program, so this one has its own.
        let program = app.folder + "/" + app.program, browser = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().path
        try? fm.removeItem(atPath: program)
        try fm.createSymbolicLink(atPath: program, withDestinationPath: browser)
        let icon = app.folder + "/icon.png"
        _ = picture(for: address, name)?.save(to: icon)
        func escaped(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: " ") }
        let entry = ["[Desktop Entry]", "Type=Application", "Name=" + escaped(name), "Comment=" + escaped(Address.short(address)),
                     "Exec=\"\(program)\" --web-app \(id)", "Icon=" + icon, "StartupWMClass=" + app.program, "Categories=Network;WebBrowser;",
                     "X-Larkspur-WebApp=" + escaped(address), ""].joined(separator: "\n")
        try fm.createDirectory(atPath: entries, withIntermediateDirectories: true)
        try entry.write(toFile: entries + "/" + app.entryID + ".desktop", atomically: true, encoding: .utf8)
        return app
    }
    /// The site's own picture on a tile, as large as the Dock may show it.
    private static func picture(for address: String, _ name: String) -> Image? {
        Image(width: 256, height: 256) { canvas in
            let tile = Rect(16, 16, 224, 224)
            canvas.shadowed(y: 4, blur: 10, Color(0, 0, 0, 0.22)) { canvas.fill(tile, radius: 52, Color(1, 1, 1)) }
            if SiteIcons.of(address) != nil {
                SiteIcons.draw(address, name, in: tile.insetBy(48), on: canvas, Theme.current)
            } else {
                SiteIcons.draw(address, name, in: tile, on: canvas, Theme.current, cell: true)
            }
        }
    }
}
