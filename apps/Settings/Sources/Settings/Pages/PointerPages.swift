import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class MousePage: Page {
    private let store = PointerSettings.store
    private lazy var speed = Slider(store.settings.mouse.speed, in: -1...1) { [unowned self] v in store.change { $0.mouse.speed = abs(v) < 0.04 ? 0 : v } }
    private lazy var accelerates = Switch { [unowned self] on in store.change { $0.mouse.accelerates = on } }
    private lazy var natural = Switch { [unowned self] on in store.change { $0.mouse.naturalScrolling = on } }
    private lazy var side = SegmentedControl(["Left", "Right"], selected: store.settings.mouse.leftHanded ? 1 : 0) { [unowned self] i in store.change { $0.mouse.leftHanded = i == 1 } }
    private let none = Note("No mouse is connected now. These choices are for any that you use later.")
    override func build() {
        add(none)
        add(nil, [
            Row("Tracking speed", share: 0.6, ends(speed, "Slow", "Fast")),
            Row("Pointer acceleration", note: "The pointer goes further when the mouse moves fast.", accelerates),
            Row("Natural scrolling", note: "What is on the screen follows the finger on the wheel.", natural),
            Row("Primary button", side),
        ])
    }
    override func refresh() {
        let now = store.settings.mouse
        speed.set(now.speed)
        (accelerates.isOn, natural.isOn) = (now.accelerates, now.naturalScrolling)
        side.select(now.leftHanded ? 1 : 0)
        none.isHidden = PointerSettings.devices.hasMouse
    }
}

final class TrackpadPage: Page {
    private let store = PointerSettings.store
    private lazy var speed = Slider(store.settings.trackpad.speed, in: -1...1) { [unowned self] v in store.change { $0.trackpad.speed = abs(v) < 0.04 ? 0 : v } }
    private lazy var taps = Switch { [unowned self] on in store.change { $0.trackpad.tapToClick = on } }
    private lazy var drags = Switch { [unowned self] on in store.change { $0.trackpad.tapToDrag = on } }
    private lazy var natural = Switch { [unowned self] on in store.change { $0.trackpad.naturalScrolling = on } }
    private lazy var typing = Switch { [unowned self] on in store.change { $0.trackpad.ignoredWhileTyping = on } }
    private lazy var mouse = Switch { [unowned self] on in store.change { $0.trackpad.ignoredWithMouse = on } }
    private lazy var second = PopUpButton(["Click with Two Fingers", "Click in the Bottom Right Corner"]) { [unowned self] i in store.change { $0.trackpad.secondaryClick = i == 1 ? .corner : .fingers } }
    private let none = Note("No trackpad is connected now. These choices are for any that you use later.")
    override func build() {
        add(none)
        add("Point and Click", [
            Row("Tracking speed", share: 0.6, ends(speed, "Slow", "Fast")),
            Row("Tap to click", note: "Tapping with one finger clicks, with two it opens a menu.", taps),
            Row("Tap and drag", note: "Tap twice and keep the finger down to drag.", drags),
            Row("Secondary click", second),
        ])
        add("Scroll", [Row("Natural scrolling", note: "What is on the screen follows the fingers.", natural)])
        add("Ignore the Trackpad", [Row("While typing", typing), Row("While a mouse is connected", mouse)])
        add("Gestures", [
            Row("Mission Control", Label("Swipe up with three or four fingers", font: Font(size: 13), isSecondary: true)),
            Row("Windows of an app", Label("Swipe down with three or four fingers", font: Font(size: 13), isSecondary: true)),
            Row("Switch between desktops", Label("Swipe left or right with three or four fingers", font: Font(size: 13), isSecondary: true)),
        ])
    }
    override func refresh() {
        let now = store.settings.trackpad
        speed.set(now.speed)
        (taps.isOn, drags.isOn, natural.isOn, typing.isOn, mouse.isOn) = (now.tapToClick, now.tapToDrag, now.naturalScrolling, now.ignoredWhileTyping, now.ignoredWithMouse)
        drags.isEnabled = now.tapToClick
        second.selected = now.secondaryClick == .corner ? 1 : 0
        none.isHidden = PointerSettings.devices.hasTrackpad
    }
}
