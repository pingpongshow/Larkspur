import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// The large icon, the name and a few words at the top of a page that holds others, as on the Mac.
private final class PageHeader: View {
    private let page: SettingsApp.Page, title: Label, words: Label
    init(_ page: SettingsApp.Page, _ text: String) {
        self.page = page
        title = Label(page.title, font: Font(size: 17, weight: 700), alignment: .center)
        title.isHeading = true
        words = Label(text, font: Font(size: 12.5), isSecondary: true, alignment: .center, maxLines: 3)
        super.init()
        addSubview(title)
        addSubview(words)
    }
    private func words(_ width: Double) -> Double { words.naturalSize(forWidth: min(width, 420)).height }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, 60 + 30 + words(width ?? 500) + 6) }
    override func layout() {
        title.frame = Rect(0, 62, bounds.width, 24)
        let w = min(bounds.width, 420)
        words.frame = Rect(((bounds.width - w) / 2).rounded(), 90, w, words(bounds.width))
    }
    override func draw(_ canvas: Canvas) { PageIcon.draw(page, in: Rect(((bounds.width - 54) / 2).rounded(), 2, 54, 54), on: canvas) }
}

/// A row that leads to another page, with its icon.
private final class PageLink: PressControl {
    private let page: SettingsApp.Page, action: () -> Void
    private var title = CachedText()
    init(_ page: SettingsApp.Page, _ action: @escaping () -> Void) { (self.page, self.action) = (page, action); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 40) }
    override func press() { action() }
    override var ringRect: Rect { bounds.insetBy(2) }
    override func draw(_ canvas: Canvas) {
        if isPressed { canvas.fill(bounds.insetBy(3), radius: 7, theme.text.opacity(0.07)) }
        let rtl = Theme.isRightToLeft, icon = Rect(rtl ? bounds.width - 34 : 12, (bounds.height - 22) / 2, 22, 22)
        PageIcon.draw(page, in: icon, on: canvas)
        title.draw(page.title, in: Rect(rtl ? 30 : 46, 0, bounds.width - 76, bounds.height), font: Font(size: 13), color: theme.text, alignment: rtl ? .trailing : .leading, on: canvas)
        canvas.draw(rtl ? .back : .forward, in: Rect(rtl ? 10 : bounds.width - 24, (bounds.height - 16) / 2, 12, 16), size: 13, weight: 1.6, theme.secondaryText)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: page.title)
        out.actions = [.press]
        return out
    }
}

/// What the whole system is, how it is kept up to date, and how it speaks: the pages that General holds on the Mac.
final class GeneralPage: Page {
    override func build() {
        add(PageHeader(.general, tr("The name and parts of this computer, its updates and storage, what opens at login, and its language and time.")))
        func links(_ pages: [SettingsApp.Page]) -> [View] { pages.filter(\.exists).map { page in PageLink(page) { [unowned self] in owner.go(to: page) } } }
        add(nil, links([.about, .update, .storage]))
        add(nil, links([.login, .language, .dateTime]))
    }
}

