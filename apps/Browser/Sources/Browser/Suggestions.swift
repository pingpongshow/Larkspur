import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What may be meant by what was written so far, best first.
struct Suggestion: Equatable {
    enum Kind { case address, search, bookmark, history, tab }
    var kind: Kind, title: String, detail: String
    /// An address, or words to search for.
    var value: String

    /// What we know without asking anybody.
    static func local(_ text: String, history: [History.Visit], bookmarks: [Bookmarks.Mark]) -> [Suggestion] {
        var all: [Suggestion] = [], seen = Set<String>()
        for m in bookmarks { if let a = m.address, seen.insert(a).inserted { all.append(Suggestion(kind: .bookmark, title: m.title, detail: Address.long(a), value: a)) } }
        for v in history where seen.insert(v.address).inserted { all.append(Suggestion(kind: .history, title: v.title.isEmpty ? Address.short(v.address) : v.title, detail: Address.long(v.address), value: v.address)) }
        return all
    }
    /// The rest of an address whose beginning was written.
    static func completion(_ text: String, _ all: [Suggestion]) -> String? {
        let written = text.lowercased()
        guard !written.isEmpty, !written.contains(" "), !written.contains("://") else { return nil }
        for s in all where s.kind == .history || s.kind == .bookmark {
            let site = Address.short(s.value)
            if site.lowercased().hasPrefix(written) { return text + site.dropFirst(text.count) }
            let long = Address.long(s.value).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "www.", with: "", options: .anchored)
            if written.contains("/"), long.lowercased().hasPrefix(written) { return text + long.dropFirst(text.count) }
        }
        return nil
    }
    /// The form that all search engines answer in: the words, then a list.
    static func read(_ data: Data) -> [String] {
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [Any], all.count > 1, let words = all[1] as? [Any] else { return [] }
        return words.compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count < 200 }
    }
    static func order(_ text: String, local: [Suggestion], engine: String, searches: [String]) -> [Suggestion] {
        let plain = text.trimmingCharacters(in: .whitespaces), isAddress: Bool
        if case .address = Address.meaning(of: plain) { isAddress = true } else { isAddress = false }
        let itself = isAddress ? Suggestion(kind: .address, title: plain, detail: tr("Go to this address"), value: plain) : Suggestion(kind: .search, title: plain, detail: tr("Search with \(engine)"), value: plain)
        var all = [Suggestion]()
        // What Return does now comes first: the whole address that the field shows.
        if let end = completion(plain, local), end.lowercased() != plain.lowercased() {
            all.append(local.first { $0.value == end || Address.long($0.value).hasSuffix("://" + end) || Address.long($0.value).hasSuffix("://www." + end) } ?? Suggestion(kind: .address, title: end, detail: tr("Go to this address"), value: end))
        }
        all.append(itself)
        all += searches.filter { $0.lowercased() != plain.lowercased() }.prefix(4).map { Suggestion(kind: .search, title: $0, detail: "", value: $0) }
        all += local.filter { l in !all.contains { $0.value == l.value } }.prefix(5)
        return all
    }
}

/// The list below the address field. The keyboard stays in the field.
final class SuggestionList: View {
    private(set) var all: [Suggestion] = [], chosen: Int?
    var onChoose: (Suggestion) -> Void = { _ in }
    private var told: [Told] = []
    static let row = 34.0, edge = 6.0

