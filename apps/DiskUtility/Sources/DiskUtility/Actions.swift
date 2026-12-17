import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be done with a disk, and the questions before it is.
enum Actions {
    private static var work: Work { .shared }
    private static func canErase(_ n: DiskNode) -> Bool { !n.isProtected && !n.isReadOnly && !n.isContainer }
    private static func isOpen(_ n: DiskNode) -> Bool { n.all.contains { !$0.mounts.isEmpty } }

    static func buttons(_ n: DiskNode, _ w: DiskWindow) -> [Button] {
        var out: [Button] = []
        func add(_ title: String, if condition: Bool = true, _ action: @escaping () -> Void) { if condition { out.append(Button(title, action: action)) } }
        add(tr("Unlock…"), if: n.isEncrypted && n.children.isEmpty) { unlock(n, w) }
        add(tr("Open"), if: n.hasFiles && n.mounts.isEmpty && !n.isWhole) { work.open(n) { w.tell(tr("“\(n.name)” can’t be opened."), $0) } }
        add(tr("Show in Home"), if: !n.mounts.isEmpty) { FilesApp.open([n.mounts[0]]) }
        add(tr("Check…"), if: n.all.contains(where: \.hasFiles) && !(n.isProtected && !n.isWhole)) { check(n, w) }
        add(tr("Erase…"), if: canErase(n)) { erase(n, w) }
        add(tr("Rename…"), if: canErase(n) && n.hasFiles && !n.isWhole && Format(rawValue: n.format) != nil) { rename(n, w) }
        add(tr("Change Size…"), if: canErase(n) && n.hasFiles && n.kind == .part) { resize(n, w) }
        add(tr("Change Password…"), if: n.isEncrypted && n.format == "crypto_LUKS" && !n.isProtected) { changePassword(n, w) }
        add(tr("Delete…"), if: canErase(n) && n.kind == .part) { delete(n, w) }
        // Locking is done with the part around it, but is looked for here as well.
        if n.kind == .unlocked, let outer = DiskTree.shared.whole(of: n.id)?.all.first(where: { $0.children.contains { $0.id == n.id } }) { add(tr("Lock"), if: !n.isProtected) { w.select(outer.id); close(outer, w) } }
        else { add(n.isEncrypted ? tr("Lock") : tr("Close"), if: !n.isProtected && !n.isWhole && (n.isEncrypted ? !n.children.isEmpty : !n.mounts.isEmpty)) { close(n, w) } }
        add(tr("Eject"), if: n.isWhole && n.canEject && !n.isProtected) { eject(n, w) }
        return out
    }
    /// What the toolbar may do: check, erase or write to it, and open it (false) or close it (true).
    struct Tools {
        var canCheck = false
        var canErase = false
        var mount: Bool?
    }
    static func tools(_ n: DiskNode, _ w: DiskWindow) -> Tools {
        var out = Tools()
        out.canCheck = n.all.contains(where: \.hasFiles) && !(n.isProtected && !n.isWhole)
        out.canErase = canErase(n)
        if n.hasFiles, !n.isWhole, !n.isProtected { out.mount = !n.mounts.isEmpty }
        else if n.isWhole, n.all.contains(where: { $0.hasFiles && !$0.isProtected }) { out.mount = isOpen(n) }
        return out
    }
    /// Partition on the Mac: a new part in the largest free room.
    static func largestGap(_ disk: DiskNode) -> (offset: Int64, size: Int64)? {
        // As the Add button beside free space.
        guard disk.isWhole, !disk.table.isEmpty, !disk.isReadOnly else { return nil }
        return disk.gaps.filter { $0.size >= 1 << 24 }.max { $0.size < $1.size }
    }
    /// Mount and Unmount on the Mac: all of a disk, or one part.
    static func mountOrUnmount(_ n: DiskNode, _ w: DiskWindow) {
        let parts = n.isWhole ? n.all.filter { $0.hasFiles && !$0.isProtected && !$0.isWhole } : [n]
        if parts.contains(where: { !$0.mounts.isEmpty }) {
            for part in parts where !part.mounts.isEmpty { close(part, w) }
        } else {
            for part in parts { work.open(part) { w.tell(tr("“\(part.name)” can’t be opened."), $0) } }
        }
    }
    static func items(_ n: DiskNode, _ w: DiskWindow) -> [MenuItem] {
        let isBusy = DiskTree.shared.whole(of: n.id).map { work.now[$0.id] != nil } ?? false
        return buttons(n, w).map { button in MenuItem(button.title, isEnabled: !isBusy) { button.action() } }
            + [.separator, MenuItem(tr("Make an Image…"), isEnabled: !isBusy) { makeImage(n, w) }, MenuItem(tr("Write an Image to It…"), isEnabled: !isBusy && canErase(n)) { restore(n, w) }]
    }
    static func imageItems() -> [MenuItem] {
        [MenuItem(tr("New Image…"), shortcut: Shortcut("n")) { DiskWindow.show(); newImage(DiskWindow.current!) }, MenuItem(tr("Open Image…"), shortcut: Shortcut("o")) { DiskWindow.show(); openImage(DiskWindow.current!) }]
    }

