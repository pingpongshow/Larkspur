import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// How texts look and what typing does. Everything shows at once in what is open.
final class SettingsWindow {
    private static var open: SettingsWindow?
    static func show() {
        if open == nil { open = SettingsWindow() }
        open!.window.activate()
    }
    static func refresh() { open?.refresh() }

    private let window: Window
    private let font: PopUpButton, size = Slider(EditorSettings.now.size, in: EditorSettings.sizes.lowerBound...32, step: 1), sizeLabel = Label("", font: Font(size: 13), isSecondary: true)
    private let wraps = Switch(), numbers = Switch(), status = Switch(), indents = Switch(), spaces = Switch(), width: PopUpButton, opens: PopUpButton
    private let kind = PopUpButton([tr("Rich text"), tr("Plain text")]), richFont: PopUpButton, richSize: PopUpButton
    private let families: [String], widths: [Int], richFamilies: [String]
    private static let richSizes: [Double] = [9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48]

    private init() {
        let now = EditorSettings.now
        var families = EditorSettings.families
        if !families.contains(now.font) { families.insert(now.font, at: 0) }
        self.families = families
        let widths = Set(EditorSettings.widths + [now.tabWidth]).sorted()
        self.widths = widths
        font = PopUpButton(families)
        var richFamilies = [""] + Fonts.families
        if !richFamilies.contains(now.richFont) { richFamilies.insert(now.richFont, at: 1) }
        self.richFamilies = richFamilies
        richFont = PopUpButton(richFamilies.map { $0.isEmpty ? tr("System Font") : $0 })
        let sizes = Set(Self.richSizes + [now.richSize]).sorted()
        richSize = PopUpButton(sizes.map { FormatBar.number($0) + " pt" })
        kind.onChange = { i in EditorSettings.change { $0.newFormat = i == 0 ? .rich : .plain } }
        richFont.onChange = { i in EditorSettings.change { $0.richFont = richFamilies[i] } }
        richSize.onChange = { i in EditorSettings.change { $0.richSize = sizes[i] } }
        width = PopUpButton(widths.map { tr("\($0) columns", one: "\($0) column", count: $0) })
        opens = PopUpButton(EditorSettings.Opens.allCases.map(\.title))
        font.onChange = { i in EditorSettings.change { $0.font = families[i] } }
        size.onChange = { new in EditorSettings.change { $0.size = new } }
        for (control, setting) in [(wraps, \.wraps), (numbers, \.showsNumbers), (status, \.showsStatus), (indents, \.indents), (spaces, \.usesSpaces)] as [(Switch, WritableKeyPath<EditorSettings, Bool>)] {
            control.onChange = { new in EditorSettings.change { $0[keyPath: setting] = new } }
        }
        width.onChange = { i in EditorSettings.change { $0.tabWidth = widths[i] } }
        opens.onChange = { i in EditorSettings.change { $0.opens = EditorSettings.Opens.allCases[i] } }

        let stack = Stack(.vertical, spacing: 10, insets: Insets(top: 18, left: 20, bottom: 22, right: 20))
        let new = Card([Row(tr("New documents"), kind), Row(tr("Rich text font"), richFont), Row(tr("Rich text size"), richSize)])
        let look = Card([Row(tr("Plain text font"), font), Row(tr("Size"), share: 0.42, sizeLabel, size), Row(tr("Wrap long lines"), wraps), Row(tr("Show line numbers"), numbers), Row(tr("Show status bar"), status)])
        let typing = Card([Row(tr("Start new lines below the one before"), indents), Row(tr("Tab width"), note: tr("Files that have their own keep it"), width), Row(tr("Insert spaces instead of tabs"), spaces)])
        let files = Card([Row(tr("Open files"), opens)])
        for view in [Heading(tr("New Document")), new, Heading(tr("Text")), look, Heading(tr("Typing")), typing, Heading(tr("Files")), files] as [View] { stack.addSubview(view) }
        stack.spacing(20, after: new)
        stack.spacing(20, after: look)
        stack.spacing(20, after: typing)
        let height = stack.naturalSize(forWidth: 500).height.rounded(.up)
        window = Window(title: tr("Text Editor Settings"), size: Size(500, height), minimumSize: Size(500, 240), kind: .settings)
        window.content.addSubview(Filling(ScrollView(stack)))
        window.onClose = { Self.open = nil }
        refresh()
    }
    private func refresh() {
        let now = EditorSettings.now
        font.selected = families.firstIndex(of: now.font) ?? 0
        kind.selected = now.newFormat == .rich ? 0 : 1
        richFont.selected = richFamilies.firstIndex(of: now.richFont) ?? 0
        richSize.selected = Set(Self.richSizes + [now.richSize]).sorted().firstIndex(of: now.richSize) ?? 0
        size.set(now.size)
        sizeLabel.text = "\(Int(now.size)) pt"
        sizeLabel.superview?.setNeedsLayout()
        (wraps.isOn, numbers.isOn, status.isOn, indents.isOn, spaces.isOn) = (now.wraps, now.showsNumbers, now.showsStatus, now.indents, now.usesSpaces)
        width.selected = widths.firstIndex(of: now.tabWidth) ?? 0
        opens.selected = EditorSettings.Opens.allCases.firstIndex(of: now.opens)!
    }
}
