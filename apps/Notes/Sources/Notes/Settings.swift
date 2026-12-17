import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Lines or squares behind what a note says, as on paper.
enum Paper: String, Codable, CaseIterable {
    case none, smallLines, mediumLines, largeLines, smallGrid, mediumGrid, largeGrid
    var title: String {
        switch self {
        case .none: tr("None", context: "paper")
        case .smallLines: tr("Small Lines"); case .mediumLines: tr("Medium Lines"); case .largeLines: tr("Large Lines")
        case .smallGrid: tr("Small Grid"); case .mediumGrid: tr("Medium Grid"); case .largeGrid: tr("Large Grid")
        }
    }
    var step: Double { switch self { case .none: 0; case .smallLines, .smallGrid: 18; case .mediumLines, .mediumGrid: 24; case .largeLines, .largeGrid: 32 } }
    var isGrid: Bool { self == .smallGrid || self == .mediumGrid || self == .largeGrid }
}

struct NotesSettings: Codable, Equatable {
    enum Sort: String, Codable, CaseIterable { case edited, created, title }
    enum Look: String, Codable { case list, gallery }
    enum Start: String, Codable, CaseIterable { case title, heading, subheading, body }
    /// What happens after “=” at the end of a line.
    enum Math: String, Codable, CaseIterable { case off, suggest, insert }
    var place = Place.folder(Library.notesFolder)
    var sort = Sort.edited, newestFirst = true, groupsByDate = true
    var look = Look.list
    var showsSidebar = true, side = 220.0, list = 300.0
    var startsWith = Start.title
    var math = Math.suggest
    var paper = Paper.none
    var textSize = 13.0
    /// Checked items go to the bottom of their list.
    var sortsChecked = false
    /// Where new notes go when no folder is chosen: nil for this computer.
    var defaultAccount: String?
    var showsFolderCounts = true
    /// Mail accounts whose notes are kept here too.
    var synced: Set<String> = []
    /// The note that was open last.
    var note: String?
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.place, &place); read(.sort, &sort); read(.newestFirst, &newestFirst); read(.groupsByDate, &groupsByDate); read(.look, &look)
        read(.showsSidebar, &showsSidebar); read(.side, &side); read(.list, &list); read(.startsWith, &startsWith); read(.math, &math)
        read(.paper, &paper); read(.textSize, &textSize); read(.sortsChecked, &sortsChecked); read(.showsFolderCounts, &showsFolderCounts); read(.synced, &synced)
        defaultAccount = try? c.decode(String.self, forKey: .defaultAccount)
        note = try? c.decode(String.self, forKey: .note)
        textSize = max(10, min(24, textSize))
    }
    static let store = SettingsStore<NotesSettings>("notes", initial: .init())
    static var now: NotesSettings { store.settings }
}

