import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One question of the installer.
class Step: View {
    unowned let installer: InstallerWindow
    var draft: Draft { installer.draft }
    let body = Stack(.vertical, spacing: 10, alignment: .fill)
    private lazy var scroller = ScrollView(body)
    private let mark: View, heading: Label, words: Label
    static let width = 500.0

    var next: String { tr("Continue") }
    var canGoBack: Bool { true }
    var isReady: Bool { true }

    init(_ installer: InstallerWindow, _ symbol: Symbol, _ title: String, _ text: String) {
        self.installer = installer
        mark = StepMark(symbol)
        heading = Label(title, font: Font(size: 22, weight: 700), alignment: .center, maxLines: 2)
        words = Label(text, font: Font(size: 13), isSecondary: true, alignment: .center, maxLines: 0)
        super.init()
        heading.isHeading = true
        mark.isAccessibilityHidden = true
        for view in [mark, heading, words, scroller] as [View] { addSubview(view) }
        build()
    }
    func build() {}
    /// It shows, perhaps again.
    func appear() {}
    /// Continue was pressed.
    func leave() { installer.goOn() }
    func add(_ views: View...) { views.forEach(body.addSubview) }
    func say(_ title: String? = nil, _ text: String) {
        if let title { heading.text = title }
        words.text = text
        setNeedsLayout()
    }

    override func layout() {
        let w = min(Self.width, bounds.width - 48), x = ((bounds.width - w) / 2).rounded()
        mark.frame = Rect((bounds.width - 56) / 2, 22, 56, 56)
        var y = 90.0
        for (view, gap) in [(heading, 6.0), (words, 18)] as [(Label, Double)] {
            let height = view.naturalSize(forWidth: w).height
            view.frame = Rect(x, y, w, height)
            y += height + gap
        }
        // As wide as the window, so that the bar is at its edge if there are many disks.
        scroller.contentInsets = Insets(top: 2, left: x, bottom: 8, right: x)
        scroller.frame = Rect(0, y - 2, bounds.width, bounds.height - y + 2)
    }
}

private final class StepMark: View {
    private let symbol: Symbol
    init(_ symbol: Symbol) { self.symbol = symbol; super.init() }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 14, theme.accent)
        canvas.draw(symbol, in: bounds, size: 34, weight: 1.3, theme.onAccent)
    }
}

// MARK: Language

final class RegionStep: Step {
    private var languageRow: LinkRow!, keyboardRow: LinkRow!, zoneRow: LinkRow!
    private let field = TextField(placeholder: tr("Type something"))
    init(_ installer: InstallerWindow) { super.init(installer, .globe, tr("Language and Keyboard"), tr("Larkspur, dates and numbers follow the language.")) }

