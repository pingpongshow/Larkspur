import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// Turns the built-in screen to stand upright, as a tablet is held: while the
/// keyboard is folded away or taken off, or always on a tablet without one. When
/// the keyboard is back, the screen turns as it was.
final class AutoRotation {
    private let displays = Displays()
    private let store = SettingsStore<[String: Displays.Choice]>("displays", initial: [:])
    private var observation: Observation?
    private var isTablet = false, hasKeyboard = true
    /// The built-in screen's rotation before it turned by itself.
    private var before: Int?
    /// The sensor changes its mind while the computer is being turned.
    private var settle: EventLoop.Timer?

    func start(_ server: WindowServer) {
        let tablet = server.onTabletMode
        server.onTabletMode = { [unowned self] on, keyboard in
            tablet(on, keyboard)
            (isTablet, hasKeyboard) = (on, keyboard)
            update()
        }
        displays.onChange = { [unowned self] in update() }
        displays.connect()
        observation = MotionSensor.shared.observe { [unowned self] in updateSoon() }
        RotationSettings.store.onChange = { [unowned self] in update() }
    }

    private var isWanted: Bool {
        RotationSettings.store.settings.automatic != false && MotionSensor.shared.exists && (isTablet || !hasKeyboard)
    }

    private func updateSoon() {
        settle?.cancel()
        settle = Application.shared.loop.schedule(after: 0.4) { [unowned self] in settle = nil; update() }
    }

    private func update() {
        // The built-in one, or the only one there is.
        let all = displays.all
        guard let screen = all.first(where: \.isInternal) ?? (all.count == 1 ? all.first : nil), screen.mirrors.isEmpty else { return }
        if isWanted {
            guard let way = MotionSensor.shared.way else { return }
            if before == nil { before = screen.rotation }
            turn(screen, to: way.rotation)
        } else if let old = before {
            before = nil
            turn(screen, to: old)
        }
    }

    private func turn(_ screen: Displays.Display, to degrees: Int) {
        guard screen.rotation != degrees else { return }
        var choice = store.settings[screen.identity] ?? .init()
        choice.rotation = degrees == 0 ? nil : degrees
        displays.set([screen.identity: choice], trial: false)
    }
}
