import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Waits for alarms and timers, and rings. It goes on without a window.
final class Ringer {
    static let shared = Ringer()
    static let id = "org.larkspur.Clock"
    private static let notices = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
    /// Nobody is there: it stops after a quarter of an hour. What was due longer ago than `late` does not ring.
    private static let patience = 15 * 60.0, late = 10 * 60.0

    private struct Ringing { var notice: Int?, alarm: String?, timer: Countdown?, sound: String, began = EventLoop.now, isDone = false }
    private var ringing: [Ringing] = []
    private var wake: WakeUp!, sounding: EventLoop.Timer?, playing: String?
    private var watching: [Bus.Subscription] = []
    /// What the system was told to wake the computer for, and the hold that keeps it awake while it rings.
    private var wakeTimes: [UInt64]?, awake: Int32?
    private static let waker = ("org.larkspur.Wake1", "/org/larkspur/Wake1")
    var isBusy: Bool { !ringing.isEmpty || ClockSettings.now.isArmed }
    var onChange: () -> Void = {}

    private init() {
        wake = WakeUp { [unowned self] in check() }
        let (name, path) = Self.notices
        watching = [
            Bus.session.subscribe(name, path, name, "ActionInvoked") { [unowned self] m in
                guard let id = m.arguments.first?.int, let i = ringing.firstIndex(where: { $0.notice == id }) else { return }
                end(i, m.arguments.dropFirst().first?.string ?? "stop")
            },
            Bus.session.subscribe(name, path, name, "NotificationClosed") { [unowned self] m in
                if let id = m.arguments.first?.int, let i = ringing.firstIndex(where: { $0.notice == id }) { end(i, "stop") }
            },
            // It starts again after an update: it is told again.
            Bus.system.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [unowned self] m in
                guard m.arguments.first?.string == Self.waker.0, m.arguments.dropFirst(2).first?.string?.isEmpty == false else { return }
                wakeTimes = nil
                check()
            },
        ]
    }

    /// Rings for what is due, and waits for the next.
    func check() {
        let now = Date(), calendar = RegionSettings.store.settings.calendar, settings = ClockSettings.now
        let alarms = settings.alarms.compactMap { alarm in alarm.due(now, calendar).map { (alarm, $0) } }
        let timers = settings.timers.filter { $0.ends.map { $0 <= now } ?? false }
        if !alarms.isEmpty || !timers.isEmpty {
            ClockSettings.store.change { s in
                for i in s.alarms.indices where alarms.contains(where: { $0.0.id == s.alarms[i].id }) { s.alarms[i].rang(now) }
                s.timers.removeAll { timer in timers.contains { $0.id == timer.id } }
            }
            let format = RegionSettings.format("jmm")
            for (alarm, due) in alarms {
                let name = alarm.label.isEmpty ? tr("Alarm") : alarm.label
                ring(name, format.string(from: due), isLate: now.timeIntervalSince(due) > Self.late, alarm: alarm, timer: nil, sound: alarm.sound)
            }
            for timer in timers {
                let sound = timer.sound.isEmpty ? settings.timerSound : timer.sound, isLate = now.timeIntervalSince(timer.ends!) > Self.late
                // Meant to end what plays at night: it stops that, and says so quietly.
                if sound == SoundChoice.stopPlaying {
                    if !isLate { Self.stopPlaying() }
                    notify(timer.label.isEmpty ? tr("Timer") : timer.label, tr("Playing stopped after \(Span.words(timer.seconds))"))
                    continue
                }
                ring(timer.label.isEmpty ? tr("Timer") : timer.label, tr("Time is up: \(Span.words(timer.seconds))"), isLate: isLate, alarm: nil, timer: timer, sound: sound)
            }
        }
        let later = ClockSettings.now, coming = later.alarms.compactMap { $0.next(after: now, calendar) } + later.timers.compactMap(\.ends)
        wake.set(coming.min())
        tellWaker(coming.filter { $0 > now })
        onChange()
    }

    /// The system wakes the computer from sleep a little before each, so that it rings.
    private func tellWaker(_ coming: [Date]) {
        let times = Array(Set(coming.map { UInt64($0.timeIntervalSince1970.rounded(.up)) }).sorted().prefix(32))
        guard times != wakeTimes else { return }
        wakeTimes = times
        Bus.system.call(Self.waker.0, Self.waker.1, Self.waker.0, "Set", [.array("t", times.map(BusValue.uint64))], starts: true) { [weak self] result in
            // Without it, alarms still ring while the computer is awake.
            if case .failure = result, self?.wakeTimes == times { self?.wakeTimes = nil }
        }
    }
    /// While it rings, the computer does not go to sleep, and the displays stay on.
    private func keepAwake(_ isOn: Bool) {
        if !isOn, let held = awake { if held >= 0 { close(held) }; awake = nil }
        guard isOn, awake == nil else { return }
        awake = -1
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "Inhibit",
                        [.string("sleep:idle"), .string(tr("Clock")), .string(tr("An alarm is ringing")), .string("block")]) { [weak self] result in
            guard case .success(let values) = result, case .handle(let fd) = values.first else { if self?.awake == -1 { self?.awake = nil }; return }
            if let self, awake == -1 { awake = fd } else { close(fd) }
        }
    }

    /// Pauses every player that says it can be told to, by the interface they all have.
    private static func stopPlaying() {
        let bus = ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus")
        Bus.session.call(bus.0, bus.1, bus.2, "ListNames") { result in
            guard case .success(let values) = result else { return }
            for name in values.first?.items.compactMap(\.string) ?? [] where name.hasPrefix("org.mpris.MediaPlayer2.") {
                Bus.session.call(name, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Pause") { _ in }
            }
        }
    }
    /// A notice that goes away by itself and rings nothing.
    private func notify(_ title: String, _ text: String) {
        let hints: [BusValue] = [.entry(.string("desktop-entry"), .variant(.string(Self.id))), .entry(.string("urgency"), .variant(.byte(1)))]
        Bus.session.call(Self.notices.0, Self.notices.1, Self.notices.0, "Notify",
                         [.string(tr("Clock")), .uint32(0), .string(Self.id), .string(title), .string(text), .array("s", []), .array("{sv}", hints), .int32(-1)]) { _ in }
    }

    private func ring(_ title: String, _ text: String, isLate: Bool, alarm: Alarm?, timer: Countdown?, sound: String) {
        let style = NotificationSettings.store.settings.style(of: Self.id)
        var actions = ["stop", tr("Stop")]
        if alarm?.canSnooze == true { actions = ["snooze", tr("Snooze")] + actions }
        // A timer can start again as it was.
        if timer != nil { actions = ["repeat", tr("Repeat")] + actions }
        let hints: [BusValue] = [.entry(.string("desktop-entry"), .variant(.string(Self.id))), .entry(.string("urgency"), .variant(.byte(isLate ? 1 : 2))),
                                 .entry(.string("suppress-sound"), .variant(.bool(true)))]
        let body = isLate ? tr("\(text), while the computer was off or asleep") : text
        // Without a banner there would be nothing to stop it with.
        let rings = !isLate && style == .banner
        var new = Ringing(notice: nil, alarm: alarm?.id, timer: timer, sound: sound)
        new.isDone = !rings
        let key = new.began
        if rings { ringing.append(new); playSound() }
        Bus.session.call(Self.notices.0, Self.notices.1, Self.notices.0, "Notify",
                         [.string(tr("Clock")), .uint32(0), .string(Self.id), .string(title), .string(body), .array("s", rings ? actions.map(BusValue.string) : []), .array("{sv}", hints), .int32(rings ? 0 : -1)]) { [self] result in
            guard let i = ringing.firstIndex(where: { $0.began == key && $0.notice == nil }) else { return }
            if case .success(let values) = result, let id = values.first?.int { ringing[i].notice = id }
        }
    }
    private func end(_ i: Int, _ action: String) {
        let one = ringing.remove(at: i)
        if action == "snooze", let id = one.alarm {
            ClockSettings.store.change { s in if let i = s.alarms.firstIndex(where: { $0.id == id }) { s.alarms[i].snoozed = Date().addingTimeInterval(Double(s.alarms[i].snoozeMinutes) * 60) } }
        }
        if action == "repeat", let timer = one.timer { TimerPage.start(timer.seconds, timer.label, sound: timer.sound) }
        playSound()
        check()
    }

    /// The sound of what rang last, again and again.
    private func playSound() {
        for i in ringing.indices where EventLoop.now - ringing[i].began > Self.patience { ringing[i].isDone = true }
        let now = ringing.last { !$0.isDone }
        keepAwake(now != nil)
        guard let now else {
            if playing != nil { Sound.stopRinging() }
            (playing, sounding) = (nil, { sounding?.cancel(); return nil }())
            // What is left only waits in the notifications.
            ringing.removeAll { $0.isDone && $0.notice == nil }
            return
        }
        if playing == now.sound { return }
        sounding?.cancel()
        playing = now.sound
        Sound.ring(now.sound)
        sounding = Application.shared.loop.schedule(after: now.sound.isEmpty ? 5 : 2, every: now.sound.isEmpty ? 5 : 2) { [unowned self] in
            let before = playing
            playing = nil
            playSound()
            if playing == nil, before != nil { Sound.stopRinging() }
        }
    }
}