    override func build() {
        languageRow = LinkRow(tr("Language")) { [unowned self] in askForLanguage() }
        keyboardRow = LinkRow(tr("Keyboard")) { [unowned self] in askForKeyboard() }
        zoneRow = LinkRow(tr("Time zone")) { [unowned self] in askForZone() }
        add(Card([languageRow, keyboardRow, zoneRow]), Card([Row(tr("Try the keyboard"), share: 0.55, field)]),
            Note(tr("Passwords are typed with this keyboard, also when the computer starts.")))
    }
    override func appear() {
        languageRow.value = SystemLanguage.title(draft.language)
        keyboardRow.value = KeyboardLayout.find(draft.keyboard).title
        zoneRow.value = SystemClock.title(draft.zone)
    }
    private func use(keyboard: String) {
        draft.keyboard = keyboard
        // So that the password is what the user thinks it is.
        if InstallerWindow.isLive { KeyboardSettings.store.change { $0.layouts = [keyboard] } }
    }
    private func askForLanguage() {
        let all = SystemLanguage.all
        Chooser(tr("Language"), list: tr("Languages"), choices: all.map { (SystemLanguage.title($0), SystemLanguage.englishTitle($0)) }, chosen: all.firstIndex(of: draft.language), confirm: tr("Choose")) { [unowned self] in
            draft.language = all[$0]
            if let keyboard = Places.keyboard(for: all[$0]) { use(keyboard: keyboard) }
            if let zone = Places.zone(for: all[$0]) { draft.zone = zone }
            installer.speak(all[$0])
        }.show(on: installer.window)
    }
    private func askForKeyboard() {
        let all = KeyboardLayout.all
        Chooser(tr("Keyboard"), list: tr("Layouts"), choices: all.map { ($0.title, $0.id) }, chosen: all.firstIndex { $0.id == draft.keyboard }, confirm: tr("Choose")) { [unowned self] in
            use(keyboard: all[$0].id)
            appear()
        }.show(on: installer.window)
    }
    private func askForZone() {
        SystemClock.shared.loadZones { [weak self] in
            guard let self else { return }
            let zones = SystemClock.shared.zones
            Chooser(tr("Time Zone"), list: tr("Cities"), choices: zones.map { (SystemClock.title($0), $0) }, chosen: zones.firstIndex(of: draft.zone), confirm: tr("Choose")) { [weak self] in
                self?.draft.zone = zones[$0]
                self?.appear()
            }.show(on: installer.window)
        }
    }
}

// MARK: Disk

final class DiskStep: Step {
    private let list = Card([]), ways = RadioGroup([]), note = Note(""), wheel = Spinner(), again = Button(tr("Look Again")) {}
    private lazy var waysPart = Card([Inset(ways, Insets(top: 12, left: 12, bottom: 12, right: 12))])
    private var isLooking = false, places: [Order.Place] = []
    init(_ installer: InstallerWindow) { super.init(installer, .computer, tr("Where to Install"), tr("Nothing is changed before you confirm it at the end.")) }

    override var isReady: Bool { draft.disk != nil && !isLooking }
    override func build() {
        again.action = { [unowned self] in look() }
        ways.onChange = { [unowned self] in draft.place = places[$0]; tellMore() }
        add(list, waysPart, Stack(.horizontal, spacing: 12, [note, wheel, again]).stretching(note))
    }
    override func appear() { look() }
    private func look() {
        guard !isLooking else { return }
        isLooking = true
        (wheel.isSpinning, again.isEnabled) = (true, false)
        installer.update()
        Helper.disks { [weak self] disks in
            guard let self else { return }
            isLooking = false
            (wheel.isSpinning, again.isEnabled) = (false, true)
            draft.disks = (disks ?? []).filter { !$0.isOurs }
            let usable = draft.disks.filter { $0.trouble == nil }
            // A single one needs no choice, but is never chosen if there is another.
            draft.disk = draft.disk.flatMap { old in usable.first { $0.fingerprint == old.fingerprint } } ?? (draft.disks.count == 1 ? usable.first : nil)
            usual = disks == nil ? tr("The disks of this computer could not be read.")
                : draft.disks.isEmpty ? tr("There is no disk in this computer. If there is one, look in the computer’s firmware settings whether its storage is set to AHCI or NVMe instead of RAID.")
                : usable.isEmpty ? tr("None of these can be used.") : tr("The USB stick that Larkspur runs from is not in this list.")
            show()
        }
    }
    private var usual = ""
    private func show() {
        list.isHidden = draft.disks.isEmpty
        list.show(draft.disks.map { disk in DiskRow(disk, isChosen: disk == draft.disk) { [unowned self] in draft.disk = disk; show() } })
        // What keeps the most comes first.
        places = draft.disk.map { disk in [.freeSpace, .replaceOld, .wholeDisk].filter { disk.room($0) != nil } } ?? []
        if !places.contains(draft.place) || draft.place == .wholeDisk && !(ways.buttons.count > 1) { draft.place = places.first ?? .wholeDisk }
        if let disk = draft.disk {
            let (others, free) = (Draft.list(disk.otherSystems), Draft.size(disk.room(.freeSpace) ?? 0))
            ways.setTitles(places.map {
                switch $0 {
                case .freeSpace: disk.otherSystems.isEmpty ? tr("Use the free space (\(free)) and keep what is there") : tr("Use the free space (\(free)) and keep \(others)")
                case .replaceOld: disk.otherSystems.isEmpty ? tr("Replace the old Larkspur and keep what is there") : tr("Replace the old Larkspur and keep \(others)")
                case .wholeDisk: tr("Use the whole disk and erase everything on it")
                }
            }, selected: places.firstIndex(of: draft.place))
        }
        waysPart.isHidden = places.count < 2
        tellMore()
        body.setNeedsLayout()
        installer.update()
    }
    private func tellMore() {
        note.text = usual
        if let disk = draft.disk, places == [.wholeDisk], !disk.otherSystems.isEmpty {
            note.text = disk.otherSystems.contains("Windows") && disk.table == "gpt"
                ? tr("Everything on this disk will be erased. To keep Windows, make its volume smaller first: start Windows, open Disk Management and shrink it by \(Draft.size(Disk.least)) or more. More is better.")
                : tr("Everything on this disk will be erased. Larkspur can’t go next to \(Draft.list(disk.otherSystems)) here.")
        } else if draft.disk != nil, draft.place == .wholeDisk { note.text = tr("Everything on this disk will be erased.") }
        else if draft.disk != nil { note.text = tr("When the computer starts, a menu asks which system to use.") }
        body.setNeedsLayout()
    }
}

