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
            if let trouble = state.trouble { return tell(tr("Larkspur can’t be looked at."), trouble) }
            if !state.isThere { return tell(tr("There is no Larkspur on this computer."), tr("None of its disks has one. If a disk is missing, it may be damaged or unplugged.")) }
            go(state)
        }
    }
    private func field(_ name: String) -> TextField {
        let field = TextField(placeholder: name, isSecure: true)
        field.accessibilityLabel = name
        return field
    }
    private func unlock() {
        let key = field(tr("Recovery key or password")), alert = Alert(tr("The disk is encrypted."), message: tr("Type the recovery key that was written down when encryption was turned on. The password of the disk works too."))
        alert.extra = key
        var shown: Window?
        alert.button(tr("Open"), staysOpen: true) { [self] in
            guard !key.text.isEmpty else { return alert.setMessage(tr("Type the recovery key or the password of the disk.")) }
            alert.setReady(false)
            alert.setMessage(tr("One moment…"))
            let typed = key.text
            Helper.repair(RepairRequest(.state, key: typed)) { [self] state in
                alert.setReady(true)
                if let trouble = state.trouble { return alert.setMessage(trouble) }
                shown?.close()
                choose(state, key: typed)
            }
        }
        alert.button(tr("Cancel"), role: .cancel) { [self] in over() }
        shown = alert.show()
        shown?.focus(key)
    }
    private func choose(_ state: RepairState, key: String?) {
        guard !state.users.isEmpty else { return tell(tr("Nobody has an account there."), tr("This Larkspur has no users whose password could be changed.")) }
        let first = field(tr("New password")), second = field(tr("Once more")), who = PopUpButton(state.users.map(\.fullName)) { _ in }
        who.accessibilityLabel = tr("User")
        if let owner = state.users.firstIndex(where: { $0.name == state.owner }) { who.selected = owner }
        let alert = Alert(tr("Choose a new password."), message: state.users.count == 1 ? tr("For \(state.users[0].fullName).") : tr("Whose password should be changed?"))
        var views: [View] = state.users.count > 1 ? [who] : []
        views += [first, second, Note(tr("Passwords that apps have saved can only be read with the old one, so apps may ask for theirs again."))]
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, views)
        var shown: Window?
        alert.button(tr("Change"), staysOpen: true) { [self] in
            let user = state.users[who.selected]
            if first.text.isEmpty { return alert.setMessage(tr("Type a new password.")) }
            let shortest = DiskKeys.shortest(usesChip: Helper.hasChip)
            if user.name == state.owner, first.text.count < shortest { return alert.setMessage(tr("This password also opens the disk, so it needs at least \(shortest) characters.")) }
            if first.text != second.text { return alert.setMessage(tr("The two were not the same.")) }
            alert.setReady(false)
            alert.setMessage(tr("One moment…"))
            Helper.repair(RepairRequest(.setPassword, key: key, user: user.name, password: first.text)) { [self] state in
                alert.setReady(true)
                if let trouble = state.trouble { return alert.setMessage(trouble) }
                shown?.close()
                restart(tr("The password was changed."), tr("Restart the computer, and log in with the new one."))
            }
        }
        alert.button(tr("Cancel"), role: .cancel) { [self] in over() }
        shown = alert.show()
        shown?.focus(first)
    }

    // MARK: Versions

    func version(_ over: @escaping () -> Void) {
        self.over = over
        find { [self] state in
            guard state.versions.count > 1 else { return tell(tr("There is only one version on this computer."), tr("Larkspur \(state.versions.first ?? "") is the only one that can be started. To put it there anew, start from the USB stick. The one before is there again after the next update.")) }
            let choice = PopUpButton(state.versions.enumerated().map { $0 == 0 ? tr("Larkspur \($1) (newest)") : tr("Larkspur \($1)") }) { _ in }
            choice.accessibilityLabel = tr("Version")
            choice.selected = state.versions.firstIndex { $0 != state.current } ?? 0
            let alert = Alert(tr("Which version should start?"), message: tr("Larkspur \(state.current) starts now. Your files stay as they are."))
            alert.extra = choice
            var shown: Window?
            alert.button(tr("Use This One"), staysOpen: true) { [self] in
                let version = state.versions[choice.selected]
                alert.setReady(false)
                Helper.repair(RepairRequest(.startOther, version: version)) { [self] state in
                    alert.setReady(true)
                    if let trouble = state.trouble { return alert.setMessage(trouble) }
                    shown?.close()
                    restart(tr("Larkspur \(version) starts from now on."), tr("Until the next update is installed."))
                }
            }
            alert.button(tr("Cancel"), role: .cancel) { [self] in over() }
            shown = alert.show()
        }
    }

    // MARK: The end

    private func tell(_ title: String, _ message: String) {
        Alert(title, message: message, style: .warning).button(tr("OK")) { [self] in over() }.show()
    }
    private func restart(_ title: String, _ message: String) {
        Alert(title, message: message).button(tr("Restart")) { Machine.restart() }.button(tr("Not Now"), role: .cancel) { [self] in over() }.show()
    }
}