/// How full the disk is, with what, and what can go.
final class StoragePage: Page {
    enum Kind: CaseIterable {
        case apps, documents, pictures, music, films, downloads, trash, system
        var title: String {
            switch self {
            case .apps: tr("Apps", context: "storage")
            case .documents: tr("Documents", context: "storage")
            case .pictures: tr("Pictures", context: "storage")
            case .music: tr("Music", context: "storage")
            case .films: tr("Videos", context: "storage")
            case .downloads: tr("Downloads", context: "storage")
            case .trash: tr("Trash", context: "storage")
            case .system: tr("System and Other", context: "storage")
            }
        }
        var color: Color {
            switch self {
            case .apps: Color(hex: 0xE0483E)
            case .documents: Color(hex: 0xF2A33A)
            case .pictures: Color(hex: 0xF2CD3A)
            case .music: Color(hex: 0xDB3F73)
            case .films: Color(hex: 0x9B59D0)
            case .downloads: Color(hex: 0x3BA55D)
            case .trash: Color(hex: 0x2AA5B8)
            case .system: Color(hex: 0x9AA0AA)
            }
        }
        var symbol: Symbol {
            switch self {
            case .apps: .grid
            case .documents: .document
            case .pictures: .picture
            case .music: .speaker
            case .films: .play
            case .downloads: .tray
            case .trash: .trash
            case .system: .computer
            }
        }
        /// The folders it is made of; the system is all the rest.
        var folders: [String] {
            let home = NSHomeDirectory()
            switch self {
            case .apps: return [home + "/.local/share/flatpak", "/var/lib/flatpak", home + "/.local/share/applications"]
            case .documents: return [UserFolder.documents.path, UserFolder.desktop.path].compactMap { $0 }
            case .pictures: return [UserFolder.pictures.path].compactMap { $0 }
            case .music: return [UserFolder.music.path].compactMap { $0 }
            case .films: return [UserFolder.videos.path].compactMap { $0 }
            case .downloads: return [UserFolder.downloads.path].compactMap { $0 }
            case .trash: return Trash.shared.folders
            case .system: return []
            }
        }
    }
    struct Usage: Equatable {
        var size = 0.0, free = 0.0
        var kinds: [Kind: Double] = [:]
        var used: Double { max(0, size - free) }
    }
    /// For a folder and all in it, as much as it takes on the disk. A file with several names,
    /// as apps keep them, counts once.
    static func measure(_ folders: [String]) -> Double {
        var total = 0.0, seen = Set<String>(), linked = Set<[UInt64]>()
        for folder in folders where seen.insert(folder).inserted {
            guard let all = FileManager.default.enumerator(atPath: folder) else { continue }
            var info = stat()
            if lstat(folder, &info) == 0 { total += Double(info.st_blocks) * 512 }
            while let name = all.nextObject() as? String {
                guard lstat(folder + "/" + name, &info) == 0 else { continue }
                if info.st_nlink > 1, (info.st_mode & S_IFMT) != S_IFDIR, !linked.insert([UInt64(info.st_dev), UInt64(info.st_ino)]).inserted { continue }
                total += Double(info.st_blocks) * 512
            }
        }
        return total
    }
    static func usage() -> Usage {
        var out = Usage()
        if let disk = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            out.size = (disk[.systemSize] as? NSNumber)?.doubleValue ?? 0
            out.free = (disk[.systemFreeSize] as? NSNumber)?.doubleValue ?? 0
        }
        for kind in Kind.allCases where kind != .system { out.kinds[kind] = measure(kind.folders) }
        out.kinds[.system] = max(0, out.used - out.kinds.values.reduce(0, +))
        return out
    }
    static func text(_ bytes: Double) -> String { bytes < 1 ? tr("None", context: "storage") : FileSize.text(Int64(bytes)) }

    private var usage: Usage?, turn = 0
    private let summary = Label("", font: Font(size: 13), isSecondary: true, alignment: .trailing)
    private let bar = Bar()
    private var kindRows: [Kind: Label] = [:]
    private let trashNote = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 2), downloadsNote = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 2)

    override func build() {
        add(nil, [Row(ComputerName.shared.name.isEmpty ? "Larkspur" : ComputerName.shared.name, summary), Inset(bar, Insets(top: 2, left: 12, bottom: 12, right: 12))])
        let empty = Button(tr("Empty Trash…")) { Trash.shared.empty() }, review = Button(tr("Show in Home")) { if let path = UserFolder.downloads.path { FilesApp.open([path]) } }
        add(tr("Recommendations"), [Row(tr("Empty the Trash"), note: "", icon: Mark(.trash), empty), Inset(trashNote, Insets(top: 0, left: 56, bottom: 8, right: 12)),
                                   Row(tr("Look through Downloads"), icon: Mark(.tray), review), Inset(downloadsNote, Insets(top: 0, left: 56, bottom: 8, right: 12))])
        var rows: [View] = []
        for kind in Kind.allCases {
            let size = Label(tr("Calculating…"), font: Font(size: 13), isSecondary: true, alignment: .trailing)
            kindRows[kind] = size
            let mark = Mark { canvas, r, _ in
                canvas.fill(r, radius: r.width / 2, kind.color)
                canvas.draw(kind.symbol, in: r, size: 16, weight: 1.5, Color(1, 1, 1))
            }
            if let folder = kind.folders.first(where: { FileManager.default.fileExists(atPath: $0) }), kind != .apps {
                rows.append(Row(kind.title, icon: mark, size, Button(tr("Show", context: "folder")) { kind == .trash ? FilesApp.openTrash() : FilesApp.open([folder]) }))
            } else { rows.append(Row(kind.title, icon: mark, size)) }
        }
        add(nil, rows, note: tr("Sizes are what files take on the disk. System and Other is all that is not in the folders above."))
        Trash.shared.onChange = { [weak self] in self?.measure() }
        measure()
    }
    /// In the background, as it may take a while.
    private func measure() {
        turn += 1
        let turn = turn
        if usage == nil { summary.text = tr("Calculating…") }
        Application.shared.loop.inBackground({ Self.usage() }) { [weak self] new in
            guard let self, turn == self.turn else { return }
            usage = new
            refresh()
        }
    }
    override func refresh() {
        guard let usage else { return }
        summary.text = tr("\(Self.text(usage.used)) of \(Self.text(usage.size)) used")
        bar.usage = usage
        for (kind, label) in kindRows { label.text = Self.text(usage.kinds[kind] ?? 0) }
        let trash = usage.kinds[.trash] ?? 0, downloads = usage.kinds[.downloads] ?? 0
        trashNote.text = trash < 1 ? tr("The Trash is empty.") : tr("Items in the Trash take \(Self.text(trash)). Emptying it erases them for good.")
        downloadsNote.text = tr("Downloads take \(Self.text(downloads)). What is no longer needed can go to the Trash.")
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }

    /// The disk as a bar, a part for each kind, and what each colour is.
    final class Bar: View {
        var usage: Usage? { didSet { if usage != oldValue { setNeedsDisplay() } } }
        private var names: [CachedText] = Array(repeating: CachedText(), count: Kind.allCases.count)
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 22 + 10 + Double(rows(width ?? 400)) * 18) }
        private func rows(_ width: Double) -> Int { Int((Double(Kind.allCases.count) / max(1, (width / 130).rounded(.down))).rounded(.up)) }
        override func draw(_ canvas: Canvas) {
            let r = Rect(0, 0, bounds.width, 22), rtl = Theme.isRightToLeft
            canvas.fill(r, radius: 6, theme.text.opacity(0.08))
            guard let usage, usage.size > 0 else { return }
            canvas.clipped(to: r, radius: 6) {
                var x = 0.0
                for kind in Kind.allCases {
                    let w = (usage.kinds[kind] ?? 0) / usage.size * r.width
                    guard w > 0.4 else { continue }
                    canvas.fill(Rect(rtl ? r.width - x - w : x, 0, w, 22), kind.color)
                    x += w
                }
            }
            // What each colour is, in as many columns as fit.
            let columns = max(1, Int((bounds.width / 130).rounded(.down))), each = bounds.width / Double(columns)
            for (i, kind) in Kind.allCases.enumerated() {
                let x = Double(i % columns) * each, y = 32 + Double(i / columns) * 18
                let dot = Rect(rtl ? bounds.width - x - 9 : x, y + 4, 9, 9)
                canvas.fill(dot, radius: 4.5, kind.color)
                names[i].draw(kind.title, in: Rect(rtl ? bounds.width - x - each : x + 14, y, each - 16, 17), font: Font(size: 11.5), color: theme.secondaryText, alignment: rtl ? .trailing : .leading, on: canvas)
            }
        }
        override var accessibility: Accessibility? {
            guard let usage else { return nil }
            let parts = Kind.allCases.compactMap { kind in (usage.kinds[kind] ?? 0) > 0 ? "\(kind.title) \(StoragePage.text(usage.kinds[kind] ?? 0))" : nil }
            return Accessibility(.label, value: tr("\(StoragePage.text(usage.free)) free; \(parts.joined(separator: ", "))"))
        }
    }
}
