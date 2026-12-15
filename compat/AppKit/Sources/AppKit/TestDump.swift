import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// For tests: with `APPKIT_DUMP=/some/file` set, the signal SIGUSR1 has the app write what
/// its windows show there, as JSON: each window's title and frame, and its views with their
/// class, frame in the window (top left origin) and what they hold. `tests/compat_ports_test.py`
/// reads it to see a ported app without guessing from pixels.
enum TestDump {
    nonisolated(unsafe) private static var source: DispatchSourceSignal?

    static func install() {
        guard let path = ProcessInfo.processInfo.environment["APPKIT_DUMP"], source == nil else { return }
        signal(SIGUSR1, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s.setEventHandler { write(to: path) }
        s.resume()
        source = s
    }

    static func write(to path: String) {
        let windows: [[String: Any]] = NSApp.windows.filter(\.isVisible).map { w in
            var out: [String: Any] = ["title": w.title, "frame": numbers(w.frame), "key": w.isKeyWindow]
            if let root = w.contentView { out["views"] = views(root, in: w) }
            if let sheet = w.attachedSheet { out["sheet"] = sheet.title }
            if let tabs = w.tabbedWindows { out["tabs"] = tabs.map(\.title) }
            return out
        }
        var all: [String: Any] = ["windows": windows]
        all["alerts"] = NSAlert.showing.map { ["message": $0.messageText, "info": $0.informativeText, "buttons": $0.buttons.map(\.title)] as [String: Any] }
        if let menu = NSApp.mainMenu { all["menu"] = menu.items.map { $0.submenu?.title ?? $0.title } }
        if let data = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path + ".part"))
            _ = rename(path + ".part", path)
        }
    }

    private static func numbers(_ r: NSRect) -> [Double] { [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }

    private static func views(_ v: NSView, in w: NSWindow) -> [[String: Any]] {
        guard !v.isHidden else { return [] }
        var me: [String: Any] = ["class": ObjCRuntime.name(of: type(of: v))]
        // In the window's surface, from its top left, title bar included: where a pointer goes.
        let p = v.host.convertToWindow(Point(0, 0))
        me["frame"] = [p.x, p.y, Double(v.bounds.width), Double(v.bounds.height)]
        if v.host.frame.width != Double(v.bounds.width) || v.host.frame.height != Double(v.bounds.height) { me["hostSize"] = [v.host.frame.width, v.host.frame.height] }
        switch v {
        case let p as NSPopUpButton: me["title"] = p.titleOfSelectedItem ?? ""
        case let b as NSButton: me["title"] = b.title; me["state"] = b.state.rawValue; me["enabled"] = b.isEnabled
        case let t as NSTextField: me["text"] = t.stringValue; if let p = t.placeholderString { me["placeholder"] = p }
        case let t as NSTextView:
            me["text"] = t.string
            if let k = t.kitView { me["kitFrame"] = [k.frame.x, k.frame.y, k.frame.width, k.frame.height] }
        case let t as NSTableView:
            me["rows"] = t.numberOfRows
            me["selected"] = Array(t.selectedRowIndexes)
        case let s as NSSlider: me["value"] = s.doubleValue
        case let p as NSProgressIndicator: me["value"] = p.doubleValue
        case let i as NSImageView: me["image"] = i.image != nil
        default: break
        }
        var list = [me]
        for s in v.subviews { list += views(s, in: w) }
        return list
    }
}
