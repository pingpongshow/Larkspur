import Foundation
import LarkspurKit

/// Fills whatever it is in with one view.
final class Filling: View {
    let inside: View
    init(_ inside: View) { self.inside = inside; super.init(); addSubview(inside) }
    override func layout() {
        if let superview { frame = superview.bounds }
        inside.frame = bounds
    }
}

func showText() {
    let window = Window(title: "Text", size: Size(420, 320), minimumSize: Size(200, 120))
    let long = (1...20_000).map { "Paragraph \($0) of a long document, which says nothing in particular but fills more than one line of the window." }
    let start = ProcessInfo.processInfo.environment["LONG"] != nil ? long.joined(separator: "\n") : """
        Name\tSize
        Report\t12 KB

        The quick brown fox jumps over the lazy dog, and then it does so again because one line is not enough to test wrapping.
        مرحبا بالعالم، هذا نص طويل بما يكفي ليمتد على أكثر من سطر واحد في هذه النافذة.
        Last line 👩‍👩‍👧 end
        """
    let (view, text) = TextView.scrolling(start)
    let report = { print("text: \(text.selectedRange.lowerBound) \(text.selectedRange.upperBound) \(text.text.utf16.count) \(text.text.suffix(400).debugDescription)") }
    text.onChange = { _ in report() }
    view.onScroll = { print("scrolled: \(Int(view.offset.y))") }
    window.content.addSubview(Filling(view))
    window.focus(text)
    text.onSelect = report
}
