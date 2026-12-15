import Foundation

/// Lays out views in a row or column, with constraints, as AppKit's stack views do.
open class NSStackView: NSView, @unchecked Sendable {
    public enum Gravity: Int, Sendable { case top = 1, center = 2, bottom = 3
        public static let leading = Gravity.top, trailing = Gravity.bottom }
    public enum Distribution: Int, Sendable { case gravityAreas = -1, fill = 0, fillEqually, fillProportionally, equalSpacing, equalCentering }
    public static let useDefaultSpacing: CGFloat = .greatestFiniteMagnitude
    public struct VisibilityPriority: RawRepresentable, Hashable, Sendable {
        public let rawValue: Float
        public init(rawValue: Float) { self.rawValue = rawValue }
        public static let mustHold = VisibilityPriority(rawValue: 1000), detachOnlyIfNecessary = VisibilityPriority(rawValue: 900), notVisible = VisibilityPriority(rawValue: 0)
    }

    public convenience init(views: [NSView]) { self.init(frame: .zero); for v in views { addArrangedSubview(v) } }
    open var orientation = NSUserInterfaceLayoutOrientation.horizontal { didSet { arrangementChanged() } }
    open var alignment = NSLayoutConstraint.Attribute.centerY { didSet { arrangementChanged() } }
    open var distribution = Distribution.gravityAreas { didSet { arrangementChanged() } }
    open var spacing: CGFloat = 8 { didSet { arrangementChanged() } }
    open var edgeInsets = NSEdgeInsets() { didSet { arrangementChanged() } }
    open var detachesHiddenViews = true { didSet { arrangementChanged() } }
    open var hasEqualSpacing: Bool { get { distribution == .equalSpacing } set { distribution = newValue ? .equalSpacing : .gravityAreas } }
    public private(set) var arrangedSubviews: [NSView] = []
    private var gravity: [ObjectIdentifier: Gravity] = [:]
    private var custom: [ObjectIdentifier: CGFloat] = [:]
    private var huggingStack: (Float, Float) = (250, 250)
    private var clipping: (Float, Float) = (1000, 1000)
    private var made: [NSLayoutConstraint] = []
    private var guides: [NSLayoutGuide] = []
    private var signature: [AnyHashable] = []
    open override var isFlipped: Bool { true }

    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    open func addArrangedSubview(_ view: NSView) { insertArrangedSubview(view, at: arrangedSubviews.count) }
    open func insertArrangedSubview(_ view: NSView, at index: Int) {
        arrangedSubviews.removeAll { $0 === view }
        arrangedSubviews.insert(view, at: min(index, arrangedSubviews.count))
        view.translatesAutoresizingMaskIntoConstraints = false
        if view.superview !== self { addSubview(view) }
        arrangementChanged()
    }
    open func removeArrangedSubview(_ view: NSView) { arrangedSubviews.removeAll { $0 === view }; arrangementChanged() }
    open override func willRemoveSubview(_ subview: NSView) { if arrangedSubviews.contains(where: { $0 === subview }) { arrangedSubviews.removeAll { $0 === subview }; arrangementChanged() } }
    open func addView(_ view: NSView, in g: Gravity) { gravity[ObjectIdentifier(view)] = g; insertArrangedSubview(view, at: insertionIndex(for: g)) }
    open func insertView(_ view: NSView, at index: Int, in g: Gravity) { gravity[ObjectIdentifier(view)] = g; insertArrangedSubview(view, at: insertionIndex(for: g) - views(in: g).count + index) }
    open func setViews(_ views: [NSView], in g: Gravity) {
        for v in self.views(in: g) { removeArrangedSubview(v); v.removeFromSuperview() }
        for v in views { addView(v, in: g) }
    }
    open func views(in g: Gravity) -> [NSView] { arrangedSubviews.filter { (gravity[ObjectIdentifier($0)] ?? .leading) == g } }
    open var views: [NSView] { arrangedSubviews }
    open var detachedViews: [NSView] { arrangedSubviews.filter(\.isHidden) }
    private func insertionIndex(for g: Gravity) -> Int {
        (arrangedSubviews.lastIndex { (gravity[ObjectIdentifier($0)] ?? .leading).rawValue <= g.rawValue } ?? -1) + 1
    }
    open func setCustomSpacing(_ s: CGFloat, after view: NSView) { custom[ObjectIdentifier(view)] = s; arrangementChanged() }
    open func customSpacing(after view: NSView) -> CGFloat { custom[ObjectIdentifier(view)] ?? NSStackView.useDefaultSpacing }
    open func setHuggingPriority(_ p: NSLayoutConstraint.Priority, for o: NSLayoutConstraint.Orientation) {
        if o == .horizontal { huggingStack.0 = p.rawValue } else { huggingStack.1 = p.rawValue }
        arrangementChanged()
    }
    open func huggingPriority(for o: NSLayoutConstraint.Orientation) -> NSLayoutConstraint.Priority { .init(o == .horizontal ? huggingStack.0 : huggingStack.1) }
    open func setClippingResistancePriority(_ p: NSLayoutConstraint.Priority, for o: NSLayoutConstraint.Orientation) {
        if o == .horizontal { clipping.0 = p.rawValue } else { clipping.1 = p.rawValue }
        arrangementChanged()
    }
    open func clippingResistancePriority(for o: NSLayoutConstraint.Orientation) -> NSLayoutConstraint.Priority { .init(o == .horizontal ? clipping.0 : clipping.1) }
    open func setVisibilityPriority(_ p: VisibilityPriority, for view: NSView) {}
    open func visibilityPriority(for view: NSView) -> VisibilityPriority { .mustHold }

