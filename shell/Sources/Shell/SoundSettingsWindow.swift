import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension SoundSettings { static let store = SettingsStore<SoundSettings>("sound", initial: .init()) }

/// The choices for sounds, until Larkspur has an app for all settings.
final class SoundSettingsWindow {
    private let store = SoundSettings.store
    private weak var window: Window?
    private var alerts: [(name: String, file: String)] = []
    private var list: TableView?, volume: Slider?, effects: Switch?, startup: Switch?
    private var demo: EventLoop.Timer?

    init() {
        store.onChange = { [unowned self] in update() }
        store.onStored = { [unowned self] in tellLinuxApps() }
    }

    func show() {
        if let window { return window.activate() }
        alerts = SoundSettings.alerts
        let names = alerts.map(\.name)
        let list = TableView(list: names.count, style: .plain) { names[$0] }
        list.accessibilityLabel = "Alert sound"
        let volume = Slider(store.settings.alertVolume) { [unowned self] v in
            store.change { $0.alertVolume = v }
            play(after: 0.25)
        }
        volume.accessibilityLabel = "Alert volume"
        let effects = Switch(isOn: store.settings.effects) { [unowned self] on in store.change { $0.effects = on } }
        let startup = Switch(isOn: store.settings.startup) { [unowned self] on in store.change { $0.startup = on } }
        (self.list, self.volume, self.effects, self.startup) = (list, volume, effects, startup)

        func label(_ text: String) -> Label { Label(text, font: Font(size: 13)) }
        func small(_ text: String) -> Label { Label(text, font: Font(size: 11), isSecondary: true) }
        func row(_ title: String, _ control: View) -> Stack {
            control.accessibilityLabel = title
            return Stack(.horizontal, spacing: 16, [label(title), Spacer(), control])
        }
        let loudness = Stack(.horizontal, spacing: 8, [small("Off"), volume, small("Loud")]).stretching(volume)
        let heading = Label("Alert sound", font: Font(size: 13, weight: 600))
        heading.isHeading = true
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            heading, list,
            Stack(.horizontal, spacing: 24, [label("Alert volume"), loudness]).stretching(loudness),
            row("Play sound effects", effects),
            row("Play sound at login", startup),
        ]).stretching(list).spacing(8, after: heading)
        let size = Size(400, 430)
        let window = Window(title: "Sound", size: size, minimumSize: size)
        stack.frame = Rect(size: size)
        window.content.addSubview(stack)
        self.window = window
        update()
        list.onSelect = { [unowned self] rows in
            // Not when the setting was changed elsewhere and the list only follows.
            guard let i = rows.first, alerts.indices.contains(i), alerts[i].name != store.settings.alert else { return }
            store.change { $0.alert = alerts[i].name }
            play(after: 0)
        }
        list.focus()
    }

    private func play(after delay: Double) {
        demo?.cancel()
        demo = Application.shared.loop.schedule(after: delay) { [unowned self] in
            let settings = store.settings
            guard settings.alertVolume > 0, let file = alerts.first(where: { $0.name == settings.alert })?.file else { return }
            Sound.preview(file, volume: settings.alertVolume)
        }
    }

    private func update() {
        guard window != nil else { return }
        let settings = store.settings
        if let i = alerts.firstIndex(where: { $0.name == settings.alert }), list?.selectedRows != [i] { list?.selectedRows = [i] }
        volume?.set(settings.alertVolume)
        effects?.isOn = settings.effects
        startup?.isOn = settings.startup
    }

    /// They look for their choices elsewhere.
    private func tellLinuxApps() {
        let on = store.settings.effects
        Application.shared.loop.inBackground({
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gsettings")
            process.arguments = ["set", "org.gnome.desktop.sound", "event-sounds", on ? "true" : "false"]
            (process.standardError, process.standardOutput) = (FileHandle.nullDevice, FileHandle.nullDevice)
            if (try? process.run()) != nil { process.waitUntilExit() }
        }) { _ in }
    }
}

/// Once for each login, and not when the shell had to start again.
func greetOnce() {
    guard let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], SoundSettings.store.settings.startup else { return }
    let fd = open(folder + "/larkspur-greeted", O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return }
    close(fd)
    Application.shared.loop.schedule(after: 0.4) { Sound.startup.playAlways() }
}
