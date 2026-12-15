import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The keys of the disk, which a program with the administrator's rights changes for us.
final class DiskEncryption {
    static let shared = DiskEncryption()
    /// Tests have one that does nothing to a disk.
    private static let test = ProcessInfo.processInfo.environment["LARKSPUR_DISK_TOOL"], folder = "/usr/lib/larkspur/bin/"
    /// Not while the system runs from its USB stick: nothing of that one stays.
    static var exists: Bool { test != nil || FileManager.default.isExecutableFile(atPath: folder + "larkspur-disk") && ProcessInfo.processInfo.environment["LARKSPUR_LIVE"] != "1" }
    /// Nil until it is known.
    private(set) var state: DiskState?
    var onChange: () -> Void = {}

    func read() { if Self.exists { ask(DiskRequest(.state)) { _ in } } }
    /// `done` gets what went wrong, or "" if the user changed their mind.
    func ask(_ request: DiskRequest, _ done: @escaping (String?) -> Void) {
        Application.shared.loop.inBackground({ () -> (DiskState?, String?) in
            let process = Process(), input = Pipe(), output = Pipe(), name = request.command == .turnOn ? "larkspur-disk-on" : "larkspur-disk"
            let words = Self.test.map { [$0, name] } ?? ["/usr/bin/pkexec", Self.folder + name]
            (process.executableURL, process.arguments) = (URL(fileURLWithPath: words[0]), Array(words.dropFirst()))
            (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
            do {
                try process.run()
                try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request))
                try input.fileHandleForWriting.close()
            } catch { return (nil, tr("This computer has no program for it.")) }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 126 { return (nil, "") }
            guard let state = try? JSONDecoder().decode(DiskState.self, from: data) else { return (nil, tr("The system did not answer.")) }
            return (state, state.trouble.map(Trouble.translated))
        }) { [self] new, trouble in
            if var new { new.trouble = nil; state = new }
            onChange()
            done(trouble)
        }
    }
}

/// What has to be asked before something about the keys changes.
final class DiskQuestions {
    private let window: Window, disk = DiskEncryption.shared
    init(_ window: Window) { self.window = window }
    private var state: DiskState { disk.state ?? DiskState() }
    private var shortest: Int { DiskKeys.shortest(usesChip: state.hasChip) }

    private func secret(_ name: String) -> TextField {
        let field = TextField(placeholder: name, isSecure: true)
        field.accessibilityLabel = name
        return field
    }
    private func problem(_ first: TextField, _ second: TextField) -> String? {
        if first.text.count < shortest {
            return state.hasChip ? tr("The password needs at least \(shortest) characters.") : tr("The password needs at least \(shortest) characters, as this computer has no security chip against guessing. A few words are good.")
        }
        return first.text == second.text ? nil : tr("The two were not the same.")
    }
    /// Asks the system, and leaves the question open if something is not right.
    private func send(_ request: DiskRequest, _ alert: Alert, _ shown: @escaping () -> Window?, _ done: @escaping () -> Void = {}) {
        alert.setReady(false)
        alert.setMessage(tr("One moment…"))
        disk.ask(request) { trouble in
            alert.setReady(true)
            if let trouble { return alert.setMessage(trouble.isEmpty ? tr("Nothing was changed.") : trouble) }
            shown()?.close()
            done()
        }
    }

    /// First the password, then the recovery key.
    func turnOn() {
        let first = secret(tr("Password")), second = secret(tr("Once more"))
        let alert = Alert(tr("Encrypt this disk?"), message: tr("Nobody can read your files without your password. It is asked for when the computer starts, and to log in."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [first, second, Note(state.hasChip
            ? tr("Type your password, or choose a new one. The computer’s security chip stops others from guessing it, so \(shortest) characters are enough.")
            : tr("Type your password, or choose a new one. This computer has no security chip against guessing, so it needs at least \(shortest) characters."))])
        var shown: Window?
        alert.button(tr("Continue"), staysOpen: true) { [self] in
            if let problem = problem(first, second) { return alert.setMessage(problem) }
            shown?.close()
            let password = first.text
            showKey(tr("Write down the recovery key."), confirm: tr("Turn On"), offersDrive: true) { key, drive, alert, shown in
                self.send(DiskRequest(.turnOn, password: password, recoveryKey: key, drive: drive), alert, shown)
            }
        }
        alert.button(tr("Cancel"), role: .cancel)
        shown = alert.show(on: window)
        shown?.focus(first)
    }
    private func showKey(_ title: String, confirm: String, offersDrive: Bool, _ go: @escaping (String, RecoveryDrive?, Alert, @escaping () -> Window?) -> Void) {
        let key = RecoveryKey.make(), parts = key.split(separator: "-").map(String.init), drives = offersDrive ? state.drives : []
        let alert = Alert(title, message: tr("It opens the disk if you forget the password, or if the computer is repaired. Keep it away from the computer. It is not shown again."))
        let text = Label(stride(from: 0, to: parts.count, by: 2).map { parts[$0] + "-" + parts[$0 + 1] }.joined(separator: "-\n"), font: Font(size: 14, weight: 500, family: "monospace"), alignment: .center, maxLines: 4)
        let noted = Checkbox(tr("I have written it down")) { alert.setReady($0) }
        var views: [View] = [Card([Inset(text, Insets(top: 12, left: 8, bottom: 12, right: 8))]), noted]
        let choice = PopUpButton([tr("No Recovery Drive")] + drives.map(\.title)) { _ in }
        choice.accessibilityLabel = tr("Recovery USB drive")
        if !drives.isEmpty { views += [choice, Note(tr("A USB drive can open the disk too, for whoever has it. Only a small file is added."))] }
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, views)
        var shown: Window?
        alert.button(confirm, staysOpen: true) { go(key, choice.selected > 0 ? drives[choice.selected - 1] : nil, alert) { shown } }
        alert.button(tr("Cancel"), role: .cancel)
        shown = alert.show(on: window)
        alert.setReady(false)
    }