    private func arrangementChanged() { signature = []; constraintsChanged(); needsLayout = true }

    /// Makes the stack's constraints anew when what they depend on changed.
    override func prepareForLayout() {
        let shown = arrangedSubviews.filter { !$0.isHidden || !detachesHiddenViews }
        var sig: [AnyHashable] = shown.map { AnyHashable(ObjectIdentifier($0)) }
        let settings: [AnyHashable] = [orientation.rawValue, alignment.rawValue, distribution.rawValue, spacing, edgeInsets.top, edgeInsets.left, edgeInsets.bottom, edgeInsets.right,
                                       huggingStack.0, huggingStack.1, clipping.0, clipping.1]
        sig += settings
        sig += custom.map { "\($0.key.hashValue):\($0.value)" }.sorted().map { AnyHashable($0) }
        guard sig != signature else { return }
        signature = sig
        for c in made { removeConstraint(c) }
        for g in guides { removeLayoutGuide(g) }
        made = []; guides = []
        guard !shown.isEmpty else {
            add(widthAnchor.constraint(equalToConstant: edgeInsets.left + edgeInsets.right), huggingStack.0)
            add(heightAnchor.constraint(equalToConstant: edgeInsets.top + edgeInsets.bottom), huggingStack.1)
            return
        }
        let horizontal = orientation == .horizontal
        func lead(_ v: NSView) -> AnyAnchor { horizontal ? v.leadingAnchor.erased : v.topAnchor.erased }
        func trail(_ v: NSView) -> AnyAnchor { horizontal ? v.trailingAnchor.erased : v.bottomAnchor.erased }
        let startInset = horizontal ? edgeInsets.left : edgeInsets.top, endInset = horizontal ? edgeInsets.right : edgeInsets.bottom
        let mainHug = horizontal ? huggingStack.0 : huggingStack.1, crossHug = horizontal ? huggingStack.1 : huggingStack.0

        // Along the stack.
        let gravityAreas = distribution == .gravityAreas
        add(lead(shown[0]).constraint(equalTo: lead(self), constant: startInset), 1000)
        for (a, b) in zip(shown, shown.dropFirst()) {
            var gap = custom[ObjectIdentifier(a)] ?? spacing
            if gap == NSStackView.useDefaultSpacing { gap = 8 }
            switch distribution {
            case .equalSpacing, .equalCentering:
                let g = NSLayoutGuide(); addLayoutGuide(g); guides.append(g)
                let guideLead = horizontal ? g.leadingAnchor.erased : g.topAnchor.erased
                let guideTrail = horizontal ? g.trailingAnchor.erased : g.bottomAnchor.erased
                add(guideLead.constraint(equalTo: trail(a)), 1000)
                add(lead(b).constraint(equalTo: guideTrail), 1000)
                let size = horizontal ? g.widthAnchor : g.heightAnchor
                add(size.constraint(greaterThanOrEqualToConstant: gap), 1000)
                if let first = guides.first, first !== g { add(size.constraint(equalTo: horizontal ? first.widthAnchor : first.heightAnchor), 1000) }
                add(horizontal ? g.topAnchor.constraint(equalTo: topAnchor) : g.leadingAnchor.constraint(equalTo: leadingAnchor), 1000)
                add(horizontal ? g.heightAnchor.constraint(equalToConstant: 0) : g.widthAnchor.constraint(equalToConstant: 0), 1000)
            case .gravityAreas:
                let ga = gravity[ObjectIdentifier(a)] ?? .leading, gb = gravity[ObjectIdentifier(b)] ?? .leading
                if ga != gb {
                    add(lead(b).constraint(greaterThanOrEqualTo: trail(a), constant: gap), 1000)
                    add(lead(b).constraint(equalTo: trail(a), constant: gap), 240)
                } else {
                    add(lead(b).constraint(equalTo: trail(a), constant: gap), 1000)
                }
            default:
                add(lead(b).constraint(equalTo: trail(a), constant: gap), 1000)
            }
        }
        if gravityAreas {
            add(trail(self).constraint(greaterThanOrEqualTo: trail(shown.last!), constant: endInset), 1000)
            add(trail(self).constraint(equalTo: trail(shown.last!), constant: endInset), mainHug)
            // Views in the middle and at the end keep to their part of the stack.
            if shown.contains(where: { (gravity[ObjectIdentifier($0)] ?? .leading) == .trailing }) {
                add(trail(self).constraint(equalTo: trail(shown.last!), constant: endInset), 999)
            }
        } else {
            add(trail(self).constraint(equalTo: trail(shown.last!), constant: endInset), 1000)
        }
        if distribution == .fillEqually {
            for v in shown.dropFirst() { add((horizontal ? v.widthAnchor : v.heightAnchor).constraint(equalTo: horizontal ? shown[0].widthAnchor : shown[0].heightAnchor), 1000) }
        }
        if distribution == .fillProportionally {
            let sizes = shown.map { horizontal ? $0.intrinsicContentSize.width : $0.intrinsicContentSize.height }
            if let base = sizes.first, base > 0, sizes.allSatisfy({ $0 > 0 }) {
                for (v, s) in zip(shown.dropFirst(), sizes.dropFirst()) {
                    add((horizontal ? v.widthAnchor : v.heightAnchor).constraint(equalTo: horizontal ? shown[0].widthAnchor : shown[0].heightAnchor, multiplier: s / base), 500)
                }
            }
        }

        // Across the stack.
        let crossStart = horizontal ? edgeInsets.top : edgeInsets.left, crossEnd = horizontal ? edgeInsets.bottom : edgeInsets.right
        for v in shown {
            let top = horizontal ? v.topAnchor : nil, bottom = horizontal ? v.bottomAnchor : nil
            if horizontal {
                add(top!.constraint(greaterThanOrEqualTo: topAnchor, constant: crossStart), 1000)
                add(bottomAnchor.constraint(greaterThanOrEqualTo: bottom!, constant: crossEnd), 1000)
                switch alignment {
                case .top: add(v.topAnchor.constraint(equalTo: topAnchor, constant: crossStart), 1000)
                case .bottom: add(v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -crossEnd), 1000)
                case .height: add(v.topAnchor.constraint(equalTo: topAnchor, constant: crossStart), 1000); add(v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -crossEnd), 1000)
                case .firstBaseline, .lastBaseline:
                    if v !== shown[0] { add((alignment == .firstBaseline ? v.firstBaselineAnchor : v.lastBaselineAnchor).constraint(equalTo: alignment == .firstBaseline ? shown[0].firstBaselineAnchor : shown[0].lastBaselineAnchor), 1000) }
                    add(v.topAnchor.constraint(equalTo: topAnchor, constant: crossStart), 240)
                default: add(v.centerYAnchor.constraint(equalTo: centerYAnchor, constant: (crossStart - crossEnd) / 2), 1000)
                }
                add(v.topAnchor.constraint(equalTo: topAnchor, constant: crossStart), crossHug)
                add(bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: crossEnd), crossHug - 1)
            } else {
                add(v.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: crossStart), 1000)
                add(trailingAnchor.constraint(greaterThanOrEqualTo: v.trailingAnchor, constant: crossEnd), 1000)
                switch alignment {
                case .leading, .left: add(v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: crossStart), 1000)
                case .trailing, .right: add(v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -crossEnd), 1000)
                case .width: add(v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: crossStart), 1000); add(v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -crossEnd), 1000)
                default: add(v.centerXAnchor.constraint(equalTo: centerXAnchor, constant: (crossStart - crossEnd) / 2), 1000)
                }
                add(v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: crossStart), crossHug)
                add(trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: crossEnd), crossHug - 1)
            }
        }
    }
    private func add(_ c: NSLayoutConstraint, _ priority: Float) {
        c.priority = .init(min(1000, max(1, priority)))
        c.identifier = "NSStackView"
        addConstraint(c)
        made.append(c)
    }
}