/// A disk with what is on it, to choose.
final class DiskRow: PressControl {
    let disk: Disk
    private let name: Label, about: Label, isChosen: Bool, choose: () -> Void
    init(_ disk: Disk, isChosen: Bool, _ choose: @escaping () -> Void) {
        (self.disk, self.isChosen, self.choose) = (disk, isChosen, choose)
        name = Label(disk.title, font: Font(size: 13, weight: 600))
        about = Label(Self.about(disk), font: Font(size: 11.5), isSecondary: true, maxLines: 2)
        super.init()
        isEnabled = disk.trouble == nil
        for view in [name, about] { view.isAccessibilityHidden = true; addSubview(view) }
    }
    static func about(_ disk: Disk) -> String {
        let count = disk.parts.count, systems = Draft.list(disk.systems)
        let what = disk.trouble ?? (disk.systems.isEmpty ? disk.parts.isEmpty ? tr("Empty") : tr("\(count) volumes", one: "\(count) volume", count: count) : tr("Has \(systems)"))
        return Draft.size(disk.size) + (disk.connection == "usb" ? " · USB" : "") + " · " + what
    }
    override func press() { if isEnabled { choose() } }
    override var ringRect: Rect { bounds.insetBy(2) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 58) }
    override func layout() {
        let w = bounds.width - 62 - 40, rtl = Theme.isRightToLeft
        name.frame = Rect(rtl ? 40 : 62, 11, w, 17)
        about.frame = Rect(rtl ? 40 : 62, 31, w, 16)
    }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, h = bounds.height
        if isChosen { canvas.fill(bounds.insetBy(4), radius: 7, theme.accent.opacity(0.16)) } else if isPressed { canvas.fill(bounds.insetBy(4), radius: 7, theme.text.opacity(0.06)) }
        // A drive, seen from above.
        let box = Rect(rtl ? bounds.width - 48 : 16, h / 2 - 15, 32, 30), color = isEnabled ? theme.text : theme.disabledText
        canvas.fill(box, radius: 6, color.opacity(0.10))
        canvas.stroke(box, radius: 6, width: 1.2, color.opacity(0.55))
        canvas.fill(Rect(box.x + 6, box.y + 21, 12, 2), radius: 1, color.opacity(0.55))
        canvas.fill(Rect(box.x + 23, box.y + 20, 4, 4), radius: 2, isEnabled ? theme.accent : color.opacity(0.4))
        if isChosen { canvas.draw(.check, in: Rect(rtl ? 12 : bounds.width - 34, h / 2 - 11, 22, 22), size: 20, weight: 2, theme.accent) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: disk.title, value: isChosen ? tr("Chosen") : nil)
        (out.description, out.isEnabled, out.actions) = (about.text, isEnabled, [.press])
        return out
    }
}

