import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The pages of a document, or the pictures of a window, one after the other on the whole screen.
/// They go on by themselves, or with the arrow keys; Escape ends it.
final class Slideshow {
    private static var running: Slideshow?
    private let window: Window, stage: Stage
    static func start(_ owner: PreviewWindow) {
        running?.window.close()
        running = Slideshow(owner)
    }
    private init(_ owner: PreviewWindow) {
        stage = Stage(owner)
        window = Window(title: tr("Slideshow"), size: Size(1024, 768))
        window.content.addSubview(Filling(stage))
        window.onClose = { [unowned self] in stage.stop(); if Self.running === self { Self.running = nil } }
        stage.onEnd = { [unowned self] in window.close() }
        window.activate()
        window.toggleFullscreen()
        window.focus(stage)
    }

    private final class Stage: View {
        private weak var owner: PreviewWindow?
        private let documents: [Document], pdf: PDFDocument?
        private(set) var index: Int
        private var image: Image?, asked = 0
        private var timer: EventLoop.Timer?, hiding: EventLoop.Timer?
        private var isPlaying = true { didSet { play.symbol = isPlaying ? .pause : .play; play.label = isPlaying ? tr("Pause") : tr("Play"); restart() } }
        private let bar: View, back: ToolbarButton, play: ToolbarButton, next: ToolbarButton, close: ToolbarButton, counter = Label("", font: Font(size: 12, weight: 500))
        var onEnd: () -> Void = {}
        private var count: Int { pdf?.count ?? documents.count }
        private static let seconds = 5.0

        init(_ owner: PreviewWindow) {
            self.owner = owner
            pdf = owner.pdf
            documents = owner.documents
            index = pdf != nil ? owner.desk.current : owner.documents.firstIndex { $0 === owner.document } ?? 0
            back = ToolbarButton(.chevronLeft, tr("Previous")) {}
            play = ToolbarButton(.pause, tr("Pause")) {}
            next = ToolbarButton(.chevronRight, tr("Next")) {}
            close = ToolbarButton(.cross, tr("End Slideshow")) {}
            bar = Bar([back, play, next, close], counter)
            super.init()
            addSubview(bar)
            back.action = { [unowned self] in go(-1) }
            next.action = { [unowned self] in go(1) }
            play.action = { [unowned self] in isPlaying.toggle() }
            close.action = { [unowned self] in onEnd() }
            bar.isHidden = true
            load()
            restart()
        }
        func stop() { timer?.cancel(); hiding?.cancel() }
        private func restart() {
            timer?.cancel()
            guard isPlaying, count > 1 else { return }
            timer = Application.shared.loop.schedule(after: Self.seconds) { [weak self] in self?.go(1, wraps: true) }
        }
        private func go(_ by: Int, wraps: Bool = false) {
            var new = index + by
            if wraps, new >= count { new = 0 }
            guard (0..<count).contains(new) else { return Sound.alert() }
            index = new
            load()
            restart()
            accessibilityChanged()
        }
        /// As large as the screen allows, and sharp.
        private func load() {
            asked += 1
            let turn = asked, room = bounds.isEmpty ? Size(1920, 1080) : bounds.size, scale = pixelScale
            counter.text = tr("\(index + 1) of \(count)")
            if let pdf {
                let size = pdf.extent(index), fit = min(room.width / size.width, room.height / size.height) * scale
                image = pdf.small(index)
                pdf.raster(index, scale: fit) { [weak self] raster in
                    guard let self, turn == asked, let picture = raster?.image else { return }
                    image = picture
                    setNeedsDisplay()
                }
            } else {
                image = documents[index].small(0)
            }
            setNeedsDisplay()
        }
        override func layout() {
            let size = bar.naturalSize()
            bar.frame = Rect(((bounds.width - size.width) / 2).rounded(), bounds.height - size.height - 40, size.width, size.height)
            load()
        }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, Color(0, 0, 0))
            guard let image else { return }
            let w = Double(image.width), h = Double(image.height), fit = min(bounds.width / w, bounds.height / h)
            let r = Rect(((bounds.width - w * fit) / 2).rounded(), ((bounds.height - h * fit) / 2).rounded(), (w * fit).rounded(), (h * fit).rounded())
            if pdf != nil { canvas.fill(r, Color(1, 1, 1)) }
            canvas.draw(image, in: r)
        }
        override var acceptsMouse: Bool { true }
        override var acceptsFocus: Bool { true }
        override var cursor: CursorShape { bar.isHidden ? .hidden : .arrow }
        /// The controls show while the mouse moves.
        override func mouseMoved(_ event: MouseEvent) {
            if bar.isHidden { bar.isHidden = false; cursorChanged() }
            hiding?.cancel()
            hiding = Application.shared.loop.schedule(after: 2.5) { [weak self] in self?.bar.isHidden = true; self?.cursorChanged() }
        }
        override func mouseDown(_ event: MouseEvent) { if !bar.frame.contains(event.location) { go(1) } }
        override func keyDown(_ event: KeyEvent) -> Bool {
            switch (event.key, event.modifiers) {
            case (.escape, []), (.character("."), .command): onEnd()
            case (.right, []), (.down, []), (.pageDown, []), (.space, []): go(1)
            case (.left, []), (.up, []), (.pageUp, []), (.space, .shift): go(-1)
            case (.home, []): index = 0; go(0)
            case (.end, []): index = count - 1; go(0)
            default: return false
            }
            return true
        }
        override var accessibility: Accessibility? {
            let name = pdf.map { $0.name + " – " + tr("Page \($0.label(index))") } ?? documents[index].name
            var element = Accessibility(.image, label: tr("Slideshow"), value: name + ", " + tr("\(index + 1) of \(count)"))
            // What screen readers say of a picture.
            element.description = element.value
            return element
        }
    }
    /// The controls, on a plate over the picture.
    private final class Bar: View {
        private let row: Stack
        init(_ buttons: [ToolbarButton], _ counter: Label) {
            row = Stack(.horizontal, spacing: 6, insets: Insets(top: 6, left: 14, bottom: 6, right: 10), [counter] + buttons)
            super.init()
            addSubview(row)
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { row.naturalSize() }
        override func layout() { row.frame = bounds }
        override func draw(_ canvas: Canvas) {
            canvas.shadow(bounds.offsetBy(0, 2), radius: bounds.height / 2, blur: 12, Color(0, 0, 0, 0.5))
            canvas.fill(bounds, radius: bounds.height / 2, theme.windowBackground.opacity(0.94))
            canvas.stroke(bounds.insetBy(0.5), radius: bounds.height / 2, width: 0.5, theme.separator)
        }
        override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Slideshow")) }
    }
}
