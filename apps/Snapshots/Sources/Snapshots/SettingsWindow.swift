import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import SnapshotWork

/// Whether snapshots are taken, and which disk has a copy of them.
final class SettingsWindow {
    private static var current: SettingsWindow?
    static func show() {
        let window = current ?? SettingsWindow()
        current = window
        window.window.activate()
    }
    private static let given = ProcessInfo.processInfo.environment, settingsFile = given["LARKSPUR_SNAPSHOTS_SETTINGS"] ?? SnapshotPlace.settings, stateFile = given["LARKSPUR_SNAPSHOTS_STATE"] ?? SnapshotPlace.state
    private let window = Window(title: tr("Snapshots Settings"), size: Size(560, 400), minimumSize: Size(560, 400))
    private let hourly = Switch(), card = Card([]), note = Note(""), whole: Stack
    private var settings = SnapshotSettings(), state = SnapshotState(), timer: EventLoop.Timer?, isBusy = false

    private init() {
        whole = Stack(.vertical, spacing: 10, insets: Insets(20), alignment: .fill, [])
        whole.addSubview(Card([Row(tr("Take a snapshot every hour"), note: tr("Those of the last day are kept, then one for each day and later one for each week."), hourly)]))
        whole.addSubview(Note(tr("Snapshots take little space: only what has changed. When the disk gets full, the oldest go first.")))
        whole.addSubview(Heading(tr("Backup Disk")))
        whole.addSubview(card)
        whole.addSubview(note)
        window.content.addSubview(Filling(whole))
        hourly.onChange = { [unowned self] on in ask(.turn(on: on), tr("That can’t be changed.")) }
        window.onClose = { [unowned self] in timer?.cancel(); Self.current = nil }
        timer = Application.shared.loop.schedule(after: 1, every: 1) { [unowned self] in read() }
        read(isFirst: true)
    }
    private func read(isFirst: Bool = false) {
        let (a, b) = (SnapshotSettings.read(Self.settingsFile), SnapshotState.read(Self.stateFile))
        guard !isBusy, isFirst || a != settings || b != state else { return }
        (settings, state) = (a, b)
        show()
    }
    private func show() {
        hourly.isOn = settings.isOn
        if let disk = settings.disk {
            let remove = Button(tr("Stop Using…")) { [unowned self] in forget() }, eject = Button(tr("Eject")) { [unowned self] in ask(.closeDisk, tr("The backup disk can’t be ejected.")) }
            let when = state.backedUp > 0 ? tr("Last backup: \(Date(timeIntervalSince1970: state.backedUp).formatted(date: .abbreviated, time: .shortened))") : tr("No backup yet")
            card.show([Row(disk.title, note: disk.isEncrypted ? tr("Encrypted. \(when)") : when, Stack(.horizontal, spacing: 8, [eject, remove]))])
            note.text = state.isWorking ? tr("A backup is being made…") : !state.problem.isEmpty ? KeeperTool.translated(state.problem) : tr("Whenever the disk is plugged in, the latest snapshot is copied to it, and then every hour.")
        } else {
            let choose = Button(tr("Choose Disk…")) { [unowned self] in choose() }
            card.show([Row(tr("None"), note: tr("If this computer is lost or its disk breaks, the snapshots on it are gone too."), choose)])
            note.text = state.problem
        }
        whole.setNeedsLayout()
        window.content.setNeedsLayout()
    }
    private func ask(_ request: SnapshotRequest, _ title: String, _ done: @escaping (Bool) -> Void = { _ in }) {
        isBusy = true
        Application.shared.loop.inBackground({ KeeperTool.ask(request) }) { [weak self] trouble in
            guard let self else { return }
            isBusy = false
            read(isFirst: true)
            if let trouble, !trouble.isEmpty { Alert(title, message: KeeperTool.translated(trouble), style: .warning).show(on: window) }
            done(trouble == nil)
        }
    }

    // MARK: The disk