extension NotesSettings.Sort {
    var title: String { switch self { case .edited: tr("Date Edited"); case .created: tr("Date Created"); case .title: tr("Title", context: "sort") } }
}
extension NotesSettings.Start {
    var title: String { switch self { case .title: tr("Title", context: "style"); case .heading: tr("Heading"); case .subheading: tr("Subheading"); case .body: tr("Body") } }
    var kind: RichText.Paragraph.Kind { switch self { case .title: .title; case .heading: .heading; case .subheading: .subheading; case .body: .body } }
}
extension NotesSettings.Math {
    var title: String { switch self { case .off: tr("Off", context: "math"); case .suggest: tr("Suggest Results"); case .insert: tr("Insert Results") } }
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if window == nil {
            let w = Window(title: tr("Notes Settings"), size: Size(520, 420), minimumSize: Size(520, 300), kind: .settings)
            w.onClose = { window = nil }
            window = w
        }
        fill()
        window!.activate()
    }
    /// Shown again when accounts come or go, or the lock changes.
    static func refresh() { if window != nil { fill() } }
    private static func set(_ edit: (inout NotesSettings) -> Void) { NotesSettings.store.change(edit) }
    private static func choice(_ title: String, _ all: [String], _ now: Int, _ done: @escaping (Int) -> Void) -> Row {
        let v = PopUpButton(all, selected: now, onChange: done)
        v.accessibilityLabel = title
        return Row(title, v)
    }
    private static func toggle(_ title: String, _ note: String = "", _ key: WritableKeyPath<NotesSettings, Bool>) -> Row {
        let v = Switch(isOn: NotesSettings.now[keyPath: key]) { on in set { $0[keyPath: key] = on } }
        v.accessibilityLabel = title
        return Row(title, note: note, v)
    }
    static func fill() {
        guard let window else { return }
        let s = NotesSettings.now
        let accounts = [(nil, tr("On My Computer"))] + Sync.shared.accounts.map { (Optional($0.id), $0.title) }
        let account = choice(tr("Default account"), accounts.map(\.1), accounts.firstIndex { $0.0 == s.defaultAccount } ?? 0) { i in set { $0.defaultAccount = accounts[i].0 } }
        let sorts = NotesSettings.Sort.allCases
        let sort = choice(tr("Sort notes by"), sorts.map(\.title), sorts.firstIndex(of: s.sort) ?? 0) { i in set { $0.sort = sorts[i] } }
        let starts = NotesSettings.Start.allCases
        let start = choice(tr("New notes start with"), starts.map(\.title), starts.firstIndex(of: s.startsWith) ?? 0) { i in set { $0.startsWith = starts[i] } }
        let maths = NotesSettings.Math.allCases
        let math = choice(tr("Math results"), maths.map(\.title), maths.firstIndex(of: s.math) ?? 0) { i in set { $0.math = maths[i] } }
        let papers = Paper.allCases
        let paper = choice(tr("Lines & grids for new notes"), papers.map(\.title), papers.firstIndex(of: s.paper) ?? 0) { i in set { $0.paper = papers[i] } }
        let sizes = [11.0, 12, 13, 14, 16, 18, 20]
        let size = choice(tr("Default text size"), sizes.map { tr("\(Int($0)) points") }, sizes.firstIndex(of: s.textSize) ?? 2) { i in set { $0.textSize = sizes[i] } }
        let lockButton = Button(Lock.hasPassword ? tr("Change Password…") : tr("Set Password…")) { LockSheets.changePassword(on: window) }
        let reset = Button(tr("Reset Password…")) { LockSheets.reset(on: window) }
        reset.isEnabled = Lock.hasPassword
        let mailAccounts: [View] = Sync.shared.all.isEmpty ? [Row(tr("No mail accounts"), note: tr("Notes can be kept in the “Notes” folder of a mail account. Add one in Mail first."))]
            : Sync.shared.all.map { a in
                let v = Switch(isOn: s.synced.contains(a.id)) { on in set { if on { $0.synced.insert(a.id) } else { $0.synced.remove(a.id) } }; Sync.shared.start(); NotesWindow.current?.refresh() }
                v.accessibilityLabel = a.title
                return Row(a.title, note: Sync.shared.problems[a.id] ?? a.email, v)
            }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, [
            Heading(tr("Accounts")),
            Card(mailAccounts),
            Card([account, sort, toggle(tr("Group notes by date"), "", \.groupsByDate), toggle(tr("Automatically sort checked items"), tr("Checked items move to the bottom of their list."), \.sortsChecked)]),
            Card([start, size, paper, math]),
            Heading(tr("Locked Notes")),
            Card([Row(tr("Password"), note: tr("One password locks every note on this computer. If you forget it, locked notes can’t be read."), Stack(.horizontal, spacing: 8, [lockButton, reset]))]),
        ])
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(stack))
        window.resizeContent(to: Size(520, stack.naturalSize(forWidth: 520).height.rounded(.up)))
    }
}
