import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class MousePage: Page {
    private let store = PointerSettings.store
    private lazy var speed = Slider(store.settings.mouse.speed, in: -1...1) { [unowned self] v in store.change { $0.mouse.speed = abs(v) < 0.04 ? 0 : v } }
    private lazy var accelerates = Switch { [unowned self] on in store.change { $0.mouse.accelerates = on } }
    private lazy var natural = Switch { [unowned self] on in store.change { $0.mouse.naturalScrolling = on } }
    private lazy var side = SegmentedControl([tr("Left"), tr("Right")], selected: store.settings.mouse.leftHanded ? 1 : 0) { [unowned self] i in store.change { $0.mouse.leftHanded = i == 1 } }
    private let none = Note(tr("No mouse is connected now. These choices are for any that you use later."))
    override func build() {
        add(none)
        add(nil, [
            Row(tr("Tracking speed"), share: 0.6, ends(speed, tr("Slow"), tr("Fast"))),
            Row(tr("Pointer acceleration"), note: tr("The pointer goes further when the mouse moves fast."), accelerates),
            Row(tr("Natural scrolling"), note: tr("What is on the screen follows the finger on the wheel."), natural),
            Row(tr("Primary button"), side),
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
    private lazy var second = PopUpButton([tr("Click with Two Fingers"), tr("Click in the Bottom Right Corner")]) { [unowned self] i in store.change { $0.trackpad.secondaryClick = i == 1 ? .corner : .fingers } }
    private let none = Note(tr("No trackpad is connected now. These choices are for any that you use later."))
    override func build() {
        add(none)
        add(tr("Point and Click"), [
            Row(tr("Tracking speed"), share: 0.6, ends(speed, tr("Slow"), tr("Fast"))),
            Row(tr("Tap to click"), note: tr("Tapping with one finger clicks, with two it opens a menu."), taps),
            Row(tr("Tap and drag"), note: tr("Tap twice and keep the finger down to drag."), drags),
            Row(tr("Secondary click"), second),
        ])
        add(tr("Scroll"), [Row(tr("Natural scrolling"), note: tr("What is on the screen follows the fingers."), natural)])
        add(tr("Ignore the Trackpad"), [Row(tr("While typing"), typing), Row(tr("While a mouse is connected"), mouse)])
        add(tr("Gestures"), [
            Row(tr("Overview"), Label(tr("Swipe up with three or four fingers"), font: Font(size: 13), isSecondary: true)),
            Row(tr("Windows of an app"), Label(tr("Swipe down with three or four fingers"), font: Font(size: 13), isSecondary: true)),
            Row(tr("Switch between desktops"), Label(tr("Swipe left or right with three or four fingers"), font: Font(size: 13), isSecondary: true)),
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
