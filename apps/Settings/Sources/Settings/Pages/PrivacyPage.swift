import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PrivacyPage: Page {
    private let disk = DiskEncryption.shared
    private var card: Card!, note: Note!, keys: Card!, keysTitle: Heading!, keysNote: Note!, told: Card!
    private var diskTitle: Heading!
    private let permissions = Permissions()
    private var devices: [(device: Permissions.Device, card: Card)] = []
    private var controlCard: Card!
    private lazy var questions = DiskQuestions(owner.window)

    override func build() {
        // Only after somebody needed the recovery key.
        told = Card([Row(tr("Choose a new password"), note: tr("The disk was opened with the recovery key. If you forgot the password, or the computer was repaired, choose one now."), Button(tr("Choose…")) { [unowned self] in questions.askForPassword() })])
        for device in Permissions.Device.allCases {
            let card = add(device.title, [Row(device.none)])
            devices.append((device, card))
        }
        controlCard = add(tr("Remote Control"), [Row(tr("No app may control this computer without asking"))])
        add(Note(tr("Websites and apps in containers ask first, and can be stopped here at any time. Other apps, like those of Larkspur, reach the camera and the microphone without asking. To show your screen or control the computer, every app has to ask, and you choose what it sees. Apps for remote control, like RustDesk, may be allowed to come back without asking; they are listed under Remote Control. The menu bar tells when the microphone is used or the screen is shown.")))
        permissions.onChange = { [weak self] in self?.showPermissions() }
        permissions.read()
        diskTitle = Heading(tr("Disk Encryption"))
        add(told, diskTitle)
        card = Card([])
        note = Note("")
        keysTitle = Heading(tr("If You Forget the Password"))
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
                button.accessibilityLabel = device == .camera ? tr("\(name) may use the camera") : tr("\(name) may use the microphone")
                return Row(name, icon: AppMark(app.id, name: name), button)
            })
        }
        controlCard.show(permissions.controllers.isEmpty ? [Row(tr("No app may control this computer without asking"))] : permissions.controllers.map { app in
            let button = Button(tr("Remove")) { [unowned self] in permissions.forgetController(app.id) }
            button.accessibilityLabel = tr("\(app.name) may no longer control this computer without asking")
            return Row(app.name, note: tr("May see and control this computer without asking"), icon: AppMark(app.id, name: app.name), button)
        })
        setNeedsLayout()
    }
    override func refresh() {
        guard let state = disk.state else { return [told, diskTitle, card, note, keysTitle, keys, keysNote].forEach { ($0 as View).isHidden = true } }
        let isOn = state.isEncrypted
        told.isHidden = !(isOn && state.openedWith.hasPrefix("recovery"))
        for view in [diskTitle, card, note] as [View] { view.isHidden = false }
        for view in [keysTitle, keys, keysNote] as [View] { view.isHidden = !isOn }
        let button = Button(isOn ? tr("Turn Off…") : tr("Turn On…")) { [unowned self] in if isOn { questions.turnOff() } else { questions.turnOn() } }
        button.isEnabled = state.canBeEncrypted
        card.show([Row(tr("Encryption"), note: !state.canBeEncrypted ? tr("The disk of this system can’t be encrypted here.") : isOn ? tr("On. Your password opens the disk when the computer starts.") : tr("Off"), button)])
        note.text = !isOn ? tr("Keeps your files unreadable for somebody who takes the computer or its disk. It can be turned on and off at any time, and takes a moment.")
            : state.usesChip ? tr("The computer’s security chip stops others from guessing the password.") : tr("This computer has no security chip against guessing, so the password has at least twelve characters.")
        let new = Button(tr("New Key…")) { [unowned self] in questions.newRecoveryKey() }, make = Button(state.hasDrive ? tr("Replace…") : tr("Make…")) { [unowned self] in questions.makeDrive() }
        make.accessibilityLabel = state.hasDrive ? tr("Replace Recovery Drive") : tr("Make Recovery Drive")
        let remove = Button(tr("Shut Out…")) { [unowned self] in questions.removeDrives() }
        keys.show([Row(tr("Recovery key"), note: tr("You wrote it down when encryption was turned on."), new),
                   Row(tr("Recovery USB drive"), note: state.hasDrive ? tr("One opens the disk.") : tr("None"), Stack(.horizontal, spacing: 8, state.hasDrive ? [remove, make] : [make]))])
        keysNote.text = tr("Whoever has the key or the drive can open the disk, so keep them away from the computer. If one is lost, replace it here.")
        setNeedsLayout()
    }
}

/// What the desktop portal remembers of the answers people gave.
final class Permissions {
    enum Device: String, CaseIterable {
        case camera, microphone
        var title: String { self == .camera ? tr("Camera") : tr("Microphone") }
        var none: String { self == .camera ? tr("No app has asked for the camera yet") : tr("No app has asked for the microphone yet") }
    }
    struct App { var id: String, name: String, isAllowed: Bool }
    private(set) var apps: [Device: [App]] = [:]
    /// Apps let see and control the computer without asking again, such as RustDesk.
    private(set) var controllers: [App] = []
    /// Where the shell keeps them.
    private static let controlTable = "larkspur", controlID = "remote-control"
    var onChange: () -> Void = {}
    private static let name = "org.freedesktop.impl.portal.PermissionStore", path = "/org/freedesktop/impl/portal/PermissionStore"
    private var changes: Bus.Subscription?

    func read() {
        if changes == nil {
            changes = Bus.session.subscribe(Self.name, Self.path, Self.name, "Changed") { [weak self] signal in
                if signal.arguments.first?.string == "devices" || signal.arguments.first?.string == Self.controlTable { self?.read() }
            }
        }
        readControllers()
        for device in Device.allCases {
            Bus.session.call(Self.name, Self.path, Self.name, "Lookup", [.string("devices"), .string(device.rawValue)]) { [weak self] result in
                guard let self else { return }
                // It knows nothing of a device until somebody asks for it.
                var all: [App] = []
                if case .success(let a) = result, let list = a.first {
                    // An empty name stands for all that are not in a container. There is no telling them apart.
                    all = list.dictionary.map { App(id: $0, name: $0.isEmpty ? tr("Other apps") : DesktopEntry.find($0)?.name ?? $0, isAllowed: $1.items.first?.string == "yes") }
                }
                apps[device] = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                onChange()
            }
        }
    }
    private func readControllers() {
        Bus.session.call(Self.name, Self.path, Self.name, "Lookup", [.string(Self.controlTable), .string(Self.controlID)]) { [weak self] result in
            guard let self else { return }
            var all: [App] = []
            if case .success(let a) = result, let list = a.first {
                all = list.dictionary.filter { !$0.key.isEmpty && $0.value.items.first?.string == "yes" }.map { App(id: $0.key, name: DesktopEntry.find($0.key)?.name ?? $0.key, isAllowed: true) }
            }
            controllers = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            onChange()
        }
    }
    func forgetController(_ app: String) {
        Bus.session.call(Self.name, Self.path, Self.name, "DeletePermission", [.string(Self.controlTable), .string(Self.controlID), .string(app)]) { [weak self] _ in self?.readControllers() }
    }
    func set(_ device: Device, _ app: String, _ isAllowed: Bool) {
        Bus.session.call(Self.name, Self.path, Self.name, "SetPermission", [.string("devices"), .bool(true), .string(device.rawValue), .string(app), .array("s", [.string(isAllowed ? "yes" : "no")])]) { [weak self] result in
            // The switch shows what is so, not what was wished.
            if case .failure = result { self?.read() }
        }
    }
}