    private func choose() {
        Application.shared.loop.inBackground({ () -> [Disk] in
            if let test = Self.given["LARKSPUR_SNAPSHOTS_DISKS"] { return FileManager.default.contents(atPath: test).flatMap { try? JSONDecoder().decode([Disk].self, from: $0) } ?? [] }
            return (try? Disk.all()) ?? []
        }) { [weak self] disks in self?.choose(disks.filter { !$0.isOurs && !$0.isReadOnly && $0.size > 8_000_000_000 && ($0.isRemovable || $0.connection == "usb" || $0.parts.allSatisfy { $0.mounts.isEmpty }) }) }
    }
    private func choose(_ disks: [Disk]) {
        guard !disks.isEmpty else { Alert(tr("There is no disk for backups."), message: tr("Plug in a USB disk with at least 8 GB, and try again.")).show(on: window); return }
        let which = PopUpButton(disks.map { "\($0.title), \(FileSize.text($0.size))" }) { _ in }
        which.accessibilityLabel = tr("Disk")
        let encrypts = Checkbox(tr("Encrypt the backups"), state: .on) { _ in }, alert = Alert(tr("Which disk should have the backups?"), message: tr("It is used for nothing else."))
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, [which, encrypts, Note(tr("Without encryption, anybody who finds the disk can read your files."))])
        alert.button(tr("Continue")) { [unowned self] in
            let disk = disks[which.selected]
            if disk.parts.contains(where: { $0.name == SnapshotPlace.partition }) { adopt(disk) } else if encrypts.state == .on { password(disk) } else { erase(disk, nil) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
    }
    private func secret(_ name: String) -> TextField { let f = TextField(placeholder: name, isSecure: true); f.accessibilityLabel = name; return f }
    /// It has backups already.
    private func adopt(_ disk: Disk) {
        let isEncrypted = disk.parts.contains { $0.name == SnapshotPlace.partition && $0.fileSystem == "crypto_LUKS" }, field = secret(tr("Password of the backup disk"))
        let alert = Alert(tr("“\(disk.title)” has backups already."), message: isEncrypted ? tr("Type its password to go on with them.") : tr("Do you want to go on with them?"))
        if isEncrypted { alert.extra = field }
        var shown: Window?
        alert.button(tr("Use Them"), staysOpen: true) { [unowned self] in
            alert.setReady(false)
            let typed = isEncrypted ? field.text : nil
            Application.shared.loop.inBackground({ KeeperTool.ask(.adoptDisk(path: disk.path, password: typed)) }) { [weak self] trouble in
                alert.setReady(true)
                if let trouble { return alert.setMessage(trouble.isEmpty ? tr("Nothing was changed.") : trouble) }
                shown?.close()
                self?.read(isFirst: true)
            }
        }
        alert.button(tr("Erase Them…"), role: .destructive) { [unowned self] in password(disk) }
        alert.button(tr("Cancel"), role: .cancel)
        shown = alert.show(on: window)
        if isEncrypted { shown?.focus(field) }
    }
    private func password(_ disk: Disk) {
        let first = secret(tr("Password")), second = secret(tr("Once more")), alert = Alert(tr("Choose a password for the backups."), message: tr("This computer remembers it. You need it on any other, so write it down: nobody can open the disk without it."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [first, second, Note(tr("At least \(DiskKeys.shortestWithoutChip) characters. A few words are good."))])
        var shown: Window?
        alert.button(tr("Continue"), staysOpen: true) { [unowned self] in
            if first.text.count < DiskKeys.shortestWithoutChip { return alert.setMessage(tr("The password needs at least \(DiskKeys.shortestWithoutChip) characters.")) }
            if first.text != second.text { return alert.setMessage(tr("The two were not the same.")) }
            shown?.close()
            erase(disk, first.text)
        }
        alert.button(tr("Cancel"), role: .cancel)
        shown = alert.show(on: window)
        shown?.focus(first)
    }
    private func erase(_ disk: Disk, _ password: String?) {
        let there = disk.parts.map(\.title).joined(separator: ", ")
        let alert = Alert(tr("Erase “\(disk.title)”?"), message: there.isEmpty ? tr("Everything on this disk (\(FileSize.text(disk.size))) is deleted, and can’t be brought back.") : tr("Everything on this disk (\(FileSize.text(disk.size)): \(there)) is deleted, and can’t be brought back."), style: .warning)
        alert.button(tr("Erase"), role: .destructive) { [unowned self] in
            note.text = tr("The disk is being prepared…")
            ask(.useDisk(path: disk.path, fingerprint: disk.fingerprint, password: password), tr("The disk can’t be used.")) { [weak self] isDone in
                // The first backup takes the longest, and nobody has to wait for it.
                if isDone { self?.ask(.take, tr("The first backup could not be made.")) }
            }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
    }
    private func forget() {
        let alert = Alert(tr("Stop using this backup disk?"), message: tr("The backups on it stay. You can choose the disk again later, and go on with them."))
        alert.button(tr("Stop Using")) { [unowned self] in ask(.forgetDisk, tr("That can’t be changed.")) }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
    }
}
