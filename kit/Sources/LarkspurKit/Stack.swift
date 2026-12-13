/// Places views next to or below one another, at their natural sizes. Rows run
/// from right to left where the language does.
public final class Stack: View {
    public enum Axis: Sendable { case horizontal, vertical }
    /// Where views lie across the direction of the stack.
    public enum Alignment: Sendable { case fill, leading, center, trailing }

    public let axis: Axis
    public var spacing: Double { didSet { setNeedsLayout() } }
    public var insets: Insets { didSet { setNeedsLayout() } }
    public var alignment: Alignment { didSet { setNeedsLayout() } }
    /// Takes up the room that is left over.
    private var flexible: Set<ObjectIdentifier> = []
    private var gaps: [ObjectIdentifier: Double] = [:]

    public init(_ axis: Axis, spacing: Double = 8, insets: Insets = Insets(), alignment: Alignment? = nil, _ views: [View] = []) {
        self.axis = axis; self.spacing = spacing; self.insets = insets
        self.alignment = alignment ?? (axis == .vertical ? .fill : .center)
        super.init()
        for view in views { addSubview(view) }
    }

    /// This view gets the room that is left over, or shares it with others.
    @discardableResult
    public func stretching(_ view: View) -> Stack { flexible.insert(ObjectIdentifier(view)); setNeedsLayout(); return self }
    /// A different distance after one view.
    @discardableResult
    public func spacing(_ gap: Double, after view: View, if applies: Bool = true) -> Stack {
        if applies { gaps[ObjectIdentifier(view)] = gap; setNeedsLayout() }
        return self
    }

    private var shown: [View] { subviews.filter { !$0.isHidden } }
    private func stretches(_ view: View) -> Bool { view is Spacer || flexible.contains(ObjectIdentifier(view)) }
    private func gap(after view: View) -> Double { gaps[ObjectIdentifier(view)] ?? spacing }
    private func totalGap(_ views: [View]) -> Double { views.dropLast().reduce(0) { $0 + gap(after: $1) } }

    private func sizes(_ views: [View], _ width: Double?) -> [Size] {
        if axis == .vertical { return views.map { $0.naturalSize(forWidth: width) } }
        var sizes = views.map { $0.naturalSize(forWidth: nil) }
        // Text that wraps needs to know how wide its column is.
        if let width {
            let fixed = zip(views, sizes).reduce(totalGap(views)) { $0 + (stretches($1.0) ? 0 : $1.1.width) }
            let count = views.filter(stretches).count
            for (i, view) in views.enumerated() where stretches(view) { sizes[i] = view.naturalSize(forWidth: max(0, width - fixed) / Double(count)) }
        }
        return sizes
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let views = shown, sizes = sizes(views, width.map { $0 - insets.left - insets.right })
        let gaps = totalGap(views)
        let across = insets.left + insets.right, down = insets.top + insets.bottom
        if axis == .vertical {
            return Size(width ?? (sizes.map(\.width).max() ?? 0) + across, sizes.reduce(gaps) { $0 + $1.height } + down)
        }
        return Size(sizes.reduce(gaps) { $0 + $1.width } + across, (sizes.map(\.height).max() ?? 0) + down)
    }

    public override func layout() {
        let views = shown, inner = Size(bounds.width - insets.left - insets.right, bounds.height - insets.top - insets.bottom)
        let sizes = sizes(views, inner.width)
        let vertical = axis == .vertical, rtl = Theme.isRightToLeft
        let used = zip(views, sizes).reduce(totalGap(views)) { $0 + (stretches($1.0) ? 0 : vertical ? $1.1.height : $1.1.width) }
        let room = max(0, (vertical ? inner.height : inner.width) - used) / Double(max(1, views.filter(stretches).count))
        var at = 0.0
        for (view, size) in zip(views, sizes) {
            let length = stretches(view) ? room : vertical ? size.height : size.width
            let whole = vertical ? inner.width : inner.height, natural = vertical ? size.width : size.height
            let thick = alignment == .fill ? whole : min(natural, whole)
            let cross = switch alignment {
                case .fill, .leading: 0.0
                case .center: ((whole - thick) / 2).rounded()
                case .trailing: whole - thick
            }
            if vertical {
                view.frame = Rect(insets.left + (rtl ? inner.width - cross - thick : cross), insets.top + at, thick, length)
            } else {
                view.frame = Rect(insets.left + (rtl ? inner.width - at - length : at), insets.top + cross, length, thick)
            }
            at += length + gap(after: view)
        }
    }
}

/// Pushes what comes after it in a stack to the other end.
public final class Spacer: View {
    public init() { super.init() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(0, 0) }
}

/// Gives a view in a stack a size of its own.
public final class Sized: View {
    private let inner: View, wanted: Size
    public init(_ inner: View, _ size: Size) { (self.inner, wanted) = (inner, size); super.init(); addSubview(inner) }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { wanted }
    public override func layout() { inner.frame = bounds }
}

/// Fills the view it is in.
public final class Filling: View {
    public let inner: View
    public init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    public override func layout() {
        if let superview { frame = superview.bounds }
        inner.frame = bounds
    }
}
