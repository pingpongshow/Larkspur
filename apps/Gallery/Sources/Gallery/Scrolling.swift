import Foundation
import LarkspurKit

/// Numbered lines, as a long text would be.
final class Lines: View {
    private let count: Int, label: String, tint: Bool
    private var caches: [Int: CachedText] = [:]
    private var hovered: Int?
    var zoom = 1.0 { didSet { setNeedsLayout(); setNeedsDisplay() } }
    private var zoomBefore = 1.0
    init(_ count: Int, label: String, tint: Bool = false) { self.count = count; self.label = label; self.tint = tint }

    private var height: Double { 24 * zoom }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 1400, Double(count) * height) }
    override func mouseMoved(_ event: MouseEvent) {
        let row = Int(event.location.y / height)
        if row != hovered { hovered = row; setNeedsDisplay() }
    }
    override func magnify(_ event: MagnifyEvent) -> Bool {
        switch event.phase {
        case .began: zoomBefore = zoom
        case .changed: zoom = max(0.5, min(4, zoomBefore * event.scale))
        case .cancelled: zoom = zoomBefore
        case .ended: print("\(label) zoom: \(String(format: "%.2f", zoom))")
        }
        return true
    }
    override func draw(_ canvas: Canvas) {
        let visible = (superview?.superview as? ScrollView)?.visibleRect ?? bounds
        let rows = max(0, Int(visible.y / height))..<max(0, min(count, Int((visible.y + visible.height) / height) + 1))
        caches = caches.filter { rows.contains($0.key) }
        for i in rows {
            let r = Rect(0, Double(i) * height, bounds.width, height)
            if i == hovered { canvas.fill(r, theme.accent.opacity(0.18)) } else if i % 2 == 1 { canvas.fill(r, theme.text.opacity(tint ? 0.08 : 0.04)) }
            caches[i, default: CachedText()].draw("\(label) \(i + 1)", in: r.insetBy(14, 0), font: Font(size: 13 * zoom), color: theme.text, on: canvas)
        }
    }
}

func showScrolling() {
    let window = Window(title: "Scrolling", size: Size(640, 420), minimumSize: Size(300, 200))
    final class Page: View {
        let outer = ScrollView(Lines(400, label: "Line"))
        let wide = ScrollView(Lines(80, label: "Wide", tint: true))
        let inner = ScrollView(Lines(20, label: "Inner", tint: true))
        override init(frame: Rect = Rect(0, 0, 0, 0)) {
            super.init(frame: frame)
            wide.fitsWidth = false
            addSubview(outer); addSubview(wide)
            outer.document.addSubview(inner)
            for (name, view) in [("outer", outer), ("wide", wide), ("inner", inner)] {
                view.onScroll = { [unowned view] in print("\(name): \(String(format: "%.1f %.1f", view.offset.x, view.offset.y))") }
            }
        }
        override func layout() {
            if let superview { frame = superview.bounds }
            outer.frame = Rect(0, 0, bounds.width / 2, bounds.height)
            wide.frame = Rect(bounds.width / 2, 0, bounds.width / 2, bounds.height)
            inner.frame = Rect(120, 480, bounds.width / 2 - 160, 160)
        }
    }
    window.content.addSubview(Page())
}
