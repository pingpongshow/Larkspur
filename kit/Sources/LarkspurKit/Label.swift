import Foundation

/// Text to read. By default one line, cut off with an ellipsis if too long.
public final class Label: View {
    public var text: String { didSet { if text != oldValue { changed() } } }
    public var font: Font { didSet { if font != oldValue { changed() } } }
    /// Instead of that of the look, such as on a picture.
    public var color: Color? { didSet { if color != oldValue { changed() } } }
    public var isSecondary: Bool { didSet { changed() } }
    public var alignment: TextAlignment { didSet { changed() } }
    /// 0 for as many lines as it takes.
    public var maxLines = 1 { didSet { changed() } }
    /// Announced as a title, so that screen reader users can jump to it.
    public var isHeading = false { didSet { window?.accessibilityNeedsUpdate() } }
    private var laidOut: (layout: TextLayout, width: Double, color: Color)?

    public init(_ text: String, frame: Rect = Rect(0, 0, 0, 0), font: Font = Font(), isSecondary: Bool = false,
                alignment: TextAlignment = .leading, maxLines: Int = 1) {
        self.text = text; self.font = font; self.isSecondary = isSecondary; self.alignment = alignment; self.maxLines = maxLines
        super.init(frame: frame)
    }

    private func changed() {
        laidOut = nil
        setNeedsDisplay()
        setNeedsLayout()
    }

    public override var accessibility: Accessibility? {
        isHeading ? Accessibility(.heading, label: text) : Accessibility(.label, value: text)
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let layout = TextLayout(control: text, font: font, color: theme.text, alignment: .leading, maxLines: maxLines, maxWidth: width ?? 1e6)
        return Size(min(layout.width.rounded(.up) + 1, width ?? .infinity), layout.height.rounded(.up))
    }

    public override func draw(_ canvas: Canvas) {
        guard bounds.width > 0 else { return }
        let color = self.color ?? (isSecondary ? theme.secondaryText : theme.text)
        if laidOut?.width != bounds.width || laidOut?.color != color {
            laidOut = (TextLayout(control: text, font: font, color: color, alignment: alignment, maxLines: maxLines, maxWidth: bounds.width), bounds.width, color)
        }
        let layout = laidOut!.layout
        canvas.draw(layout, at: Point(0, maxLines == 1 ? (bounds.height - layout.height) / 2 : 0))
    }
}
