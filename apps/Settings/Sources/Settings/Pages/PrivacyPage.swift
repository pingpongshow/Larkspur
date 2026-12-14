import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PrivacyPage: Page {
    private let disk = DiskEncryption.shared
    private var card: Card!, note: Note!, keys: Card!, keysTitle: Heading!, keysNote: Note!, told: Card!
    private lazy var questions = DiskQuestions(owner.window)

    override func build() {
        // Only after somebody needed the recovery key.
        told = Card([Row("Choose a new password", note: "The disk was opened with the recovery key. If you forgot the password, or the computer was repaired, choose one now.", Button("Choose…") { [unowned self] in questions.askForPassword() })])
        add(told, Heading("Disk Encryption"))
        card = Card([])
        note = Note("")
        keysTitle = Heading("If You Forget the Password")
        keys = Card([])
        keysNote = Note("")
        add(card, note, keysTitle, keys, keysNote)
        disk.read()
    }
    override func refresh() {
        guard let state = disk.state else { return [told, card, note, keysTitle, keys, keysNote].forEach { ($0 as View).isHidden = true } }
        let isOn = state.isEncrypted
        told.isHidden = !(isOn && state.openedWith.hasPrefix("recovery"))
        (card.isHidden, note.isHidden) = (false, false)
        for view in [keysTitle, keys, keysNote] as [View] { view.isHidden = !isOn }
        let button = Button(isOn ? "Turn Off…" : "Turn On…") { [unowned self] in if isOn { questions.turnOff() } else { questions.turnOn() } }
        button.isEnabled = state.canBeEncrypted
        card.show([Row("Encryption", note: !state.canBeEncrypted ? "The disk of this system can’t be encrypted here." : isOn ? "On. Your password opens the disk when the computer starts." : "Off", button)])
        note.text = !isOn ? "Keeps your files unreadable for somebody who takes the computer or its disk. It can be turned on and off at any time, and takes a moment."
            : state.usesChip ? "The computer’s security chip stops others from guessing the password." : "This computer has no security chip against guessing, so the password has at least twelve characters."
        let new = Button("New Key…") { [unowned self] in questions.newRecoveryKey() }, make = Button(state.hasDrive ? "Replace…" : "Make…") { [unowned self] in questions.makeDrive() }
        make.accessibilityLabel = state.hasDrive ? "Replace Recovery Drive" : "Make Recovery Drive"
        let remove = Button("Shut Out…") { [unowned self] in questions.removeDrives() }
        keys.show([Row("Recovery key", note: "You wrote it down when encryption was turned on.", new),
                   Row("Recovery USB drive", note: state.hasDrive ? "One opens the disk." : "None", Stack(.horizontal, spacing: 8, state.hasDrive ? [remove, make] : [make]))])
        keysNote.text = "Whoever has the key or the drive can open the disk, so keep them away from the computer. If one is lost, replace it here."
        setNeedsLayout()
    }
}