// MARK: Account

final class AccountStep: Step {
    private let name = TextField(placeholder: tr("First and last name")), login = TextField(), computer = TextField()
    private let first = TextField(isSecure: true), second = TextField(isSecure: true), note = Note("")
    init(_ installer: InstallerWindow) { super.init(installer, .user, tr("Your Account"), tr("You log in with this password, and it is asked for before the system is changed.")) }

    override var isReady: Bool { draft.isAccountReady }
    override func build() {
        add(Card([Row(tr("Full name"), share: 0.6, name), Row(tr("Account name"), share: 0.6, login)]),
            Card([Row(tr("Password"), share: 0.6, first), Row(tr("Password again"), share: 0.6, second)]),
            Card([Row(tr("Name of the computer"), share: 0.6, computer)]), note)
        name.onChange = { [unowned self] in draft.nameChanged($0); show() }
        login.onChange = { [unowned self] in (draft.login, draft.hasOwnLogin) = ($0, !$0.isEmpty); show() }
        computer.onChange = { [unowned self] in (draft.computer, draft.hasOwnComputer) = ($0, !$0.isEmpty); show() }
        first.onChange = { [unowned self] in draft.password = $0; show() }
        second.onChange = { [unowned self] in draft.again = $0; show() }
    }
    override func appear() {
        (name.text, first.text, second.text) = (draft.fullName, draft.password, draft.again)
        show()
        installer.window.focus(name)
    }
    private func show() {
        if login.text != draft.login { login.text = draft.login }
        if computer.text != draft.computer { computer.text = draft.computer }
        note.text = draft.accountProblem ?? (draft.networkName.isEmpty ? "" : tr("Other computers in the network see this one as “\(draft.networkName)”."))
        body.setNeedsLayout()
        installer.update()
    }
}

// MARK: Encryption

final class EncryptionStep: Step {
    private lazy var toggle = Switch { [unowned self] in draft.isEncrypted = $0; show() }
    private let key = Label("", font: Font(size: 14, weight: 500, family: "monospace"), alignment: .center, maxLines: 2)
    private lazy var noted = Checkbox(tr("I have written down the recovery key")) { [unowned self] in draft.hasNotedKey = $0; installer.update() }
    private lazy var keyPart = Stack(.vertical, spacing: 10, alignment: .fill, [
        Heading(tr("Recovery Key")), Card([Inset(key, Insets(top: 16, left: 12, bottom: 16, right: 12))]),
        Note(tr("This opens the disk if you forget your password. Write it down or photograph it, and keep it away from this computer. It is not shown again. Without the password and this key, nobody can bring your files back.")), Inset(noted, Insets(top: 2, left: 12, bottom: 4, right: 12)),
        Card([Row(tr("Also make a recovery USB drive"), note: tr("Opens the disk while it is plugged in. Whoever has it can do that."), wantsDrive)]), drivePart])
    private lazy var wantsDrive = Switch { [unowned self] in draft.wantsDrive = $0; if $0 { look() }; show() }
    private let drives = RadioGroup([]), driveNote = Note("")
    private lazy var driveCard = Card([Inset(drives, Insets(top: 12, left: 12, bottom: 12, right: 12))])
    private lazy var drivePart = Stack(.vertical, spacing: 10, alignment: .fill, [driveCard, Stack(.horizontal, spacing: 12, [driveNote, Button(tr("Look Again")) { [unowned self] in look() }]).stretching(driveNote)])
    private var found: [RecoveryDrive] = []
    init(_ installer: InstallerWindow) { super.init(installer, .lock, tr("Encrypt This Disk?"), tr("Encryption keeps your files unreadable for somebody who takes the computer or its disk. You don’t need it to use Larkspur.")) }

