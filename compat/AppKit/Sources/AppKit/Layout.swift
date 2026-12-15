import Foundation

/// Something constraints can refer to: a view or a layout guide.
protocol LayoutItem: AnyObject {
    var layoutVars: LayoutVars { get }
    var layoutOwner: NSView? { get }
}
/// Where an item is, in the coordinates of its window with y going down.
final class LayoutVars {
    let x, y, w, h: LayoutSolver.Variable
    init(_ name: String) {
        x = .init(name + ".x"); y = .init(name + ".y"); w = .init(name + ".w"); h = .init(name + ".h")
    }
}

open class NSLayoutConstraint: NSObject, @unchecked Sendable {
    public enum Attribute: Int, Sendable {
        case left = 1, right, top, bottom, leading, trailing, width, height, centerX, centerY, lastBaseline, firstBaseline = 12
        case notAnAttribute = 0
        public static var baseline: Attribute { .lastBaseline }
    }
    public enum Relation: Int, Sendable { case lessThanOrEqual = -1, equal = 0, greaterThanOrEqual = 1 }
    public enum Orientation: Int, Sendable { case horizontal, vertical }
    public struct Priority: RawRepresentable, Hashable, Comparable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, Sendable {
        public var rawValue: Float
        public init(rawValue: Float) { self.rawValue = rawValue }
        public init(_ v: Float) { rawValue = v }
        public init(floatLiteral v: Float) { rawValue = v }
        public init(integerLiteral v: Int) { rawValue = Float(v) }
        public static let required = Priority(1000), defaultHigh = Priority(750), defaultLow = Priority(250)
        public static let dragThatCanResizeWindow = Priority(510), windowSizeStayPut = Priority(500), dragThatCannotResizeWindow = Priority(490)
        public static let fittingSizeCompression = Priority(50)
        public static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
        public static func + (a: Priority, b: Float) -> Priority { Priority(a.rawValue + b) }
        public static func - (a: Priority, b: Float) -> Priority { Priority(a.rawValue - b) }
    }
    public struct FormatOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let alignAllLeft = FormatOptions(rawValue: 1 << 1), alignAllRight = FormatOptions(rawValue: 1 << 2)
        public static let alignAllTop = FormatOptions(rawValue: 1 << 3), alignAllBottom = FormatOptions(rawValue: 1 << 4)
        public static let alignAllLeading = FormatOptions(rawValue: 1 << 5), alignAllTrailing = FormatOptions(rawValue: 1 << 6)
        public static let alignAllCenterX = FormatOptions(rawValue: 1 << 9), alignAllCenterY = FormatOptions(rawValue: 1 << 10)
        public static let alignAllLastBaseline = FormatOptions(rawValue: 1 << 11), alignAllFirstBaseline = FormatOptions(rawValue: 1 << 12)
        public static let directionLeadingToTrailing: FormatOptions = [], directionLeftToRight = FormatOptions(rawValue: 1 << 16)
        public static let directionRightToLeft = FormatOptions(rawValue: 2 << 16)
    }

    public private(set) weak var firstItem: AnyObject?
    public private(set) weak var secondItem: AnyObject?
    public let firstAttribute: Attribute, secondAttribute: Attribute
    public let relation: Relation
    public let multiplier: CGFloat
    open var constant: CGFloat { didSet { if constant != oldValue { changed() } } }
    open var priority: Priority = .required { didSet { if priority != oldValue { changed() } } }
    open var identifier: String?
    open var shouldBeArchived = false
    public var firstAnchor: NSLayoutAnchor<AnyObject> { NSLayoutAnchor(firstItem as! LayoutItem, firstAttribute) }
    public var secondAnchor: NSLayoutAnchor<AnyObject>? { secondItem.map { NSLayoutAnchor($0 as! LayoutItem, secondAttribute) } }
    /// The view it is kept in while active.
    weak var holder: NSView?

    public init(item view1: Any, attribute attr1: Attribute, relatedBy relation: Relation, toItem view2: Any?, attribute attr2: Attribute,
                multiplier: CGFloat, constant c: CGFloat) {
        firstItem = view1 as AnyObject
        secondItem = view2 as AnyObject?
        (firstAttribute, secondAttribute, self.relation, self.multiplier, constant) = (attr1, view2 == nil ? .notAnAttribute : attr2, relation, multiplier, c)
        super.init()
    }
    public convenience init(item: Any, attribute: Attribute, relatedBy: Relation, toItem: Any?, attribute a2: Attribute, multiplier: CGFloat = 1, constant: CGFloat = 0, priority: Priority) {
        self.init(item: item, attribute: attribute, relatedBy: relatedBy, toItem: toItem, attribute: a2, multiplier: multiplier, constant: constant)
        self.priority = priority
    }

    open var isActive: Bool {
        get { holder != nil }
        set {
            if newValue == isActive { return }
            if newValue {
                guard let view = commonView() else { return }
                view.addConstraint(self)
            } else {
                holder?.removeConstraint(self)
            }
        }
    }
    public class func activate(_ constraints: [NSLayoutConstraint]) { for c in constraints { c.isActive = true } }
    public class func deactivate(_ constraints: [NSLayoutConstraint]) { for c in constraints { c.isActive = false } }

    private func changed() { holder?.constraintsChanged() }

    /// The nearest view that holds both items.
    func commonView() -> NSView? {
        let a = (firstItem as? LayoutItem)?.layoutOwner
        guard let b = (secondItem as? LayoutItem)?.layoutOwner else { return (firstItem is NSView) ? a : a }
        guard let a else { return b }
        var ancestors = Set<ObjectIdentifier>()
        var v: NSView? = a
        while let current = v { ancestors.insert(ObjectIdentifier(current)); v = current.superview }
        v = b
        while let current = v { if ancestors.contains(ObjectIdentifier(current)) { return current }; v = current.superview }
        return nil
    }

    open override var description: String {
        func name(_ o: AnyObject?) -> String { o.map { "\(type(of: $0)):\(Unmanaged.passUnretained($0).toOpaque())" } ?? "nil" }
        let r = relation == .equal ? "==" : relation == .lessThanOrEqual ? "<=" : ">="
        return "<NSLayoutConstraint \(name(firstItem)).\(firstAttribute) \(r) \(name(secondItem)).\(secondAttribute) * \(multiplier) + \(constant) @\(priority.rawValue)\(identifier.map { " '\($0)'" } ?? "")>"
    }

    // MARK: The visual format language

    /// Constraints from a description such as `H:|-[label]-8-[field(>=100)]-|`.
    public class func constraints(withVisualFormat format: String, options: FormatOptions = [], metrics: [String: Any]? = nil,
                                  views: [String: Any]) -> [NSLayoutConstraint] {
        do { return try VisualFormat(format, options, metrics ?? [:], views).parse() } catch {
            NSLog("Unable to parse constraint format: \(error) in \(format)")
            return []
        }
    }
}

