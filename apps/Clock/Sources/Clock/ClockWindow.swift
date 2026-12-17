import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class ClockWindow {
    private(set) static var current: ClockWindow?
    static func show(_ tab: Tab? = nil, token: String? = nil) {
        if let tab { ClockSettings.store.change { $0.tab = tab } }
        if current == nil { current = ClockWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    private let tabs: SegmentedControl, plus = ToolbarButton(.plus, tr("Add")) {}
    private let toolbar: Toolbar
    private let holder = Holder(), ticking: EventLoop.Timer?
    private let pages: [Tab: any ClockPage] = [.world: WorldPage(), .alarms: AlarmPage(), .stopwatch: StopwatchPage(), .timers: TimerPage()]
    private(set) var tab: Tab?
    var page: any ClockPage { pages[tab ?? .world]! }

    private init() {
        tabs = SegmentedControl(Tab.allCases.map(\.title), selected: 0) { i in ClockSettings.store.change { $0.tab = Tab.allCases[i] } }
        tabs.accessibilityLabel = tr("Pages")
        toolbar = Toolbar(trailing: [plus], center: tabs)
        window = Window(title: tr("Clock"), size: Size(740, 480), minimumSize: Size(600, 420), toolbar: toolbar)
        ticking = Application.shared.loop.schedule(after: 1 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1), every: 1) { Self.current?.page.tick() }
        window.content.addSubview(Filling(holder))
        plus.action = { [unowned self] in page.add() }
        window.onClose = { [ticking] in
            ticking?.cancel()
            Self.current = nil
        }
        refresh()
    }
    func refresh() {
        let new = ClockSettings.now.tab
        if new != tab {
            tab = new
            tabs.select(Tab.allCases.firstIndex(of: new)!)
            toolbar.omitted = new == .stopwatch ? [plus] : []
            // For timers it offers the usual lengths too.
            plus.menuOnPress = new == .timers ? { [unowned self] in (page as? TimerPage)?.addMenu() ?? Menu([]) } : nil
            holder.page = page
            (page as? StopwatchPage)?.focusStart()
            (page as? TimerPage)?.edit()
        }
        page.refresh()
    }
}

private final class Holder: View {
    var page: View? {
        didSet {
            oldValue?.removeFromSuperview()
            if let page { addSubview(page) }
            setNeedsLayout()
            setNeedsDisplay()
            window?.accessibilityNeedsUpdate()
        }
    }
    override func layout() { page?.frame = bounds }
}