    override var isReady: Bool { !draft.isEncrypted || draft.hasNotedKey && (!draft.wantsDrive || draft.recoveryDrive != nil) }
    override func build() { add(Card([Row(tr("Encrypt the disk"), note: draft.hasChip ? tr("Asks for your password each time the computer starts. This computer’s security chip stops others from guessing it, so it may be short.") : tr("Asks for your password each time the computer starts. This computer has no security chip against guessing, so the password has to be longer."), toggle)]), keyPart) }
    override func appear() {
        drives.onChange = { [unowned self] in draft.recoveryDrive = found[$0]; installer.update() }
        if draft.wantsDrive { look() }
        show()
    }
    private func look() {
        Helper.disks { [weak self] disks in
            guard let self else { return }
            found = RecoveryDrive.all(in: disks ?? [], except: draft.disk)
            if !found.contains(where: { $0 == self.draft.recoveryDrive }) { draft.recoveryDrive = found.count == 1 ? found[0] : nil }
            show()
        }
    }
    private func show() {
        toggle.isOn = draft.isEncrypted
        keyPart.isHidden = !draft.isEncrypted
        if draft.isEncrypted {
            let parts = draft.recoveryKey.split(separator: "-").map(String.init)
            key.text = parts.prefix(4).joined(separator: "-") + "-\n" + parts.suffix(4).joined(separator: "-")
            noted.state = draft.hasNotedKey ? .on : .off
            (wantsDrive.isOn, drivePart.isHidden, driveCard.isHidden) = (draft.wantsDrive, !draft.wantsDrive, found.isEmpty)
            drives.setTitles(found.map { "\($0.title) (\(Draft.size($0.size)))" }, selected: found.firstIndex { $0 == draft.recoveryDrive })
            driveNote.text = found.isEmpty ? tr("Plug in a USB drive that has a FAT or exFAT volume, as most have when they are new. Not the one that Larkspur runs from.") : tr("Only a small file is added. What is on the drive stays.")
        }
        body.setNeedsLayout()
        installer.update()
    }
}

// MARK: Summary

final class SummaryStep: Step {
    private let first = Heading(tr("What Will Be Erased")), erased = Card([]), answers = Card([])
    init(_ installer: InstallerWindow) { super.init(installer, .check, tr("Ready to Install"), tr("Nothing has been changed yet.")) }
    override var next: String { tr("Install…") }
    override func build() { add(first, erased, Heading(tr("What You Get")), answers) }
    override func appear() {
        guard let disk = draft.disk else { return }
        let parts = disk.parts.filter { $0.size >= 64_000_000 }.sorted { $0.size > $1.size }, most = 3
        let more = parts.count - most
        let lost = parts.prefix(most).map { "\($0.title), \(Draft.size($0.size))" } + (more > 0 ? [tr("and \(more) more", context: "volumes")] : [])
        first.text = draft.place == .freeSpace ? tr("Where It Goes") : tr("What Will Be Erased")
        let note = switch draft.place {
        case .wholeDisk: lost.isEmpty ? tr("The disk is empty.") : lost.joined(separator: " · ")
        case .freeSpace: disk.otherSystems.isEmpty ? tr("Only the free space is used. The rest stays.") : tr("Only the free space is used. \(Draft.list(disk.otherSystems)) stays.")
        case .replaceOld: disk.otherSystems.isEmpty ? tr("Only the old Larkspur, with the files of its users. The rest stays.") : tr("Only the old Larkspur, with the files of its users. \(Draft.list(disk.otherSystems)) stays.")
        }
        erased.show([Row(disk.title, note: note, Label(Draft.size(disk.room(draft.place) ?? disk.size), isSecondary: true))])
        func fact(_ name: String, _ value: String) -> Row { Row(name, Label(value, isSecondary: true)) }
        answers.show([fact(tr("Account"), "\(draft.fullName) (\(draft.login))"), fact(tr("Computer"), draft.networkName), fact(tr("Keyboard"), KeyboardLayout.find(draft.keyboard).title),
                      fact(tr("Time zone"), SystemClock.city(draft.zone)), fact(tr("Encryption"), !draft.isEncrypted ? tr("Off") : draft.wantsDrive ? tr("On, with a recovery drive") : tr("On"))])
        body.setNeedsLayout()
    }
    override func leave() {
        guard let disk = draft.disk, let order = draft.order else { return }
        let (size, systems) = (Draft.size(disk.size), Draft.list(disk.systems))
        let (title, message, yes) = switch draft.place {
        case .wholeDisk: ("Erase “\(disk.title)” and install Larkspur?", disk.systems.isEmpty ? tr("Everything on this disk (\(size)) will be lost. This cannot be undone.") : tr("Everything on this disk (\(size)) will be lost. That includes \(systems). This cannot be undone."), tr("Erase and Install"))
        case .freeSpace: ("Install Larkspur in the free space of “\(disk.title)”?", tr("The disk is divided anew. What is on it stays, but a copy of important files is a good idea before any change like this."), tr("Install"))
        case .replaceOld: ("Replace the old Larkspur on “\(disk.title)”?", tr("Its apps, settings and the files of all its users will be lost. This cannot be undone. What else is on the disk stays."), tr("Replace and Install"))
        }
        Alert(title, message: message, style: .warning)
            .button(yes, role: draft.place == .freeSpace ? .normal : .destructive) { [unowned self] in installer.install(order) }
            .button(tr("Cancel"), role: .cancel).show(on: installer.window)
    }
}