extension NSLayoutConstraint.Attribute: CustomStringConvertible {
    public var description: String {
        switch self {
        case .left: "left"; case .right: "right"; case .top: "top"; case .bottom: "bottom"; case .leading: "leading"; case .trailing: "trailing"
        case .width: "width"; case .height: "height"; case .centerX: "centerX"; case .centerY: "centerY"; case .lastBaseline: "lastBaseline"
        case .firstBaseline: "firstBaseline"; case .notAnAttribute: "notAnAttribute"
        }
    }
}

// MARK: Anchors

open class NSLayoutAnchor<AnchorType: AnyObject>: NSObject, @unchecked Sendable {
    unowned let item: LayoutItem
    let attribute: NSLayoutConstraint.Attribute
    init(_ item: LayoutItem, _ attribute: NSLayoutConstraint.Attribute) { (self.item, self.attribute) = (item, attribute) }
    public var name: String { attribute.description }
    public var item_: AnyObject { item }

    func make(_ r: NSLayoutConstraint.Relation, _ other: NSLayoutAnchor?, _ m: CGFloat = 1, _ c: CGFloat) -> NSLayoutConstraint {
        NSLayoutConstraint(item: item, attribute: attribute, relatedBy: r, toItem: other?.item, attribute: other?.attribute ?? .notAnAttribute, multiplier: m, constant: c)
    }
    public func constraint(equalTo anchor: NSLayoutAnchor<AnchorType>) -> NSLayoutConstraint { make(.equal, anchor, 1, 0) }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, 1, 0) }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, 1, 0) }
    public func constraint(equalTo anchor: NSLayoutAnchor<AnchorType>, constant c: CGFloat) -> NSLayoutConstraint { make(.equal, anchor, 1, c) }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>, constant c: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, 1, c) }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>, constant c: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, 1, c) }
}
/// An anchor of any axis, for AppKit's own code that picks the axis at run time.
struct AnyAnchor {
    unowned let item: LayoutItem
    let attribute: NSLayoutConstraint.Attribute
    private func make(_ r: NSLayoutConstraint.Relation, _ o: AnyAnchor, _ c: CGFloat) -> NSLayoutConstraint {
        NSLayoutConstraint(item: item, attribute: attribute, relatedBy: r, toItem: o.item, attribute: o.attribute, multiplier: 1, constant: c)
    }
    func constraint(equalTo o: AnyAnchor, constant c: CGFloat = 0) -> NSLayoutConstraint { make(.equal, o, c) }
    func constraint(greaterThanOrEqualTo o: AnyAnchor, constant c: CGFloat = 0) -> NSLayoutConstraint { make(.greaterThanOrEqual, o, c) }
    func constraint(lessThanOrEqualTo o: AnyAnchor, constant c: CGFloat = 0) -> NSLayoutConstraint { make(.lessThanOrEqual, o, c) }
}
extension NSLayoutAnchor {
    var erased: AnyAnchor { AnyAnchor(item: item, attribute: attribute) }
}
public final class NSLayoutXAxisAnchor: NSLayoutAnchor<NSLayoutXAxisAnchor>, @unchecked Sendable {
    public func anchorWithOffset(to other: NSLayoutXAxisAnchor) -> NSLayoutDimension { NSLayoutDimension(span: (other.erased, erased)) }
    public func constraint(equalToSystemSpacingAfter anchor: NSLayoutXAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.equal, anchor, 1, 8 * m) }
    public func constraint(greaterThanOrEqualToSystemSpacingAfter anchor: NSLayoutXAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, 1, 8 * m) }
    public func constraint(lessThanOrEqualToSystemSpacingAfter anchor: NSLayoutXAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, 1, 8 * m) }
}
public final class NSLayoutYAxisAnchor: NSLayoutAnchor<NSLayoutYAxisAnchor>, @unchecked Sendable {
    public func anchorWithOffset(to other: NSLayoutYAxisAnchor) -> NSLayoutDimension { NSLayoutDimension(span: (other.erased, erased)) }
    public func constraint(equalToSystemSpacingBelow anchor: NSLayoutYAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.equal, anchor, 1, 8 * m) }
    public func constraint(greaterThanOrEqualToSystemSpacingBelow anchor: NSLayoutYAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, 1, 8 * m) }
    public func constraint(lessThanOrEqualToSystemSpacingBelow anchor: NSLayoutYAxisAnchor, multiplier m: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, 1, 8 * m) }
}
public final class NSLayoutDimension: NSLayoutAnchor<NSLayoutDimension>, @unchecked Sendable {
    /// For the distance between two anchors, which has no item of its own: kept as a guide.
    convenience init(span: (AnyAnchor, AnyAnchor)) {
        let guide = SpanGuide(span.0, span.1)
        self.init(guide, .width)
    }
    public func constraint(equalToConstant c: CGFloat) -> NSLayoutConstraint { make(.equal, nil, 0, c) }
    public func constraint(greaterThanOrEqualToConstant c: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, nil, 0, c) }
    public func constraint(lessThanOrEqualToConstant c: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, nil, 0, c) }
    public func constraint(equalTo anchor: NSLayoutDimension, multiplier m: CGFloat) -> NSLayoutConstraint { make(.equal, anchor, m, 0) }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutDimension, multiplier m: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, m, 0) }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutDimension, multiplier m: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, m, 0) }
    public func constraint(equalTo anchor: NSLayoutDimension, multiplier m: CGFloat, constant c: CGFloat) -> NSLayoutConstraint { make(.equal, anchor, m, c) }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutDimension, multiplier m: CGFloat, constant c: CGFloat) -> NSLayoutConstraint { make(.greaterThanOrEqual, anchor, m, c) }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutDimension, multiplier m: CGFloat, constant c: CGFloat) -> NSLayoutConstraint { make(.lessThanOrEqual, anchor, m, c) }
}

