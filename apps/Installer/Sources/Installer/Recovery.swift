import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit

/// What can be done for a Larkspur on a disk that nobody gets into any more.
/// Each ends with `over`, which brings the choices back.
final class Recovery {
    static let shared = Recovery()
    static var isOn: Bool { ProcessInfo.processInfo.environment["LARKSPUR_RECOVERY"] == "1" }
    private var over: () -> Void = {}

    // MARK: Passwords

    func password(_ over: @escaping () -> Void) {
        self.over = over
        find { [self] state in if state.isEncrypted { unlock() } else { choose(state, key: nil) } }
    }
    private func find(_ go: @escaping (RepairState) -> Void) {
        Helper.repair(RepairRequest(.state)) { [self] state in
            if let trouble = state.trouble { return tell("Larkspur can’t be looked at.", trouble) }
            if !state.isThere { return tell("There is no Larkspur on this computer.", "None of its disks has one. If a disk is missing, it may be damaged or unplugged.") }
            go(state)
        }
    }
    private func field(_ name: String) -> TextField {
        let field = TextField(placeholder: name, isSecure: true)
        field.accessibilityLabel = name
        return field
    }
    private func unlock() {
        let key = field("Recovery key or password"), alert = Alert("The disk is encrypted.", message: "Type the recovery key that was written down when encryption was turned on. The password of the disk works too.")
        alert.extra = key
        var shown: Window?
        alert.button("Open", staysOpen: true) { [self] in
            guard !key.text.isEmpty else { return alert.setMessage("Type the recovery key or the password of the disk.") }
            alert.setReady(false)
            alert.setMessage("One moment…")
            let typed = key.text
            Helper.repair(RepairRequest(.state, key: typed)) { [self] state in
                alert.setReady(true)
                if let trouble = state.trouble { return alert.setMessage(trouble) }
                shown?.close()
                choose(state, key: typed)
            }
        }
        alert.button("Cancel", role: .cancel) { [self] in over() }
        shown = alert.show()
        shown?.focus(key)
    }
    private func choose(_ state: RepairState, key: String?) {
        guard !state.users.isEmpty else { return tell("Nobody has an account there.", "This Larkspur has no users whose password could be changed.") }
        let first = field("New password"), second = field("Once more"), who = PopUpButton(state.users.map(\.fullName)) { _ in }
        who.accessibilityLabel = "User"
        if let owner = state.users.firstIndex(where: { $0.name == state.owner }) { who.selected = owner }
        let alert = Alert("Choose a new password.", message: state.users.count == 1 ? "For \(state.users[0].fullName)." : "Whose password should be changed?")
        var views: [View] = state.users.count > 1 ? [who] : []
        views += [first, second, Note("Passwords that apps have saved can only be read with the old one, so apps may ask for theirs again.")]
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, views)
        var shown: Window?
        alert.button("Change", staysOpen: true) { [self] in
            let user = state.users[who.selected]
            if first.text.isEmpty { return alert.setMessage("Type a new password.") }
            let shortest = DiskKeys.shortest(usesChip: Helper.hasChip)
            if user.name == state.owner, first.text.count < shortest { return alert.setMessage("This password also opens the disk, so it needs at least \(shortest) characters.") }
            if first.text != second.text { return alert.setMessage("The two were not the same.") }
            alert.setReady(false)
            alert.setMessage("One moment…")
            Helper.repair(RepairRequest(.setPassword, key: key, user: user.name, password: first.text)) { [self] state in
                alert.setReady(true)
                if let trouble = state.trouble { return alert.setMessage(trouble) }
                shown?.close()
                restart("The password was changed.", "Restart the computer, and log in with the new one.")
            }
        }
        alert.button("Cancel", role: .cancel) { [self] in over() }
        shown = alert.show()
        shown?.focus(first)
    }

    // MARK: Versions

    func version(_ over: @escaping () -> Void) {
        self.over = over
        find { [self] state in
            guard state.versions.count > 1 else { return tell("There is only one version on this computer.", "Larkspur \(state.versions.first ?? "") is the only one that can be started. To put it there anew, start from the USB stick. The one before is there again after the next update.") }
            let choice = PopUpButton(state.versions.enumerated().map { "Larkspur \($1)" + ($0 == 0 ? " (newest)" : "") }) { _ in }
            choice.accessibilityLabel = "Version"
            choice.selected = state.versions.firstIndex { $0 != state.current } ?? 0
            let alert = Alert("Which version should start?", message: "Larkspur \(state.current) starts now. Your files stay as they are.")
            alert.extra = choice
            var shown: Window?
            alert.button("Use This One", staysOpen: true) { [self] in
                let version = state.versions[choice.selected]
                alert.setReady(false)
                Helper.repair(RepairRequest(.startOther, version: version)) { [self] state in
                    alert.setReady(true)
                    if let trouble = state.trouble { return alert.setMessage(trouble) }
                    shown?.close()
                    restart("Larkspur \(version) starts from now on.", "Until the next update is installed.")
                }
            }
            alert.button("Cancel", role: .cancel) { [self] in over() }
            shown = alert.show()
        }
    }

    // MARK: The end

    private func tell(_ title: String, _ message: String) {
        Alert(title, message: message, style: .warning).button("OK") { [self] in over() }.show()
    }
    private func restart(_ title: String, _ message: String) {
        Alert(title, message: message).button("Restart") { Machine.restart() }.button("Not Now", role: .cancel) { [self] in over() }.show()
    }
}