// MARK: Work

final class ProgressStep: Step {
    private let bar = ProgressBar(0), what = Label("", font: Font(size: 12), isSecondary: true, alignment: .center)
    init(_ installer: InstallerWindow) { super.init(installer, .larkspur, tr("Installing Larkspur"), tr("This takes a few minutes. Keep the USB stick in and the computer on.")) }
    override var canGoBack: Bool { false }
    override var isReady: Bool { false }
    override func build() {
        bar.accessibilityLabel = tr("Installing")
        add(Inset(bar, Insets(top: 30, left: 40, bottom: 4, right: 40)), what)
    }
    func show(_ news: News) {
        if let part = news.part { bar.value = part }
        switch news.step {
        case .checking: what.text = tr("Checking the disk")
        case .partitioning: what.text = tr("Dividing the disk")
        case .copying: what.text = (news.part ?? 0) < 0.62 ? tr("Copying the system") : tr("Checking the copy")
        case .encrypting: what.text = tr("Setting up encryption")
        case .settingUp: what.text = tr("Creating your account")
        case .starting, .finishing: what.text = tr("Making the computer start with Larkspur")
        case nil: break
        }
        body.setNeedsLayout()
    }
}

final class DoneStep: Step {
    init(_ installer: InstallerWindow) { super.init(installer, .larkspur, tr("Larkspur Is Installed"), tr("Restart the computer, and take out the USB stick when the screen goes dark.")) }
    override var canGoBack: Bool { false }
    override var next: String { tr("Restart") }
    override func leave() { Machine.restart(for: installer.window) }
}

final class FailedStep: Step {
    private let news: News
    init(_ installer: InstallerWindow, _ news: News) {
        self.news = news
        super.init(installer, .warning, tr("Larkspur Could Not Be Installed"), news.trouble ?? "")
    }
    override var canGoBack: Bool { false }
    override var next: String { tr("Try Again") }
    override func build() {
        add(Note(!news.hasChangedDisk ? tr("Nothing was changed on the disk.") : installer.draft.place != .wholeDisk ? tr("The other things on the disk were left alone. The space for Larkspur is free again.") : tr("The disk was already changed, so what was on it is gone. Installing again starts from the beginning.")))
    }
    override func leave() { installer.startOver() }
}