/// The distance between two anchors, made by `anchorWithOffset(to:)`.
final class SpanGuide: LayoutItem {
    let from: AnyAnchor, to: AnyAnchor
    let layoutVars = LayoutVars("span")
    init(_ from: AnyAnchor, _ to: AnyAnchor) { (self.from, self.to) = (from, to); SpanGuide.kept.append(self) }
    var layoutOwner: NSView? { from.item.layoutOwner }
    nonisolated(unsafe) static var kept: [SpanGuide] = []
}

/// A rectangle that takes part in layout without being a view.
open class NSLayoutGuide: NSObject, NSUserInterfaceItemIdentification, LayoutItem, @unchecked Sendable {
    open weak var owningView: NSView? { didSet { owningView?.constraintsChanged() } }
    open var identifier: NSUserInterfaceItemIdentifier? = NSUserInterfaceItemIdentifier("")
    let layoutVars = LayoutVars("guide")
    var layoutOwner: NSView? { owningView }
    /// Set for guides that a view keeps at its edges, such as its margins.
    var edges: NSEdgeInsets?
    public override init() { super.init() }
    public var frame: NSRect {
        guard let v = owningView else { return .zero }
        if let e = edges { return NSRect(x: e.left, y: v.isFlipped ? e.top : e.bottom, width: v.bounds.width - e.left - e.right, height: v.bounds.height - e.top - e.bottom) }
        let origin = v.layoutOrigin
        let r = CGRect(x: layoutVars.x.value - origin.x, y: layoutVars.y.value - origin.y, width: layoutVars.w.value, height: layoutVars.h.value)
        return v.isFlipped ? r : NSRect(x: r.minX, y: v.bounds.height - r.maxY, width: r.width, height: r.height)
    }
    public var leadingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .leading) }
    public var trailingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .trailing) }
    public var leftAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .bottom) }
    public var widthAnchor: NSLayoutDimension { NSLayoutDimension(self, .width) }
    public var heightAnchor: NSLayoutDimension { NSLayoutDimension(self, .height) }
    public var centerXAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .centerY) }
    public var hasAmbiguousLayout: Bool { false }
    public func constraintsAffectingLayout(for o: NSLayoutConstraint.Orientation) -> [NSLayoutConstraint] { [] }
}

