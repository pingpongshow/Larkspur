import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Preview › Settings: General, Images, PDF and Bookmarks, as on the Mac.
final class SettingsWindow {
    private static var open: SettingsWindow?
    private let window: Window, tabs: SegmentedControl, pages: [View]
    private let bookmarks = Card([]), noBookmarks = Note(tr("Pages you bookmark with Go › Add Bookmark are listed here."))

    static func show() {
        if let open { return open.window.activate() }
        open = SettingsWindow()
        open!.window.activate()
    }
    private init() {
        let now = PreviewSettings.now
        // General
        let backgrounds: [(PreviewSettings.Background, String)] = [(.automatic, tr("Automatic")), (.white, tr("White")), (.lightGrey, tr("Light Grey")), (.darkGrey, tr("Dark Grey")), (.black, tr("Black"))]
        let background = PopUpButton(backgrounds.map(\.1), selected: backgrounds.firstIndex { $0.0 == now.background } ?? 0) { i in PreviewSettings.change { $0.background = backgrounds[i].0 } }
        background.accessibilityLabel = tr("Window background")
        let windows = RadioGroup([tr("Open groups of files in the same window"), tr("Open each file in its own window")], selected: now.eachInItsOwnWindow ? 1 : 0) { i in PreviewSettings.change { $0.eachInItsOwnWindow = i == 1 } }
        windows.accessibilityLabel = tr("When opening files")
        let general = Self.page([
            Card([Row(tr("Window background"), background)]),
            Self.heading(tr("When opening files")), Card([windows]),
        ])
        // Images
        let scale = RadioGroup([tr("1 image pixel equals 1 screen pixel"), tr("Size on printout")], selected: now.picturesAtPrintSize ? 1 : 0) { i in PreviewSettings.change { $0.picturesAtPrintSize = i == 1 } }
        scale.accessibilityLabel = tr("Define 100% scale as")
        let images = Self.page([Self.heading(tr("Define 100% scale as")), Card([scale])])
        // PDF
        let opening = RadioGroup([tr("Automatically resize"), tr("Zoom 100%")], selected: now.pdfAtActualSize ? 1 : 0) { i in PreviewSettings.change { $0.pdfAtActualSize = i == 1 } }
        opening.accessibilityLabel = tr("Opening scale")
        let pdf = Self.page([Self.heading(tr("Opening scale")), Card([opening]), Note(tr("It applies to documents opened from now on."))])
        // Bookmarks
        let marked = Self.page([bookmarks, noBookmarks])
        pages = [general, images, pdf, marked]
        tabs = SegmentedControl([tr("General"), tr("Images"), tr("PDF"), tr("Bookmarks")], selected: 0)
        tabs.areTabs = true
        tabs.accessibilityLabel = tr("Settings")
        window = Window(title: tr("General"), size: Size(480, 320), kind: .settings)
        let holder = View()
        for page in pages { holder.addSubview(Filling(page)) }
        window.content.addSubview(Filling(Layout(tabs, holder)))
        tabs.onChange = { [unowned self] in choose($0) }
        choose(0)
        fillBookmarks()
        window.onClose = { [unowned self] in if Self.open === self { Self.open = nil } }
    }
    private func choose(_ i: Int) {
        for (n, page) in pages.enumerated() { page.superview?.isHidden = n != i }
        window.title = tabs.titles[i]
        if i == 3 { fillBookmarks() }
        window.accessibilityNeedsUpdate()
    }
    private func fillBookmarks() {
        let all = PreviewSettings.now.bookmarks.sorted { ($0.path, $0.page) < ($1.path, $1.page) }
        noBookmarks.isHidden = !all.isEmpty
        bookmarks.isHidden = all.isEmpty
        bookmarks.show(all.map { mark in
            let open = Button(tr("Open")) { PreviewWindow.open([mark.path]) }
            let remove = Button(tr("Remove")) { [unowned self] in
                PreviewSettings.change { $0.bookmarks.removeAll { $0 == mark } }
                fillBookmarks()
            }
            remove.accessibilityLabel = tr("Remove \(mark.title)")
            return Row(mark.title, note: tr("\((mark.path as NSString).lastPathComponent), page \(mark.page + 1)"), [open, remove])
        })
    }
    private static func heading(_ text: String) -> View { let label = Label(text, font: Font(size: 13, weight: 600)); label.isHeading = true; return label }
    private static func page(_ views: [View]) -> View { ScrollView(Stack(.vertical, spacing: 10, insets: Insets(top: 6, left: 20, bottom: 20, right: 20), alignment: .fill, views)) }
    /// The tabs at the top, the chosen page below.
    private final class Layout: View {
        private let tabs: View, page: View
        init(_ tabs: View, _ page: View) { (self.tabs, self.page) = (tabs, page); super.init(); addSubview(tabs); addSubview(page) }
        override func layout() {
            let size = tabs.naturalSize()
            tabs.frame = Rect(((bounds.width - size.width) / 2).rounded(), 12, size.width, size.height)
            page.frame = Rect(0, 12 + size.height + 10, bounds.width, max(0, bounds.height - size.height - 22))
        }
    }
}