    func show(_ new: [Suggestion]) {
        let kept = chosen.flatMap { all.indices.contains($0) ? all[$0] : nil }
        all = new
        chosen = kept.flatMap { new.firstIndex(of: $0) }
        isHidden = new.isEmpty
        // The list is drawn at once. These say the same to a screen reader.
        while told.count > new.count { told.removeLast().removeFromSuperview() }
        while told.count < new.count { let one = Told(self, told.count); told.append(one); addSubview(one) }
        setNeedsLayout()
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    /// Nil when it is back in the field.
    func move(_ by: Int) -> Suggestion? {
        guard !all.isEmpty else { return nil }
        let next = (chosen ?? -1) + by
        chosen = next < -1 ? all.count - 1 : all.indices.contains(next) ? next : nil
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
        return chosen.map { all[$0] }
    }
    override func layout() { for one in told { one.frame = rect(one.index) } }
    private final class Told: View {
        unowned let list: SuggestionList
        let index: Int
        init(_ list: SuggestionList, _ index: Int) { (self.list, self.index) = (list, index); super.init() }
        override var accessibility: Accessibility? {
            guard list.all.indices.contains(index) else { return nil }
            var a = Accessibility(.listItem, label: list.all[index].title, value: list.all[index].detail)
            (a.actions, a.isSelected) = ([.press], list.chosen == index)
            return a
        }
        override func accessibilityPress() { if list.all.indices.contains(index) { list.onChoose(list.all[index]) } }
    }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 400, Double(all.count) * Self.row + 2 * Self.edge) }
    private func rect(_ i: Int) -> Rect { Rect(Self.edge, Self.edge + Double(i) * Self.row, bounds.width - 2 * Self.edge, Self.row) }
    private func index(_ p: Point) -> Int? { all.indices.first { rect($0).contains(p) } }
    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape { .arrow }
    override func mouseMoved(_ event: MouseEvent) { let i = index(event.location); if i != chosen { chosen = i; setNeedsDisplay() } }
    override func mouseExited() { if chosen != nil { chosen = nil; setNeedsDisplay() } }
    // The field would end its editing if this waited for the button to be let go elsewhere.
    override func mouseDown(_ event: MouseEvent) { chosen = index(event.location); setNeedsDisplay() }
    override func mouseUp(_ event: MouseEvent) { if let i = index(event.location) { onChoose(all[i]) } }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Suggestions"), value: chosen.map { all[$0].title }) }
    override var drawingOutset: Double { 72 }

    override func draw(_ canvas: Canvas) {
        canvas.shadowed(y: 8, blur: 24, Color(0, 0, 0, 0.28)) { canvas.fill(bounds, radius: 12, theme.windowBackground) }
        canvas.stroke(bounds.insetBy(0.5), radius: 11.5, theme.separator)
        for (i, s) in all.enumerated() {
            let r = rect(i), isOn = i == chosen, main = isOn ? theme.onAccent : theme.text, other = isOn ? theme.onAccent.opacity(0.8) : theme.secondaryText
            if isOn { canvas.fill(r, radius: 7, theme.accent) }
            let sign = Rect(r.x + 9, r.y + 8, 18, 18)
            switch s.kind {
            case .search: canvas.draw(.search, in: sign, size: 16, other)
            case .address: canvas.draw(.globe, in: sign, size: 16, other)
            case .tab: canvas.draw(.windows, in: sign, size: 16, other)
            case .bookmark, .history: SiteIcons.draw(s.value, s.title, in: sign, on: canvas, theme)
            }
            let room = r.width - 46, title = TextLayout(control: s.title, font: Font(size: 13), color: main, maxWidth: s.detail.isEmpty ? room : room * 0.6)
            canvas.draw(title, at: Point(r.x + 36, r.y + (r.height - title.height) / 2))
            if !s.detail.isEmpty {
                let detail = TextLayout(control: "— " + s.detail, font: Font(size: 12), color: other, maxWidth: max(0, room - title.width - 8))
                canvas.draw(detail, at: Point(r.x + 42 + title.width, r.y + (r.height - detail.height) / 2 + 0.5))
            }
        }
    }
}

/// Asks the search engine what others look for, in windows that are not private.
final class SearchWords {
    private var asked = 0, timer: EventLoop.Timer?
    func ask(_ text: String, _ done: @escaping ([String]) -> Void) {
        asked += 1
        timer?.cancel()
        let mine = asked, words = text.trimmingCharacters(in: .whitespaces)
        guard BrowserSettings.now.suggests, words.count > 1, words.count < 100, !words.contains("://"), let pattern = Address.engine(BrowserSettings.now.engine).suggest else { return done([]) }
        // What looks like an address is nobody else's business.
        if case .address = Address.meaning(of: words) { return done([]) }
        timer = Application.shared.loop.schedule(after: 0.16) { [weak self] in
            Application.shared.loop.inBackground({ WebFile.load(Address.fill(pattern, words), instead: "LARKSPUR_SUGGEST").map(Suggestion.read) ?? [] }) { if self?.asked == mine { done($0) } }
        }
    }
    func stop() { asked += 1; timer?.cancel() }
}