// MARK: The engine

/// Solves the constraints of one window, or of a view alone to find its fitting size.
final class LayoutEngine {
    let solver = LayoutSolver()
    private var installed: [ObjectIdentifier: (key: Key, made: [LayoutSolver.Constraint])] = [:]
    /// What a solver constraint came from, to tell when it must be made anew.
    struct Key: Equatable { var constant: CGFloat, priority: Float, extra: [Double] }
    private var editing: Set<ObjectIdentifier> = []

    /// Brings the solver up to date with the views under `root`, solves, and sets their frames.
    /// `size` holds the root to a size at a strength, or leaves it free (for fitting sizes).
    func solve(root: NSView, size: CGSize?, strength: Float, apply: Bool = true) {
        var wanted: [ObjectIdentifier: (Key, () -> [LayoutSolver.Constraint])] = [:]
        var views: [NSView] = []
        func walk(_ v: NSView) {
            guard !v.isHiddenOrCollapsedForLayout else { return }
            v.prepareForLayout()
            views.append(v)
            for s in v.subviews { walk(s) }
        }
        walk(root)
        let inTree = Set(views.map(ObjectIdentifier.init))
        var used = Set<ObjectIdentifier>()   // Views that constraints refer to.
        var guides: [NSLayoutGuide] = []

        // Constraints the views hold.
        for v in views {
            guides += v.layoutGuides
            for c in v.constraints {
                guard let a = c.firstItem as? LayoutItem else { continue }
                let b = c.secondItem as? LayoutItem
                guard let ao = a.layoutOwner, inTree.contains(ObjectIdentifier(ao)) else { continue }
                if let b, let bo = b.layoutOwner, !inTree.contains(ObjectIdentifier(bo)) { continue }
                if let av = a as? NSView { used.insert(ObjectIdentifier(av)) }
                if let bv = b as? NSView { used.insert(ObjectIdentifier(bv)) }
                let key = Key(constant: c.constant, priority: c.priority.rawValue, extra: [Double(Self.baselineOffset(a, c.firstAttribute)), Double(b.map { Self.baselineOffset($0, c.secondAttribute) } ?? 0)])
                wanted[ObjectIdentifier(c)] = (key, { [Self.make(c)] })
            }
        }
        for g in SpanGuide.kept where g.layoutOwner.map({ inTree.contains(ObjectIdentifier($0)) }) ?? false {
            wanted[ObjectIdentifier(g)] = (Key(constant: 0, priority: 1000, extra: []), {
                let e = LayoutSolver.Expression([(g.layoutVars.w, 1)] + Self.terms(g.to.item, g.to.attribute, -1) + Self.terms(g.from.item, g.from.attribute, 1),
                                                -Double(Self.baselineOffset(g.to.item, g.to.attribute) - Self.baselineOffset(g.from.item, g.from.attribute)))
                return [LayoutSolver.Constraint(e, .equal, LayoutSolver.required)]
            })
        }
        // Guides at a view's edges.
        for g in guides {
            guard let v = g.owningView else { continue }
            if let e = g.edges {
                let key = Key(constant: 0, priority: 1000, extra: [Double(e.top), Double(e.left), Double(e.bottom), Double(e.right)])
                wanted[ObjectIdentifier(g)] = (key, {
                    let (gv, vv) = (g.layoutVars, v.layoutVars)
                    return [
                        LayoutSolver.Constraint(.init([(gv.x, 1), (vv.x, -1)], -Double(e.left)), .equal, LayoutSolver.required),
                        LayoutSolver.Constraint(.init([(gv.y, 1), (vv.y, -1)], -Double(e.top)), .equal, LayoutSolver.required),
                        LayoutSolver.Constraint(.init([(gv.w, 1), (vv.w, -1)], Double(e.left + e.right)), .equal, LayoutSolver.required),
                        LayoutSolver.Constraint(.init([(gv.h, 1), (vv.h, -1)], Double(e.top + e.bottom)), .equal, LayoutSolver.required),
                    ]
                })
            }
            used.insert(ObjectIdentifier(v))
        }
        // Views that constraints place, and the views around them whose frames are fixed.
        var placed = Set<ObjectIdentifier>()
        for v in views where v !== root && !v.translatesAutoresizingMaskIntoConstraints { placed.insert(ObjectIdentifier(v)) }
        var needed = used.union(placed)
        for v in views where needed.contains(ObjectIdentifier(v)) {
            var s = v.superview
            while let current = s, current !== root.superview { needed.insert(ObjectIdentifier(current)); if current === root { break }; s = current.superview }
        }
        needed.insert(ObjectIdentifier(root))
        for v in views where needed.contains(ObjectIdentifier(v)) {
            let id = ObjectIdentifier(v)
            let vars = v.layoutVars
            let nonNegative = Key(constant: 0, priority: 1000, extra: [-1])
            wanted[ObjectIdentifier(vars.w)] = (nonNegative, {
                [LayoutSolver.Constraint(.init([(vars.w, 1)]), .greaterOrEqual, LayoutSolver.required), LayoutSolver.Constraint(.init([(vars.h, 1)]), .greaterOrEqual, LayoutSolver.required)]
            })
            if v === root {
                let key = Key(constant: 0, priority: 1000, extra: [-2])
                wanted[ObjectIdentifier(vars.x)] = (key, {
                    [LayoutSolver.Constraint(.init([(vars.x, 1)]), .equal, LayoutSolver.required), LayoutSolver.Constraint(.init([(vars.y, 1)]), .equal, LayoutSolver.required)]
                })
            } else if !placed.contains(id), let sup = v.superview {
                // A view placed by its frame stays where its frame puts it.
                let f = v.frame, sv = sup.layoutVars
                let top = sup.isFlipped ? f.minY - sup.bounds.minY : sup.bounds.maxY - f.maxY
                let left = f.minX - sup.bounds.minX
                let key = Key(constant: 0, priority: 1000, extra: [Double(left), Double(top), Double(f.width), Double(f.height)])
                wanted[ObjectIdentifier(vars.x)] = (key, {
                    [LayoutSolver.Constraint(.init([(vars.x, 1), (sv.x, -1)], -Double(left)), .equal, LayoutSolver.required),
                     LayoutSolver.Constraint(.init([(vars.y, 1), (sv.y, -1)], -Double(top)), .equal, LayoutSolver.required),
                     LayoutSolver.Constraint(.init([(vars.w, 1)], -Double(f.width)), .equal, LayoutSolver.required),
                     LayoutSolver.Constraint(.init([(vars.h, 1)], -Double(f.height)), .equal, LayoutSolver.required)]
                })
            }
            // What the view's content needs.
            if !v.translatesAutoresizingMaskIntoConstraints || v === root {
                let size = v.intrinsicContentSize
                let hug = (v.contentHuggingPriority(for: .horizontal).rawValue, v.contentHuggingPriority(for: .vertical).rawValue)
                let resist = (v.contentCompressionResistancePriority(for: .horizontal).rawValue, v.contentCompressionResistancePriority(for: .vertical).rawValue)
                let key = Key(constant: 0, priority: 0, extra: [Double(size.width), Double(size.height), Double(hug.0), Double(hug.1), Double(resist.0), Double(resist.1)])
                wanted[ObjectIdentifier(vars.h)] = (key, {
                    var made: [LayoutSolver.Constraint] = []
                    if size.width != NSView.noIntrinsicMetric {
                        made.append(.init(.init([(vars.w, 1)], -Double(size.width)), .lessOrEqual, LayoutSolver.strength(priority: hug.0)))
                        made.append(.init(.init([(vars.w, 1)], -Double(size.width)), .greaterOrEqual, LayoutSolver.strength(priority: resist.0)))
                    }
                    if size.height != NSView.noIntrinsicMetric {
                        made.append(.init(.init([(vars.h, 1)], -Double(size.height)), .lessOrEqual, LayoutSolver.strength(priority: hug.1)))
                        made.append(.init(.init([(vars.h, 1)], -Double(size.height)), .greaterOrEqual, LayoutSolver.strength(priority: resist.1)))
                    }
                    return made
                })
            }
        }

        // Bring the solver up to date.
        for (id, old) in installed where wanted[id] == nil || wanted[id]!.0 != old.key {
            for c in old.made { try? solver.remove(c) }
            installed[id] = nil
        }
        for (id, (key, make)) in wanted where installed[id] == nil {
            var made: [LayoutSolver.Constraint] = []
            for c in make() {
                do { try solver.add(c); made.append(c) } catch {
                    NSLog("Unable to simultaneously satisfy constraints; breaking one of them: \(Self.describe(id, views))")
                }
            }
            installed[id] = (key, made)
        }
        // The root's size.
        let rv = root.layoutVars
        for v in [rv.w, rv.h] {
            let id = ObjectIdentifier(v)
            if size == nil { if editing.contains(id) { try? solver.removeEdit(v); editing.remove(id) } ; continue }
            if !editing.contains(id) { try? solver.addEdit(v, strength: LayoutSolver.strength(priority: strength)); editing.insert(id) }
        }
        if let size {
            try? solver.suggest(rv.w, Double(size.width))
            try? solver.suggest(rv.h, Double(size.height))
        }
        solver.updateVariables()
        guard apply else { return }

        // Frames from the solution.
        for v in views where placed.contains(ObjectIdentifier(v)) {
            guard let sup = v.superview else { continue }
            let vars = v.layoutVars, sv = sup.layoutVars
            func px(_ d: Double) -> CGFloat { CGFloat((d * 2).rounded() / 2) }
            let left = px(vars.x.value - sv.x.value), top = px(vars.y.value - sv.y.value)
            let w = max(0, px(vars.x.value + vars.w.value) - px(vars.x.value)), h = max(0, px(vars.y.value + vars.h.value) - px(vars.y.value))
            let y = sup.isFlipped ? top + sup.bounds.minY : sup.bounds.maxY - top - h
            let frame = NSRect(x: left + sup.bounds.minX, y: y, width: w, height: h)
            if frame != v.frame { v.setFrameFromLayout(frame) }
        }
    }

