import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Making or changing a smart folder: its name, and what it gathers.
enum SmartFolderSheet {
    private static let days = [1, 7, 30, 90, 365]
    static func show(_ old: Folder?, on window: Window?, _ done: @escaping (Folder) -> Void) {
        let smart = old?.smart ?? Smart(match: .all, conditions: [])
        func has(_ test: (Smart.Condition) -> Bool) -> Bool { smart.conditions.contains(where: test) }
        let name = TextField(old?.name ?? tr("New Smart Folder"), placeholder: tr("Name"))
        name.accessibilityLabel = tr("Name")
        let match = PopUpButton([tr("all of the selected filters"), tr("any of the selected filters")], selected: smart.match == .all ? 0 : 1)
        match.accessibilityLabel = tr("Include notes matching")

        // Tags.
        var tagWords = "", anyTag = true
        for c in smart.conditions { if case .tags(let t, let any) = c { tagWords = t.map { "#" + $0 }.joined(separator: " "); anyTag = any } }
        let tagsBox = Checkbox(tr("Tags"), state: has { if case .tags = $0 { true } else { false } } ? .on : .off)
        let tags = TextField(tagWords, placeholder: tr("#tag #another"))
        tags.accessibilityLabel = tr("Tags")
        let tagMatch = PopUpButton([tr("Any"), tr("All")], selected: anyTag ? 0 : 1)
        tagMatch.accessibilityLabel = tr("Which tags")
        let anyTagBox = Checkbox(tr("Any tag"), state: has { $0 == .anyTag } ? .on : .off)
        let noTagBox = Checkbox(tr("No tags"), state: has { $0 == .noTag } ? .on : .off)

        // Dates.
        func dayPicker(_ now: Int?) -> PopUpButton {
            let p = PopUpButton(days.map { $0 == 1 ? tr("Today") : tr("In the last \($0) days") }, selected: days.firstIndex(of: now ?? 7) ?? 1)
            return p
        }
        var createdDays: Int?, editedDays: Int?
        for c in smart.conditions {
            if case .createdWithin(let d) = c { createdDays = d }
            if case .editedWithin(let d) = c { editedDays = d }
        }
        let createdBox = Checkbox(tr("Date Created"), state: createdDays != nil ? .on : .off), created = dayPicker(createdDays)
        let editedBox = Checkbox(tr("Date Edited"), state: editedDays != nil ? .on : .off), edited = dayPicker(editedDays)
        (created.accessibilityLabel, edited.accessibilityLabel) = (tr("Date Created"), tr("Date Edited"))

        // What notes have.
        let simple: [(Smart.Condition, String)] = [(.hasChecklist, tr("Checklists")), (.hasUncheckedItems, tr("Unchecked items")), (.hasFiles, tr("Attachments")), (.hasPictures, tr("Pictures")), (.isPinned, tr("Pinned notes")), (.isLocked, tr("Locked notes"))]
        let boxes = simple.map { c, t in Checkbox(t, state: smart.conditions.contains(c) ? .on : .off) }

        // Folders.
        var chosen: [String] = []
        for c in smart.conditions { if case .folders(let f) = c { chosen = f } }
        let folders = Library.shared.folders(of: nil).map(\.folder)
        let folderBox = Checkbox(tr("Folders"), state: chosen.isEmpty ? .off : .on)
        let folderPick = PopUpButton(folders.map(\.name), selected: folders.firstIndex { chosen.first == $0.id } ?? 0)
        folderPick.accessibilityLabel = tr("Folder")

        func row(_ box: View, _ more: View...) -> View { Stack(.horizontal, spacing: 8, alignment: .center, [box] + more) }
        let problem = Label("", font: Font(size: 11.5), isSecondary: true)
        let size = Size(520, 470), sheet = Window(title: old == nil ? tr("New Smart Folder") : tr("Edit Smart Folder"), size: size, minimumSize: size, kind: .sheet(on: window ?? NotesWindow.current!.window))
        let save = { [unowned sheet] in
            var conditions: [Smart.Condition] = []
            if tagsBox.state == .on {
                let words = tags.text.split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")) }.filter { !$0.isEmpty }
                if !words.isEmpty { conditions.append(.tags(words, any: tagMatch.selected == 0)) }
            }
            if anyTagBox.state == .on { conditions.append(.anyTag) }
            if noTagBox.state == .on { conditions.append(.noTag) }
            if createdBox.state == .on { conditions.append(.createdWithin(days: days[created.selected])) }
            if editedBox.state == .on { conditions.append(.editedWithin(days: days[edited.selected])) }
            for (i, b) in boxes.enumerated() where b.state == .on { conditions.append(simple[i].0) }
            if folderBox.state == .on, folders.indices.contains(folderPick.selected) { conditions.append(.folders([folders[folderPick.selected].id])) }
            guard !conditions.isEmpty else { problem.text = tr("Choose at least one filter."); return }
            let title = name.text.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { problem.text = tr("Enter a name."); return }
            var f = old ?? Folder(name: title)
            f.name = title
            f.smart = Smart(match: match.selected == 0 ? .all : .any, conditions: conditions)
            Library.shared.put(f)
            sheet.close()
            done(f)
        }
        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel) = (true, true)
        let filters = Stack(.vertical, spacing: 10, insets: Insets(top: 20, left: 20, bottom: 20, right: 20), alignment: .fill, [
            FormRow(tr("Name"), Sized(name, Size(300, 24))),
            FormRow(tr("Include notes matching"), match),
            Heading(tr("Filters")),
            row(tagsBox, tagMatch, Sized(tags, Size(240, 24))), row(anyTagBox, noTagBox),
            row(createdBox, created), row(editedBox, edited),
        ] + stride(from: 0, to: boxes.count, by: 2).map { row(boxes[$0], boxes[$0 + 1]) } + [row(folderBox, folderPick), problem, Spacer(), Stack(.horizontal, spacing: 8, [Spacer(), cancel, ok])])
        filters.frame = Rect(size: size)
        sheet.content.addSubview(filters)
        Application.shared.loop.schedule(after: 0) { sheet.focus(name); name.selectAll() }
    }
}

/// A row of a form as on the Mac: the name on the left, ending where the control begins.
final class FormRow: View {
    static let labelWidth = 150.0
    private let label: Label, control: View
    init(_ title: String, _ control: View) {
        label = Label(title.isEmpty ? "" : title + ":", font: Font(size: 13), alignment: .trailing)
        self.control = control
        super.init()
        addSubview(label)
        addSubview(control)
        if !title.isEmpty, control.accessibilityLabel == nil { control.accessibilityLabel = title }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 360, max(24, control.naturalSize().height)) }
    override func layout() {
        let size = control.naturalSize(), w = Self.labelWidth, x = Theme.isRightToLeft ? 0 : w + 10
        label.frame = Rect(Theme.isRightToLeft ? bounds.width - w : 0, (bounds.height - 18) / 2, w, 18)
        let cw = min(size.width, bounds.width - w - 10)
        control.frame = Rect(Theme.isRightToLeft ? bounds.width - w - 10 - cw : x, (bounds.height - size.height) / 2, cw, size.height)
    }
}

/// Another view at a size of its own.
final class Sized: View {
    private let inner: View, size: Size
    init(_ inner: View, _ size: Size) { (self.inner, self.size) = (inner, size); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { size }
    override func layout() { inner.frame = bounds }
}
