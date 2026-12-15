import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Asks one thing after another, then installs.
final class InstallerWindow {
    private(set) static var current: InstallerWindow?
    /// The system runs from its stick. Only then the keyboard is ours to change.
    static let isLive = ProcessInfo.processInfo.environment["LARKSPUR_LIVE"] == "1"

    static func show(token: String? = nil, onClose: @escaping () -> Void = {}) {
        if let current { return current.window.activate(token: token) }
        current = InstallerWindow(onClose)
    }

    let window: Window, draft = Draft()
    private lazy var steps = makeSteps()
    private var place = 0, shown: Step?, isWorking = false
    private let holder = Holder(), dots = Dots()
    private lazy var back = Button(tr("Back")) { [unowned self] in if place > 0 { place -= 1; show(steps[place]) } }
    private lazy var next = Button(tr("Continue"), style: .prominent) { [unowned self] in shown?.leave() }

    private init(_ onClose: @escaping () -> Void) {
        let size = Size(680, 650)
        window = Window(title: tr("Install Larkspur"), size: size, minimumSize: size)
        next.isDefault = true
        dots.count = 5
        let bar = Stack(.horizontal, insets: Insets(top: 12, left: 20, bottom: 18, right: 20), [back, Spacer(), dots, Spacer(), next])
        window.content.addSubview(Filling(Stack(.vertical, spacing: 0, alignment: .fill, [holder, bar]).stretching(holder)))
        window.shouldClose = { [unowned self] in
            guard !isWorking else {
                Alert(tr("Larkspur is being installed."), message: tr("Stopping now would leave a disk that cannot start. Please wait until it is done.")).show(on: window)
                return false
            }
            return true
        }
        window.onClose = { Self.current = nil; onClose() }
        show(steps[0])
    }

    private func makeSteps() -> [Step] { [RegionStep(self), DiskStep(self), EncryptionStep(self), AccountStep(self), SummaryStep(self)] }

    /// A language was chosen: from now on everything is in it, this window too.
    func speak(_ language: String) {
        Language.use(language)
        window.title = tr("Install Larkspur")
        back.title = tr("Back")
        steps = makeSteps()
        show(steps[place])
    }

    private func show(_ step: Step) {
        shown?.removeFromSuperview()
        shown = step
        holder.addSubview(step)
        holder.setNeedsLayout()
        dots.isHidden = !steps.contains { $0 === step }
        dots.place = place
        window.focus(nil)
        step.appear()
        update()
    }
    /// An answer has changed.
    func update() {
        guard let shown else { return }
        (back.isHidden, back.isEnabled) = (!shown.canGoBack, place > 0)
        (next.title, next.isEnabled, next.isHidden) = (shown.next, shown.isReady, shown is ProgressStep)
    }
    func goOn() {
        guard place + 1 < steps.count else { return }
        place += 1
        show(steps[place])
    }
    func startOver() {
        place = 1
        show(steps[1])
    }

    func install(_ order: Order) {
        let progress = ProgressStep(self)
        isWorking = true
        show(progress)
        Helper.install(order) { [self] news in
            progress.show(news)
            guard news.isDone || news.trouble != nil else { return }
            isWorking = false
            show(news.isDone ? DoneStep(self) : FailedStep(self, news))
            window.activate()
        }
    }
}

private final class Holder: View {
    override func layout() { subviews.forEach { $0.frame = bounds } }
}

/// How far along the questions are.
private final class Dots: View {
    var count = 0
    var place = 0 { didSet { setNeedsDisplay() } }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Double(count) * 14 - 7, 7) }
    override func draw(_ canvas: Canvas) {
        for i in 0..<count {
            let k = Theme.isRightToLeft ? count - 1 - i : i
            canvas.fill(Rect(Double(k) * 14, 0, 7, 7), radius: 3.5, i == place ? theme.accent : theme.text.opacity(0.18))
        }
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: tr("Step \(place + 1) of \(count)")) }
}

/// The computer itself.
enum Machine {
    static func restart(for window: Window? = nil) { ask("Reboot", window) }
    static func shutDown() { ask("PowerOff", nil) }
    private static func ask(_ what: String, _ window: Window?) {
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", what, [.bool(false)], timeout: 60) {
            if case .failure(let error) = $0 { Alert(tr("The computer does not answer."), message: error.message, style: .warning).show(on: window) }
        }
    }
}