    var rootSize: CGSize { .zero }

    static func describe(_ id: ObjectIdentifier, _ views: [NSView]) -> String {
        for v in views { for c in v.constraints where ObjectIdentifier(c) == id { return c.description } }
        return "a constraint of the system"
    }

    static func baselineOffset(_ item: LayoutItem, _ a: NSLayoutConstraint.Attribute) -> CGFloat {
        guard let v = item as? NSView else { return 0 }
        switch a {
        case .firstBaseline: return v.firstBaselineOffsetFromTop
        case .lastBaseline: return -v.lastBaselineOffsetFromBottom
        default: return 0
        }
    }
    /// The variables of an attribute, times `m`; the baseline offset is the constant's business.
    static func terms(_ item: LayoutItem, _ a: NSLayoutConstraint.Attribute, _ m: Double) -> [(LayoutSolver.Variable, Double)] {
        let v = item.layoutVars
        switch a {
        case .left, .leading: return [(v.x, m)]
        case .right, .trailing: return [(v.x, m), (v.w, m)]
        case .top, .firstBaseline: return [(v.y, m)]
        case .bottom, .lastBaseline: return [(v.y, m), (v.h, m)]
        case .width: return [(v.w, m)]
        case .height: return [(v.h, m)]
        case .centerX: return [(v.x, m), (v.w, m / 2)]
        case .centerY: return [(v.y, m), (v.h, m / 2)]
        case .notAnAttribute: return []
        }
    }
    static func make(_ c: NSLayoutConstraint) -> LayoutSolver.Constraint {
        let a = c.firstItem as! LayoutItem
        var terms = Self.terms(a, c.firstAttribute, 1)
        var constant = Double(baselineOffset(a, c.firstAttribute)) - Double(c.constant)
        if let b = c.secondItem as? LayoutItem {
            terms += Self.terms(b, c.secondAttribute, -Double(c.multiplier))
            constant -= Double(c.multiplier) * Double(baselineOffset(b, c.secondAttribute))
        }
        let relation: LayoutSolver.Relation = c.relation == .equal ? .equal : c.relation == .lessThanOrEqual ? .lessOrEqual : .greaterOrEqual
        return LayoutSolver.Constraint(.init(terms, constant), relation, LayoutSolver.strength(priority: c.priority.rawValue))
    }
}