    // MARK: Questions

    /// Name, format and password of a new disk.
    private final class Form {
        let name = TextField("", placeholder: tr("Untitled")), format: PopUpButton, use = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 3), locks = Checkbox(tr("Encrypt with a password")),
            password = TextField(placeholder: tr("Password"), isSecure: true), again = TextField(placeholder: tr("Password Again"), isSecure: true), size: TextField?, table: PopUpButton?, isThorough: Checkbox?
        private let formats: [Format], most: Int64
        var changed: () -> Void = {}
        init(name: String, formats: [Format], most: Int64, hasSize: Bool = false, hasTable: Bool = false, hasThorough: Bool = false, hasLock: Bool = true, start: Format = .exfat) {
            self.formats = formats.isEmpty ? [.ext4] : formats
            self.most = most
            format = PopUpButton(self.formats.map(\.title), selected: self.formats.firstIndex(of: start) ?? 0)
            size = hasSize ? TextField(most == .max ? "1 GB" : FileSize.text(most), placeholder: tr("Size, such as 20 GB")) : nil
            table = hasTable ? PopUpButton([tr("GUID, for all computers of today"), tr("MBR, for old ones")]) : nil
            isThorough = hasThorough ? Checkbox(tr("Overwrite all of it (takes hours)")) : nil
            self.name.text = name
            (self.name.accessibilityLabel, format.accessibilityLabel, password.accessibilityLabel, again.accessibilityLabel) = (tr("Name"), tr("Format"), tr("Password"), tr("Password Again"))
            size?.accessibilityLabel = tr("Size")
            table?.accessibilityLabel = tr("Table")
            locks.isHidden = !hasLock
            format.onChange = { [unowned self] _ in update() }
            locks.onChange = { [unowned self] _ in update() }
            for field in [self.name, password, again] + (size.map { [$0] } ?? []) { field.onChange = { [unowned self] _ in changed() } }
            update()
        }
        private func update() {
            use.text = chosen.use
            (password.isHidden, again.isHidden) = (locks.state != .on, locks.state != .on)
            stack.setNeedsLayout()
            changed()
        }
        var chosen: Format { formats[format.selected] }
        lazy var stack: Stack = {
            let views: [View?] = [name, size, format, use, table, locks, password, again, isThorough]
            return Stack(.vertical, spacing: 10, alignment: .fill, views.compactMap { $0 })
        }()
        var wanted: Int64 { size.flatMap { $0.text == FileSize.text(most) ? most : SizeText.read($0.text) } ?? (size == nil ? most : 0) }
        /// Why it can't be done like this, if anything is wrong; empty as long as something is missing.
        var problem: String? {
            let title = name.text.trimmingCharacters(in: .whitespaces)
            if title.isEmpty { return "" }
            if let problem = chosen.problem(title) { return problem }
            if let size {
                if size.text.isEmpty { return "" }
                if wanted == 0 { return tr("A size looks like “20 GB”.") }
                if wanted > most { return tr("There is room for \(FileSize.text(most)).") }
            }
            if wanted < chosen.smallest { return "\(chosen.title) needs at least \(FileSize.text(chosen.smallest))." }
            if locks.state == .on {
                if password.text.isEmpty || again.text.isEmpty { return "" }
                if password.text.count < 8 { return tr("The password needs at least 8 signs.") }
                if password.text != again.text { return tr("The passwords are not the same.") }
            }
            return nil
        }
        var recipe: Work.Recipe {
            Work.Recipe(name: name.text.trimmingCharacters(in: .whitespaces), format: chosen, password: locks.state == .on ? password.text : "", table: table?.selected == 1 ? "dos" : "gpt", isThorough: isThorough?.state == .on)
        }
        /// Keeps the first button of the question right.
        func watch(_ alert: Alert, _ message: String) {
            changed = { [unowned self, weak alert] in
                let problem = problem
                alert?.setReady(problem == nil)
                alert?.setMessage(problem.flatMap { $0.isEmpty ? nil : $0 } ?? message)
            }
            changed()
        }
    }
    private static func ask(_ title: String, _ message: String, _ form: Form, _ button: String, isDestructive: Bool, _ w: DiskWindow, _ action: @escaping () -> Void) {
        let alert = Alert(title, message: message, style: isDestructive ? .warning : .message)
        alert.extra = form.stack
        // The form lives as long as its question.
        alert.button(button, role: isDestructive ? .destructive : .normal) { _ = form; action() }.button(tr("Cancel"), role: .cancel)
        alert.show(on: w.window)
        form.watch(alert, message)
    }
    private static func formats(_ size: Int64) -> [Format] { Format.allCases.filter { $0.smallest <= size && ($0 != .vfat || size <= 2 << 40) } }

    static func erase(_ n: DiskNode, _ w: DiskWindow) {
        let start = Format(rawValue: n.format) ?? (n.isExternal ? .exfat : .btrfs)
        let old = n.label.isEmpty || Format(rawValue: n.format) == nil ? tr("Untitled") : n.label
        let form = Form(name: old, formats: formats(n.size), most: n.size, hasTable: n.isWhole, hasThorough: true, hasLock: n.kind != .unlocked, start: start)
        let names = n.isWhole ? n.children.filter { !$0.isContainer }.map { "“\($0.name)”" } : []
        let some = names.prefix(4).joined(separator: ", ")
        let what = names.isEmpty ? tr("Everything on it will be gone for ever.") : names.count > 4 ? tr("Everything on it will be gone for ever: \(some) and more.") : tr("Everything on it will be gone for ever: \(some).")
        ask(tr("Erase “\(n.name)” (\(FileSize.text(n.size)))?"), what, form, tr("Erase"), isDestructive: true, w) {
            work.erase(n, form.recipe) { w.tell(tr("“\(n.name)” can’t be erased."), $0) }
        }
    }
    static func add(_ disk: DiskNode, _ gap: (offset: Int64, size: Int64), _ w: DiskWindow) {
        let form = Form(name: tr("Untitled"), formats: formats(gap.size), most: gap.size, hasSize: true, start: disk.isExternal ? .exfat : .btrfs)
        ask(tr("Add a part to “\(disk.name)”"), tr("Nothing that is on the disk is changed."), form, tr("Add"), isDestructive: false, w) {
            work.addPart(disk, at: gap.offset, size: form.wanted >= gap.size ? 0 : form.wanted, form.recipe) { w.tell(tr("The part can’t be added."), $0) }
        }
    }
    static func newImage(_ w: DiskWindow) {
        let form = Form(name: tr("Untitled"), formats: Format.allCases, most: .max, hasSize: true)
        ask(tr("New Image"), tr("A file that can be used like a disk. It grows with what is put into it."), form, tr("Next…"), isDestructive: false, w) {
            let recipe = form.recipe, size = form.wanted
            FileDialog.save(tr("Save Image"), name: recipe.name + ".img", on: w.window) { answer in
                guard let path = answer?.files.first else { return }
                work.newImage(path, size: size, recipe) { result in
                    switch result { case .success(let id): w.select(id); case .failure(let failure): w.tell(tr("The image can’t be made."), failure) }
                }
            }
        }
    }
    static func openImage(_ w: DiskWindow) {
        FileDialog.open(tr("Open Image"), kinds: tr("Disk Images"), endings: ["img", "iso", "raw"], several: false, on: w.window) { paths in if let path = paths.first { openImage(path, w) } }
    }
    static func openImage(_ path: String, _ w: DiskWindow) {
        if let old = DiskTree.shared.all.first(where: { $0.file == path }) { return w.select(old.id) }
        work.openImage(path) { result in
            switch result { case .success(let id): w.select(id); case .failure(let failure): w.tell(tr("“\((path as NSString).lastPathComponent)” can’t be opened."), failure) }
        }
    }
    static func makeImage(_ n: DiskNode, _ w: DiskWindow) {
        FileDialog.save(tr("Make an Image"), name: n.name.replacingOccurrences(of: "/", with: "-") + ".img", on: w.window) { answer in
            guard let path = answer?.files.first else { return }
            work.copy(n, file: path, isRestoring: false) { failure in
                w.tell(tr("The image can’t be made."), failure)
                if failure == nil { Alert(tr("The image is ready."), message: path).button(tr("OK")).button(tr("Show in Home")) { FilesApp.show([path]) }.show(on: w.window) }
            }
        }
    }
    static func restore(_ n: DiskNode, _ w: DiskWindow) {
        FileDialog.open(tr("Write an Image to “\(n.name)”"), kinds: tr("Disk Images"), endings: ["img", "iso", "raw"], several: false, on: w.window) { paths in
            guard let path = paths.first else { return }
            Alert(tr("Write “\((path as NSString).lastPathComponent)” to “\(n.name)” (\(FileSize.text(n.size)))?"), message: tr("Everything that is on “\(n.name)” now will be gone for ever."), style: .warning).button(tr("Write"), role: .destructive) {
                work.copy(n, file: path, isRestoring: true) { failure in
                    w.tell(tr("The image can’t be written."), failure)
                    if failure == nil { Alert(tr("The image was written to “\(n.name)”.")).show(on: w.window) }
                }
            }.button(tr("Cancel"), role: .cancel).show(on: w.window)
        }
    }
    static func delete(_ n: DiskNode, _ w: DiskWindow) {
        Alert(tr("Delete “\(n.name)” (\(FileSize.text(n.size)))?"), message: tr("Everything on it will be gone for ever. Its room can be used for something else then."), style: .warning).button(tr("Delete"), role: .destructive) {
            let disk = DiskTree.shared.whole(of: n.id)?.id
            work.delete(n) { failure in if failure == nil, let disk { w.select(disk) }; w.tell(tr("“\(n.name)” can’t be deleted."), failure) }
        }.button(tr("Cancel"), role: .cancel).show(on: w.window)
    }
    static func rename(_ n: DiskNode, _ w: DiskWindow) {
        guard let format = Format(rawValue: n.format) else { return }
        let field = TextField(n.label, placeholder: tr("Name")), alert = Alert(tr("What should “\(n.name)” be called?"))
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        let check = { [weak alert] in
            let name = field.text.trimmingCharacters(in: .whitespaces), problem = format.problem(name)
            alert?.setReady(!name.isEmpty && problem == nil && name != n.label)
            alert?.setMessage(problem ?? "")
        }
        field.onChange = { _ in check() }
        alert.button(tr("Rename")) { work.rename(n, format.label(field.text.trimmingCharacters(in: .whitespaces))) { w.tell(tr("“\(n.name)” can’t be renamed."), $0) } }.button(tr("Cancel"), role: .cancel).show(on: w.window)
        check()
    }
    static func resize(_ n: DiskNode, _ w: DiskWindow) {
        work.limits(n) { result in
            switch result {
            case .failure(let failure): w.tell("The size of “\(n.name)” stays as it is.", failure)
            case .success(let range):
                guard range.upperBound - range.lowerBound > 1 << 20 else { return w.tell(tr("The size of “\(n.name)” stays as it is."), Work.Failure(message: tr("It is full, and there is no free space behind it."))) }
                let field = TextField(FileSize.text(n.size), placeholder: tr("Size, such as 20 GB")), low = Double(range.lowerBound), high = Double(range.upperBound), slider = Slider(Double(n.size), in: low...high)
                (field.accessibilityLabel, slider.accessibilityLabel) = (tr("Size"), tr("Size"))
                var size = n.size
                let words = tr("From \(FileSize.text(range.lowerBound)) to \(FileSize.text(range.upperBound)). What is on it stays. Copy what matters first all the same."), alert = Alert(tr("How large should “\(n.name)” be?"), message: words)
                alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, [field, slider])
                slider.onChange = { [weak alert] value in size = Int64(value); field.text = FileSize.text(size); alert?.setMessage(words); alert?.setReady(abs(size - n.size) > 1 << 20) }
                field.onChange = { [weak alert] text in
                    let new = SizeText.read(text).map { abs($0 - range.upperBound) < range.upperBound / 100 ? min($0, range.upperBound) : $0 }, fits = new.map(range.contains) ?? false
                    if let new, fits { size = new; slider.set(Double(new)) }
                    alert?.setReady(fits && abs(size - n.size) > 1 << 20)
                }
                alert.button(tr("Change Size")) { work.resize(n, to: size) { w.tell(tr("The size of “\(n.name)” can’t be changed."), $0) } }.button(tr("Cancel"), role: .cancel).show(on: w.window)
                alert.setReady(false)
            }
        }
    }
    static func unlock(_ n: DiskNode, _ w: DiskWindow, _ problem: String = "") {
        let field = TextField(placeholder: tr("Password"), isSecure: true), alert = Alert(tr("Enter the password of “\(n.name)”."), message: problem)
        alert.extra = field
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.button(tr("Unlock")) {
            work.unlock(n, field.text) { failure in
                if let failure, !failure.isQuiet { return unlock(n, w, failure.message) }
                if failure == nil, let inner = DiskTree.shared.find(n.id)?.children.first { w.select(inner.id) }
            }
        }.button(tr("Cancel"), role: .cancel).show(on: w.window)
        alert.setReady(false)
    }
    static func changePassword(_ n: DiskNode, _ w: DiskWindow) {
        let fields = [tr("Password of Now"), tr("New Password"), tr("New Password Again")].map { TextField(placeholder: $0, isSecure: true) }, alert = Alert(tr("Change the password of “\(n.name)”."), message: tr("Without it nobody can read the disk, and nobody can find it out."))
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, fields)
        let check = { [weak alert] in alert?.setReady(!fields[0].text.isEmpty && fields[1].text.count >= 8 && fields[1].text == fields[2].text) ?? () }
        fields.forEach { $0.onChange = { _ in check() } }
        alert.button(tr("Change")) { work.changePassword(n, fields[0].text, fields[1].text) { w.tell(tr("The password can’t be changed."), $0) } }.button(tr("Cancel"), role: .cancel).show(on: w.window)
        check()
    }
    static func check(_ n: DiskNode, _ w: DiskWindow) {
        Alert(tr("Check “\(n.name)” for damage?"), message: tr("It is closed for a while, so quit the apps that use it. Files stay as they are unless you choose to repair.")).button(tr("Check")) { run(false) }.button(tr("Check and Repair")) { run(true) }.button(tr("Cancel"), role: .cancel).show(on: w.window)
        func run(_ repairs: Bool) {
            work.check(n, repairs: repairs) { result in
                guard case .success(let found) = result else { if case .failure(let failure) = result { w.tell(tr("“\(n.name)” can’t be checked."), failure) }; return }
                let lines = found.map { name, health in
                    switch health {
                    case .good: tr("\(name): in order")
                    case .repaired: tr("\(name): was damaged, and is repaired")
                    case .damaged: tr("\(name): damaged")
                    default: tr("\(name): can’t be checked while it is used, or with this format")
                    }
                }
                let isBad = found.contains { $0.1 == .damaged }, isGood = found.allSatisfy { $0.1 == .good }
                let alert = Alert(isBad ? tr("“\(n.name)” is damaged.") : isGood ? tr("“\(n.name)” is in order.") : tr("“\(n.name)” was checked."), message: isGood && found.count == 1 ? "" : lines.joined(separator: "\n") + (isBad ? "\n\n" + (repairs ? tr("Copy what can still be read, then erase it.") : tr("Copy what matters before you repair it.")) : ""), style: isBad ? .warning : .message)
                if isBad, !repairs { alert.button(tr("Repair")) { run(true) }.button(tr("Not Now"), role: .cancel) }
                alert.show(on: w.window)
            }
        }
    }
    static func close(_ n: DiskNode, _ w: DiskWindow) { work.close(n) { w.tell(tr("“\(n.name)” can’t be closed."), $0) } }
    static func eject(_ n: DiskNode, _ w: DiskWindow) { work.eject(n) { w.tell(tr("“\(n.name)” can’t be ejected."), $0) } }
}

enum MainMenu {
    private static let disk = MenuItem(tr("Disk"), submenu: Menu([]))
    static func refresh() {
        let window = DiskWindow.current
        disk.submenu!.items = window.flatMap { window in window.node.map { Actions.items($0, window) } } ?? [MenuItem(tr("No Disk Is Selected"), isEnabled: false) {}]
    }
    static func make() -> Menu {
        refresh()
        return Menu([.file(Actions.imageItems()), .edit([]), disk, .window([MenuItem(tr("Disk Utility"), shortcut: Shortcut("0")) { DiskWindow.show() }])])
    }
}
