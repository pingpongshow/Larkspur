import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PrivacyPage: Page {
    private let disk = DiskEncryption.shared
    private var card: Card!, note: Note!, keys: Card!, keysTitle: Heading!, keysNote: Note!, told: Card!
    private var diskTitle: Heading!
    private let permissions = Permissions()
    private var devices: [(device: Permissions.Device, card: Card)] = []
    private lazy var questions = DiskQuestions(owner.window)

    override func build() {
        // Only after somebody needed the recovery key.
        told = Card([Row("Choose a new password", note: "The disk was opened with the recovery key. If you forgot the password, or the computer was repaired, choose one now.", Button("Choose…") { [unowned self] in questions.askForPassword() })])
        for device in Permissions.Device.allCases {
            let card = add(device.title, [Row(device.none)])
            devices.append((device, card))
        }
        add(Note("Websites and apps in containers ask first, and can be stopped here at any time. Other apps, like those of Larkspur, reach them without asking. To show your screen, every app has to ask each time, and you choose what it sees. The menu bar tells when the microphone is used or the screen is shown."))
        permissions.onChange = { [weak self] in self?.showPermissions() }
        permissions.read()
        diskTitle = Heading("Disk Encryption")
        add(told, diskTitle)
        card = Card([])
        note = Note("")
        keysTitle = Heading("If You Forget the Password")
        keys = Card([])
        keysNote = Note("")
        add(card, note, keysTitle, keys, keysNote)
        disk.read()
    }
    private func showPermissions() {
        for (device, card) in devices {
            let apps = permissions.apps[device] ?? []
            card.show(apps.isEmpty ? [Row(device.none)] : apps.map { app in
                let name = app.name
                let button = Switch { [unowned self] on in permissions.set(device, app.id, on) }
                button.isOn = app.isAllowed
                button.accessibilityLabel = "\(name) may use the \(device.rawValue)"
                return Row(name, icon: AppMark(app.id, name: name), button)
            })
        }
        setNeedsLayout()
    }
    override func refresh() {
        guard let state = disk.state else { return [told, diskTitle, card, note, keysTitle, keys, keysNote].forEach { ($0 as View).isHidden = true } }
        let isOn = state.isEncrypted
        told.isHidden = !(isOn && state.openedWith.hasPrefix("recovery"))
        for view in [diskTitle, card, note] as [View] { view.isHidden = false }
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

/// What the desktop portal remembers of the answers people gave.
final class Permissions {
    enum Device: String, CaseIterable {
        case camera, microphone
        var title: String { self == .camera ? "Camera" : "Microphone" }
        var none: String { "No app has asked for the \(rawValue) yet" }
    }
    struct App { var id: String, name: String, isAllowed: Bool }
    private(set) var apps: [Device: [App]] = [:]
    var onChange: () -> Void = {}
    private static let name = "org.freedesktop.impl.portal.PermissionStore", path = "/org/freedesktop/impl/portal/PermissionStore"
    private var changes: Bus.Subscription?

    func read() {
        if changes == nil {
            changes = Bus.session.subscribe(Self.name, Self.path, Self.name, "Changed") { [weak self] signal in
                if signal.arguments.first?.string == "devices" { self?.read() }
            }
        }
        for device in Device.allCases {
            Bus.session.call(Self.name, Self.path, Self.name, "Lookup", [.string("devices"), .string(device.rawValue)]) { [weak self] result in
                guard let self else { return }
                // It knows nothing of a device until somebody asks for it.
                var all: [App] = []
                if case .success(let a) = result, let list = a.first {
                    // An empty name stands for all that are not in a container. There is no telling them apart.
                    all = list.dictionary.map { App(id: $0, name: $0.isEmpty ? "Other apps" : DesktopEntry.find($0)?.name ?? $0, isAllowed: $1.items.first?.string == "yes") }
                }
                apps[device] = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                onChange()
            }
        }
    }
    func set(_ device: Device, _ app: String, _ isAllowed: Bool) {
        Bus.session.call(Self.name, Self.path, Self.name, "SetPermission", [.string("devices"), .bool(true), .string(device.rawValue), .string(app), .array("s", [.string(isAllowed ? "yes" : "no")])]) { [weak self] result in
            // The switch shows what is so, not what was wished.
            if case .failure = result { self?.read() }
        }
    }
}