    /// Whoever wants something has to know what opens the disk.
    private func askForKey(_ title: String, _ message: String, confirm: String, isDestructive: Bool = false, extra: [View] = [], _ go: @escaping (String?, Alert, @escaping () -> Window?) -> Void) {
        let field = secret(tr("Password or recovery key"))
        let alert = Alert(title, message: message)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, extra + [field])
        var shown: Window?
        alert.button(confirm, role: isDestructive ? .destructive : .normal, staysOpen: true) { [self] in
            if field.text.isEmpty, state.openedWith != "recovery-drive" { return alert.setMessage(tr("Type the password of the disk, or the recovery key.")) }
            go(field.text.isEmpty ? nil : field.text, alert) { shown }
        }
        alert.button(tr("Cancel"), role: .cancel)
        shown = alert.show(on: window)
        shown?.focus(field)
    }
    func turnOff() {
        askForKey(tr("Turn off encryption?"), tr("Anybody who has the computer or its disk can then read your files. The recovery key and the recovery drive stop working."), confirm: tr("Turn Off"), isDestructive: true) { [self] key, alert, shown in
            send(DiskRequest(.turnOff, key: key), alert, shown)
        }
    }
    func newRecoveryKey() {
        askForKey(tr("Make a new recovery key?"), tr("The one that you have stops working."), confirm: tr("Continue")) { [self] key, _, shown in
            shown()?.close()
            showKey(tr("Write down the new recovery key."), confirm: tr("Use This Key"), offersDrive: false) { new, _, alert, shown in self.send(DiskRequest(.newRecoveryKey, key: key, recoveryKey: new), alert, shown) }
        }
    }
    func makeDrive() {
        // It may have been plugged in just now.
        disk.ask(DiskRequest(.state)) { [self] _ in
            let drives = state.drives
            guard !drives.isEmpty else {
                Alert(tr("Plug in a USB drive."), message: tr("It needs a FAT or exFAT volume, as most have when they are new. What is on it stays.")).button(tr("Try Again")) { self.makeDrive() }.button(tr("Cancel"), role: .cancel).show(on: window)
                return
            }
            let choice = PopUpButton(drives.map(\.title)) { _ in }
            choice.accessibilityLabel = tr("Drive")
            askForKey(tr("Make a recovery drive?"), state.hasDrive ? tr("The computer starts without a password while it is plugged in, so keep it away from the computer. The one that you have stops working.") : tr("The computer starts without a password while it is plugged in, so keep it away from the computer."), confirm: tr("Make"), extra: [choice]) { [self] key, alert, shown in
                send(DiskRequest(.addDrive, key: key, drive: drives[choice.selected]), alert, shown)
            }
        }
    }
    func removeDrives() {
        askForKey(tr("Shut out the recovery drive?"), tr("It does not open the disk any more, wherever it is."), confirm: tr("Shut Out")) { [self] key, alert, shown in send(DiskRequest(.removeDrives, key: key), alert, shown) }
    }
    /// For logging in and for the disk.
    func askForPassword(_ done: @escaping () -> Void = {}) {
        let first = secret(tr("New password")), second = secret(tr("Once more"))
        askForKey(tr("Choose a new password."), tr("It opens the disk, too."), confirm: tr("Change"), extra: [first, second]) { [self] key, alert, shown in
            if let problem = problem(first, second) { return alert.setMessage(problem) }
            send(DiskRequest(.changePassword, key: key, password: first.text), alert, shown, done)
        }
    }
}
