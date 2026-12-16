import LarkspurKit

/// Coloured stripes and small text, to show through the other window.
final class Pattern: View {
    private let text = Label("The quick brown fox jumps over the lazy dog. 0123456789", font: Font(size: 13, weight: 500))
    private var offset = 0.0
    var isMoving = false { didSet { setNeedsDisplay() } }

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(text)
    }
    override func layout() {
        frame = superview?.bounds ?? frame
        text.frame = Rect(20, 20, max(0, bounds.width - 40), 20)
    }
    override func animate(by dt: Double) -> Bool {
        guard isMoving else { return false }
        offset = (offset + dt * 160).truncatingRemainder(dividingBy: 480)
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        let colors = [0xE4433B, 0xF2B134, 0x2E9E5B, 0x2F6BDE, 0x8E44C9, 0xFFFFFF] as [UInt32]
        var x = offset - 480
        var i = 0
        while x < bounds.width {
            canvas.fill(Rect(x, 0, 80, bounds.height), Color(hex: colors[i % 6]))
            x += 80
            i += 1
        }
    }
}

final class Row: View {
    private let label: Label
    private let isSelected: Bool
    init(_ title: String, selected: Bool = false) {
        label = Label(title, font: Font(size: 13, weight: selected ? 600 : 400))
        isSelected = selected
        super.init()
        addSubview(label)
    }
    override func layout() { label.frame = Rect(12, 5, bounds.width - 24, 18) }
    override func draw(_ canvas: Canvas) {
        if isSelected { canvas.fill(bounds, radius: 6, theme.text.opacity(0.12)) }
    }
}

final class Browser: View {
    let sidebar = MaterialView(.sidebar)
    let panel = MaterialView(.menu)
    let name = TextField(placeholder: "Type here")
    let rows = [Row("Recents"), Row("Documents", selected: true), Row("Downloads"), Row("Pictures"), Row("Music")]
    let panelRows = [Row("New Folder"), Row("Get Info"), Row("Quick Preview", selected: true)]
    let button: Button

    init(pattern: Pattern) {
        let move = Button("Move what is behind", style: .prominent) { pattern.isMoving.toggle() }
        button = move
        super.init()
        panel.cornerRadius = 9
        rows.forEach(sidebar.addSubview)
        panelRows.forEach(panel.addSubview)
        for view in [sidebar, name, button, panel] as [View] { addSubview(view) }
    }
    override func layout() {
        frame = superview?.bounds ?? frame
        sidebar.frame = Rect(0, 0, 190, bounds.height)
        for (i, row) in rows.enumerated() { row.frame = Rect(10, 12 + 30 * Double(i), 170, 28) }
        name.frame = Rect(214, 20, bounds.width - 238, 28)
        button.frame = Rect(214, 64, 180, 30)
        panel.frame = Rect(bounds.width - 224, 110, 200, 104)
        for (i, row) in panelRows.enumerated() { row.frame = Rect(6, 7 + 30 * Double(i), 188, 28) }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(190, 0, 1, bounds.height), theme.separator)
    }
}

let pattern = Pattern()
let back = Window(title: "Pattern", size: Size(700, 420))
back.content.addSubview(pattern)
let front = Window(title: "Documents", size: Size(620, 380))
front.content.addSubview(Browser(pattern: pattern))
Application.shared.run()
FrameStats.report()
