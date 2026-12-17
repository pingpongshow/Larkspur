import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Asks for the password on every screen there is.
final class LockScreen {
    private let connection: Connection, gate: Gate
    private var covers: [(cover: ScreenCover, view: LockView)] = []
    private var people: [Person], person: Person
    private var turn = 0, isChecking = false, isDone = false
    /// What everybody sees, set in Settings › Lock Screen.
    private var look = LoginWindow.current
    private var clock: EventLoop.Timer?, watch: Observation?
    private static let logind = ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager")
    private var app: Application { .shared }

    init(_ connection: Connection) {
        self.connection = connection
        let environment = ProcessInfo.processInfo.environment
        if connection.isLogin {
            let command = environment["LARKSPUR_SESSION_COMMAND"] ?? "/usr/lib/larkspur/bin/larkspur-session"
            gate = LoginGate(socket: environment["GREETD_SOCK"] ?? "", command: [command])
            (people, person) = ([], .other)
        } else {
            gate = SessionGate()
            (people, person) = ([.me], .me)
        }
        connection.onAsk = { [unowned self] in ask() }
        connection.onChange = { [unowned self] in update(); tick() }
        connection.onFinish = { exit(0) }
        app.onScreensChange = { [unowned self] in open() }
        app.onModifiersChange = { [unowned self] in update() }
        watch = Users.shared.observe { [unowned self] in usersChanged() }
        open()
        tick()
    }

    // MARK: What is there

    private func open() {
        for (cover, _) in covers where !app.screens.contains(where: { $0 === cover.screen }) { cover.close() }
        covers.removeAll { $0.cover.isClosed }
        for screen in app.screens where !covers.contains(where: { $0.cover.screen === screen }) {
            let view = LockView(person, isLogin: connection.isLogin, powers: connection.isLogin && look.showsPowerButtons ? powers() : [])
            view.message = look.message
            guard let cover = ScreenCover(connection.isLogin ? tr("Login") : tr("Lock Screen"), on: screen, content: view) else { continue }
            view.cover = cover
            view.onSubmit = { [unowned self] in check($0, $1) }
            view.onChoose = { [unowned self] in choose($0) }
            view.onLayout = { [unowned self] in connection.nextLayout() }
            cover.onKeyChange = { [unowned self, unowned cover] in if $0 { moveKeyboard(to: cover) } }
            cover.setTakesKeyboard(true)
            covers.append((cover, view))
            cover.show()
        }
        // The window server says which one has the keyboard. Until then, guess.
        if let one = covers.first(where: { $0.cover.isKey }) ?? covers.first { moveKeyboard(to: one.cover) }
        show()
    }
    private func moveKeyboard(to cover: ScreenCover) { covers.forEach { $0.view.setHasKeyboard($0.cover === cover) } }

    private func powers() -> [RoundButton] {
        [RoundButton(tr("Sleep"), .moon) { [unowned self] in power("Suspend") },
         RoundButton(tr("Restart"), .restart) { [unowned self] in power("Reboot") },
         RoundButton(tr("Shut Down"), .power) { [unowned self] in power("PowerOff") }]
    }
    private func power(_ what: String) {
        let (name, path, interface) = Self.logind
        Bus.system.call(name, path, interface, what, [.bool(false)], timeout: 60) { [weak self] in
            if case .failure(let error) = $0 { self?.covers.forEach { $0.view.say(error.message) } }
        }
    }

    private func show() {
        let others = connection.isLogin ? (people + [.other]).filter { $0.login != person.login } : []
        for (_, view) in covers {
            // With nobody to choose from there is only the name to type.
            view.show(person, others: people.isEmpty ? [] : others)
            view.setBusy(isChecking)
        }
        update()
    }
    private func update() {
        for (_, view) in covers { view.update(layout: connection.layout, isCapsLocked: app.isCapsLocked) }
    }
    private func usersChanged() {
        if connection.isLogin {
            let isFirst = people.isEmpty
            // Without the list, a name is typed as well.
            people = look.listsUsers ? Person.all(Users.shared.all, last: LastLogin.name) : []
            if people.isEmpty { person = .other }
            // Do not take away what somebody is typing.
            if !isChecking, let next = people.first(where: { $0.login == person.login }) ?? (isFirst || !person.isOther ? people.first : nil) { person = next }
        } else if let me = Users.shared.all.first(where: \.isMe) { person = Person(me) }
        show()
    }
    private func choose(_ new: Person) {
        guard !isChecking else { return }
        person = new
        covers.forEach { $0.view.clear() }
        show()
    }

    // MARK: Time

    private func tick() {
        clock?.cancel()
        clock = nil
        covers.forEach { $0.view.tick() }
        guard connection.isAwake else { return }
        let left = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        clock = app.loop.schedule(after: left + 0.02) { [unowned self] in tick() }
    }

    // MARK: The password

    /// At the start, and when the screen is locked again before this is gone.
    private func ask() {
        turn += 1
        let new = LoginWindow.current
        if new != look {
            look = new
            covers.forEach { $0.cover.close() }
            covers.removeAll()
            if connection.isLogin { usersChanged() }
            open()
        }
        (isChecking, isDone) = (false, false)
        covers.forEach { $0.view.clear() }
        show()
    }

    private func check(_ login: String, _ password: String) {
        guard !isChecking, !isDone else { return }
        isChecking = true
        covers.forEach { $0.view.say(""); $0.view.setBusy(true) }
        let (gate, now) = (gate, turn)
        app.loop.inBackground({ gate.check(login, password) }) { [unowned self] answer in
            // Locked once more meanwhile: that asks for a new answer.
            guard now == turn else { return }
            isChecking = false
            switch answer {
            case .right:
                isDone = true
                if connection.isLogin { LastLogin.name = login }
                connection.unlock()
            case .wrong(let remark): refuse(remark ?? (connection.isLogin && person.isOther ? tr("The name or the password is wrong.") : tr("The password is wrong.")))
            case .impossible(let reason): refuse(reason)
            }
        }
    }
    private func refuse(_ text: String) {
        for (_, view) in covers {
            view.setBusy(false)
            view.refuse(text)
        }
    }
}
