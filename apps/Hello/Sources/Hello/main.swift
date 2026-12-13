import Foundation
import LarkspurKit

/// A ball that springs between two ends of a track.
final class Track: View {
    private var position = Spring(0, response: 0.5, damping: 0.62)

    func toggle() {
        position.target = position.target == 0 ? 1 : 0
        setNeedsDisplay()
    }

    override func animate(by dt: Double) -> Bool {
        guard !position.isSettled else { return false }
        position.advance(by: dt)
        setNeedsDisplay()
        return !position.isSettled
    }

    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(0, bounds.height / 2 - 4, bounds.width, 8), radius: 4, theme.fieldBorder)
        let d = 36.0
        let margin = 24.0 // Room for the overshoot.
        let x = margin + position.value * (bounds.width - d - 2 * margin)
        canvas.fill(Rect(x, (bounds.height - d) / 2, d, d), radius: d / 2, theme.accent)
    }
}

final class Body: View {
    let heading = Label("It's alive.", font: Font(size: 26, weight: 700), alignment: .center)
    let detail = Label("Office affine waffle · مرحبا · Привет · 你好", font: Font(size: 14), isSecondary: true, alignment: .center)
    let name = TextField(placeholder: "Your name")
    let password = TextField(placeholder: "Password", isSecure: true)
    let track = Track()
    private(set) lazy var button: Button = Button("Spring", style: .prominent) { [unowned self] in
        presses += 1
        track.toggle()
        button.title = "Spring (\(presses))"
    }
    private var presses = 0

    init() {
        super.init()
        button.isDefault = true
        name.onChange = { [unowned self] in
            heading.text = $0.isEmpty ? "It's alive." : "Hello, \($0)"
            print("name: \($0)")
        }
        password.onChange = { print("password length: \($0.count)") }
        for view in [heading, detail, name, password, track, button] as [View] { addSubview(view) }
    }

    override func layout() {
        guard let parent = superview else { return }
        frame = parent.bounds
        let w = bounds.width
        heading.frame = Rect(20, 24, w - 40, 34)
        detail.frame = Rect(20, 62, w - 40, 22)
        let column = min(w - 60, 320)
        name.frame = Rect((w - column) / 2, 102, column, 28)
        password.frame = Rect((w - column) / 2, 140, column, 28)
        track.frame = Rect(30, 180, w - 60, 60)
        button.frame = Rect((w - 110) / 2, 256, 110, 30)
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let window = Window(title: "Hello, Larkspur", size: Size(460, 312), minimumSize: Size(320, 312))
window.content.addSubview(Body())
print("renderer: \(Application.shared.rendererName)")
Application.shared.run()
FrameStats.report()