// MARK: The visual format language

private struct VisualFormat {
    let format: String, options: NSLayoutConstraint.FormatOptions, metrics: [String: Any], views: [String: Any]
    init(_ f: String, _ o: NSLayoutConstraint.FormatOptions, _ m: [String: Any], _ v: [String: Any]) { (format, options, metrics, views) = (f, o, m, v) }
    struct Failure: Error, CustomStringConvertible { let description: String }

    struct Predicate { var relation = NSLayoutConstraint.Relation.equal; var constant: CGFloat?; var view: String?; var priority: Float = 1000 }

    func parse() throws -> [NSLayoutConstraint] {
        var s = Substring(format.filter { !$0.isWhitespace })
        var vertical = false
        if s.hasPrefix("V:") { vertical = true; s = s.dropFirst(2) } else if s.hasPrefix("H:") { s = s.dropFirst(2) }
        let (lead, trail, startAttr, endAttr, sizeAttr): (NSLayoutConstraint.Attribute, NSLayoutConstraint.Attribute, NSLayoutConstraint.Attribute, NSLayoutConstraint.Attribute, NSLayoutConstraint.Attribute) =
            vertical ? (.top, .bottom, .top, .bottom, .height) : (options.contains(.directionLeftToRight) ? .left : .leading, options.contains(.directionLeftToRight) ? .right : .trailing, .leading, .trailing, .width)
        _ = (startAttr, endAttr)
        var result: [NSLayoutConstraint] = []
        var previous: AnyObject?   // a view, or the superview marker
        var pending: [Predicate]?  // the connection after `previous`
        var superview: NSView?
        var viewsInOrder: [NSView] = []
        let superMarker = NSObject()

        func connect(_ a: AnyObject, _ b: AnyObject, _ preds: [Predicate]) throws {
            for p in preds {
                let gap = p.constant ?? 8
                let first: AnyObject, firstAttr: NSLayoutConstraint.Attribute, second: AnyObject, secondAttr: NSLayoutConstraint.Attribute
                if a === superMarker { guard let sv = superview ?? (b as? NSView)?.superview else { throw Failure(description: "no superview") }; superview = sv
                    (first, firstAttr, second, secondAttr) = (b, lead, sv, lead)
                } else if b === superMarker { guard let sv = superview ?? (a as? NSView)?.superview else { throw Failure(description: "no superview") }; superview = sv
                    (first, firstAttr, second, secondAttr) = (sv, trail, a, trail)
                } else { (first, firstAttr, second, secondAttr) = (b, lead, a, trail) }
                let c = NSLayoutConstraint(item: first, attribute: firstAttr, relatedBy: p.relation, toItem: second, attribute: secondAttr, multiplier: 1, constant: gap)
                c.priority = .init(p.priority)
                result.append(c)
            }
        }
        func number(_ token: Substring) throws -> CGFloat {
            if let d = Double(token) { return CGFloat(d) }
            if let m = metrics[String(token)] { return (m as? CGFloat) ?? (m as? Double).map { CGFloat($0) } ?? (m as? Int).map { CGFloat($0) } ?? (m as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0 }
            throw Failure(description: "unknown metric \(token)")
        }
        func predicates(_ text: Substring) throws -> [Predicate] {
            try text.split(separator: ",").map { part in
                var p = Predicate()
                var t = part
                if t.hasPrefix("==") { t = t.dropFirst(2) } else if t.hasPrefix(">=") { p.relation = .greaterThanOrEqual; t = t.dropFirst(2) }
                else if t.hasPrefix("<=") { p.relation = .lessThanOrEqual; t = t.dropFirst(2) }
                if let at = t.firstIndex(of: "@") { p.priority = Float(try number(t[t.index(after: at)...])); t = t[..<at] }
                if let d = Double(t) { p.constant = CGFloat(d) } else if metrics[String(t)] != nil { p.constant = try number(t) } else { p.view = String(t) }
                return p
            }
        }
        while !s.isEmpty {
            if s.first == "|" {
                s = s.dropFirst()
                if let prev = previous { try connect(prev, superMarker, pending ?? [Predicate(constant: 0)]) }
                previous = superMarker; pending = nil
            } else if s.first == "-" {
                s = s.dropFirst()
                if s.first == "[" || s.first == "|" { pending = [Predicate(constant: previous === superMarker || s.first == "|" ? 20 : 8)]; continue }
                var end = s.startIndex
                if s.first == "(" { end = s.firstIndex(of: ")")!; pending = try predicates(s[s.index(after: s.startIndex)..<end]); s = s[s.index(after: end)...] }
                else { end = s.firstIndex(of: "-") ?? s.endIndex; pending = try predicates(s[..<end]); s = s[end...] }
                guard s.first == "-" else { throw Failure(description: "expected -") }
                s = s.dropFirst()
            } else if s.first == "[" {
                guard let close = s.firstIndex(of: "]") else { throw Failure(description: "expected ]") }
                var inner = s[s.index(after: s.startIndex)..<close]
                s = s[s.index(after: close)...]
                var sizePreds: [Predicate] = []
                if let open = inner.firstIndex(of: "(") {
                    sizePreds = try predicates(inner[inner.index(after: open)..<inner.index(before: inner.endIndex)])
                    inner = inner[..<open]
                }
                guard let view = views[String(inner)] as? NSView else { throw Failure(description: "unknown view \(inner)") }
                for p in sizePreds {
                    let other = p.view.flatMap { views[$0] as? NSView }
                    let c = NSLayoutConstraint(item: view, attribute: sizeAttr, relatedBy: p.relation, toItem: other, attribute: other == nil ? .notAnAttribute : sizeAttr,
                                               multiplier: other == nil ? 0 : 1, constant: p.constant ?? 0)
                    c.priority = .init(p.priority)
                    result.append(c)
                }
                if let prev = previous { try connect(prev, view, pending ?? [Predicate(constant: 0)]) }
                previous = view; pending = nil
                viewsInOrder.append(view)
            } else {
                throw Failure(description: "unexpected \(s.first!)")
            }
        }
        // Alignment of all the views named.
        let aligns: [(NSLayoutConstraint.FormatOptions, NSLayoutConstraint.Attribute)] = [
            (.alignAllLeft, .left), (.alignAllRight, .right), (.alignAllTop, .top), (.alignAllBottom, .bottom), (.alignAllLeading, .leading),
            (.alignAllTrailing, .trailing), (.alignAllCenterX, .centerX), (.alignAllCenterY, .centerY), (.alignAllLastBaseline, .lastBaseline), (.alignAllFirstBaseline, .firstBaseline)]
        for (option, attr) in aligns where options.contains(option) {
            for pair in zip(viewsInOrder, viewsInOrder.dropFirst()) {
                result.append(NSLayoutConstraint(item: pair.1, attribute: attr, relatedBy: .equal, toItem: pair.0, attribute: attr, multiplier: 1, constant: 0))
            }
        }
        return result
    }
}
