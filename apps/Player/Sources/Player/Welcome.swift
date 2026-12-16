import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// What is there before a film is open: the ones seen last, and a place to drop others.
enum Welcome {
    private(set) static var window: Window?
    static func show(token: String? = nil) {
        if let window { return window.activate(token: token) }
        let new = Window(title: tr("Player"), size: Size(560, 330), minimumSize: Size(560, 330))
        new.content.addSubview(Filling(Pane()))
        new.onClose = { window = nil }
        window = new
        new.activate(token: token)
    }
    static func close() { window?.close() }

    private final class Pane: View {
        private let open = Button(tr("Open…"), style: .prominent) { PlayerWindow.askToOpen() }
        // On a line of its own: with both in one statement Swift 6.4 gives both the first closure.
        private let address = Button(tr("Open Address…")) { PlayerWindow.askForAddress() }
        private let heading = Label(tr("Opened Lately"), font: Font(size: 12, weight: 600), isSecondary: true), table: TableView, none = Label(tr("Nothing yet"), isSecondary: true)
        private let files: [String]
        private var title = CachedText(), note = CachedText(), icon: Image?
        private var isTarget = false { didSet { setNeedsDisplay() } }
        init() {
            let files = PlayerSettings.now.recent.filter { PlayerWindow.address($0) != nil || FileManager.default.fileExists(atPath: $0) }
            self.files = files
            table = TableView(list: files.count, symbol: { MediaFile.sounds.contains((files[$0] as NSString).pathExtension.lowercased()) ? .note : .film }) { (files[$0] as NSString).lastPathComponent }
            super.init()
            table.onOpen = { PlayerWindow.open([files[$0]]) }
            heading.isHeading = true
            none.isHidden = !files.isEmpty; table.isHidden = files.isEmpty
            for v in [open, address, heading, table, none] as [View] { addSubview(v) }
        }
        override var acceptsMouse: Bool { true }
        override func layout() {
            let half = 250.0, o = open.naturalSize(), a = address.naturalSize()
            open.frame = Rect((half - o.width) / 2, 218, o.width, o.height); address.frame = Rect((half - a.width) / 2, 254, a.width, a.height)
            heading.frame = Rect(half + 20, 18, 250, 18); table.frame = Rect(half + 8, 42, bounds.width - half - 16, bounds.height - 50); none.frame = Rect(half + 20, 48, 200, 20)
        }
        override func draw(_ canvas: Canvas) {
            let side = 250.0
            canvas.fill(Rect(0, 0, side, bounds.height), theme.sidebar)
            canvas.fill(Rect(side, 0, 1, bounds.height), theme.separator)
            let r = Rect((side - 112) / 2, 34, 112, 112)
            if let icon = icon ?? Icons.shared.image(.app(id: "org.larkspur.Player", icon: "org.larkspur.Player", name: tr("Player")), pixels: Int(112 * pixelScale), ready: { [weak self] in self?.icon = $0; self?.setNeedsDisplay() }) { canvas.draw(icon, in: r) }
            title.draw(tr("Player"), in: Rect(0, 150, side, 26), font: Font(size: 19, weight: 700), color: theme.text, alignment: .center, on: canvas)
            note.draw(tr("Drop a film or music here"), in: Rect(0, 178, side, 20), font: Font(size: 12), color: theme.secondaryText, alignment: .center, on: canvas)
            if isTarget { canvas.stroke(bounds.insetBy(3), radius: 8, width: 3, theme.accent) }
        }
        override func dropMoved(_ drop: Drop) -> Drop.Operation { isTarget = drop.hasFiles; return drop.hasFiles ? .copy : .none }
        override func dropExited() { isTarget = false }
        override func dropped(_ files: [String], _ drop: Drop) { PlayerWindow.open(files) }
    }
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let resumes = Switch(isOn: PlayerSettings.now.resumes) { on in PlayerSettings.change { $0.resumes = on; if !on { $0.places = [] } } }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Card([Row(tr("Go on where you stopped"), note: tr("In films and music of five minutes or more."), resumes)])])
        let size = Size(440, stack.naturalSize(forWidth: 440).height.rounded(.up)), new = Window(title: tr("Player Settings"), size: size, minimumSize: size, kind: .settings)
        new.content.addSubview(Filling(stack))
        new.onClose = { window = nil }
        window = new
    }
}
