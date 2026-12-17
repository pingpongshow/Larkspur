import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class LockPage: Page {
    private let store = LockSettings.store
    private static let waits = [1.0, 2, 3, 5, 10, 15, 20, 30, 60, 120, 0], delays = [0.0, 5, 60, 300, 900, 3600, -1]
    private lazy var plugged = Choice(Self.waits, Self.minutes) { [unowned self] v in store.change { $0.displayOff = v } }
    private lazy var battery = Choice(Self.waits, Self.minutes) { [unowned self] v in store.change { $0.displayOffOnBattery = v } }
    private lazy var sleep = Choice(Self.waits, Self.minutes) { [unowned self] v in store.change { $0.sleep = v } }
    private lazy var sleepOnBattery = Choice(Self.waits, Self.minutes) { [unowned self] v in store.change { $0.sleepOnBattery = v } }
    private lazy var ask = Choice(Self.delays, Self.delay) { [unowned self] v in store.change { $0.askAfter = v } }

    override func build() {
        let hasBattery = Battery.shared.exists
        add(nil, (hasBattery ? [Row(tr("Turn displays off on battery"), battery.button)] : [])
            + [Row(hasBattery ? tr("Turn displays off on power adapter") : tr("Turn displays off when not in use"), plugged.button)],
            note: tr("Displays stay on while a film plays or an app asks for it."))
        add(nil, (hasBattery ? [Row(tr("Sleep on battery"), sleepOnBattery.button)] : []) + [Row(hasBattery ? tr("Sleep on power adapter") : tr("Sleep when not in use"), sleep.button)],
            note: tr("The computer sleeps only once its displays are off. It stays awake while something plays, records or works, or while the screen is shared."))
        add(nil, [Row(tr("Require password after displays turn off"), ask.button)],
            note: tr("The computer always asks after it was asleep, unless this is set to Never. “Lock Screen” in the system menu asks at once."))
        if LoginWindow.canChange {
            add(nil, [Row(tr("Show message when locked"), showsMessage, setMessage)], note: tr("A few words on the lock screen and the login window, such as whom to call if the computer is found."))
            add(tr("When Switching User"), [Row(tr("Login window shows"), shows), Row(tr("Show the Sleep, Restart and Shut Down buttons"), powers)])
        }
        if Users.shared.exists { add(nil, [LinkRow(tr("Change your password or picture")) { [unowned self] in owner.go(to: .users) }]) }
    }

    // MARK: For everybody, as on the Mac. Changing it asks for an administrator's password.

    private var look = LoginWindow.current
    private lazy var showsMessage = Switch(isOn: !look.message.isEmpty) { [unowned self] on in if on { askForMessage() } else { change { $0.message = "" } } }
    private lazy var setMessage = Button(tr("Set…")) { [unowned self] in askForMessage() }
    private lazy var shows = PopUpButton([tr("List of users"), tr("Name and password")], selected: look.listsUsers ? 0 : 1) { [unowned self] i in change { $0.listsUsers = i == 0 } }
    private lazy var powers = Switch(isOn: look.showsPowerButtons) { [unowned self] on in change { $0.showsPowerButtons = on } }
    private func change(_ edit: (inout LoginWindow) -> Void) {
        var new = look
        edit(&new)
        new.save { [weak self] problem in
            guard let self else { return }
            if problem == nil { look = LoginWindow.current }
            report(tr("This cannot be changed."), problem)
            refresh()
        }
    }
    private func askForMessage() {
        let field = TextField(look.message, placeholder: tr("Message"))
        field.accessibilityLabel = tr("Message")
        let alert = Alert(tr("Show a message on the lock screen and the login window"), message: tr("At most \(LoginWindow.longestMessage) characters."))
        alert.extra = field
        alert.button(tr("OK")) { [unowned self] in change { $0.message = field.text } }
        alert.button(tr("Cancel"), role: .cancel) { [unowned self] in refresh() }
        field.onChange = { [weak alert] in alert?.setReady(!$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.count <= LoginWindow.longestMessage) }
        alert.show(on: owner.window).focus(field)
        alert.setReady(!look.message.isEmpty)
    }
    override func refresh() {
        let now = store.settings
        plugged.show(now.displayOff)
        battery.show(now.displayOffOnBattery)
        sleep.show(now.sleep)
        sleepOnBattery.show(now.sleepOnBattery)
        ask.show(now.askAfter)
        if LoginWindow.canChange {
            showsMessage.isOn = !look.message.isEmpty
            setMessage.isEnabled = !look.message.isEmpty
            shows.selected = look.listsUsers ? 0 : 1
            powers.isOn = look.showsPowerButtons
        }
    }

    static func minutes(_ value: Double) -> String {
        value <= 0 ? tr("Never") : value >= 60 && value.truncatingRemainder(dividingBy: 60) == 0
            ? tr("After \(Int(value / 60)) hours", one: "After 1 hour", count: Int(value / 60))
            : tr("After \(number(value)) minutes", one: "After 1 minute", count: Int(value))
    }
    static func delay(_ value: Double) -> String {
        value < 0 ? tr("Never") : value == 0 ? tr("Immediately") : value < 60 ? tr("After \(number(value)) seconds", one: "After 1 second", count: Int(value)) : minutes(value / 60)
    }
    private static func number(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value) }

    /// A few lengths of time, and the one from the file if it is another.
    private final class Choice {
        private let usual: [Double], title: (Double) -> String
        private var values: [Double]
        private(set) var button: PopUpButton!
        init(_ values: [Double], _ title: @escaping (Double) -> String, _ change: @escaping (Double) -> Void) {
            (usual, self.values, self.title) = (values, values, title)
            button = PopUpButton(values.map(title)) { [unowned self] i in if self.values.indices.contains(i) { change(self.values[i]) } }
        }
        func show(_ value: Double) {
            values = usual.contains(value) ? usual : usual + [value]
            let titles = values.map(title)
            if button.choices != titles { button.choices = titles }
            button.selected = values.firstIndex(of: value) ?? 0
        }
    }
}
