@_exported import CoreGraphics

/// The look a view takes from its layer: background, border, rounded corners,
/// opacity, shadow and contents. Larkspur draws views itself, so a layer is a set of
/// properties that the view draws, not a separate surface.
open class CALayer: NSObject {
    /// Called when something that is drawn changed; AppKit redraws the view.
    public var changed: (() -> Void)?
    private func didChange() { changed?() }

    open var frame = CGRect.zero { didSet { didChange() } }
    open var bounds: CGRect { get { CGRect(origin: .zero, size: frame.size) } set { frame.size = newValue.size } }
    open var position: CGPoint { get { CGPoint(x: frame.midX, y: frame.midY) } set { frame.origin = CGPoint(x: newValue.x - frame.width / 2, y: newValue.y - frame.height / 2) } }
    open var anchorPoint = CGPoint(x: 0.5, y: 0.5)
    open var zPosition: CGFloat = 0
    open var backgroundColor: CGColor? { didSet { didChange() } }
    open var borderColor: CGColor? { didSet { didChange() } }
    open var borderWidth: CGFloat = 0 { didSet { didChange() } }
    open var cornerRadius: CGFloat = 0 { didSet { didChange() } }
    open var masksToBounds = false { didSet { didChange() } }
    open var opacity: Float = 1 { didSet { didChange() } }
    open var isHidden = false { didSet { didChange() } }
    open var shadowColor: CGColor? = CGColor(gray: 0, alpha: 1) { didSet { didChange() } }
    open var shadowOpacity: Float = 0 { didSet { didChange() } }
    open var shadowOffset = CGSize(width: 0, height: -3) { didSet { didChange() } }
    open var shadowRadius: CGFloat = 3 { didSet { didChange() } }
    open var shadowPath: CGPath?
    open var contents: Any? { didSet { didChange() } }
    open var contentsGravity: CALayerContentsGravity = .resize
    open var contentsScale: CGFloat = 1
    open var transform = CATransform3DIdentity
    open var affineTransform: CGAffineTransform = .identity
    open var name: String?
    open var delegate: AnyObject?
    open var needsDisplayOnBoundsChange = false
    open var isOpaque = false
    open var maskedCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    open var cornerCurve: CALayerCornerCurve = .circular
    open var mask: CALayer?
    open private(set) var sublayers: [CALayer]?
    open private(set) weak var superlayer: CALayer?
    open var actions: [String: Any]?
    private var animations: [String: CAAnimation] = [:]

    public override init() { super.init() }
    public init(layer: Any) { super.init() }

    open func addSublayer(_ layer: CALayer) { layer.superlayer = self; sublayers = (sublayers ?? []) + [layer]; didChange() }
    open func insertSublayer(_ layer: CALayer, at index: UInt32) {
        layer.superlayer = self
        var all = sublayers ?? []
        all.insert(layer, at: min(Int(index), all.count))
        sublayers = all
        didChange()
    }
    open func removeFromSuperlayer() { superlayer?.sublayers?.removeAll { $0 === self }; superlayer?.didChange(); superlayer = nil }
    open func setNeedsDisplay() { didChange() }
    open func setNeedsLayout() {}
    open func layoutIfNeeded() {}
    open func display() {}
    open func draw(in ctx: CGContext) {}
    open func render(in ctx: CGContext) { draw(in: ctx) }
    open func add(_ animation: CAAnimation, forKey key: String?) {
        animations[key ?? UUID().uuidString] = animation
        // Larkspur's windows animate on the window server; here the end value is taken at once.
        if let basic = animation as? CABasicAnimation, let path = basic.keyPath, let to = basic.toValue {
            CATransaction.whenDone { [weak self] in self?.apply(path, to) }
        }
        animation.delegate?.animationDidStart(animation)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, animation.duration)) { [weak self] in
            if let key { self?.animations[key] = nil }
            animation.delegate?.animationDidStop(animation, finished: true)
        }
    }
    private func apply(_ path: String, _ value: Any) {
        switch path {
        case "opacity": if let v = value as? Float { opacity = v } else if let v = value as? Double { opacity = Float(v) }
        case "backgroundColor": backgroundColor = (value as! CGColor?)
        case "cornerRadius": if let v = value as? CGFloat { cornerRadius = v }
        default: break
        }
    }
    open func animation(forKey key: String) -> CAAnimation? { animations[key] }
    open func removeAnimation(forKey key: String) { animations[key] = nil }
    open func removeAllAnimations() { animations = [:] }
    open var animationKeys: [String]? { animations.isEmpty ? nil : Array(animations.keys) }
    open func convert(_ p: CGPoint, to layer: CALayer?) -> CGPoint { p }
    open func convert(_ r: CGRect, to layer: CALayer?) -> CGRect { r }
    open func presentation() -> Self? { self }
}

public struct CALayerContentsGravity: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let center = CALayerContentsGravity(rawValue: "center"), resize = CALayerContentsGravity(rawValue: "resize")
    public static let resizeAspect = CALayerContentsGravity(rawValue: "resizeAspect"), resizeAspectFill = CALayerContentsGravity(rawValue: "resizeAspectFill")
    public static let top = CALayerContentsGravity(rawValue: "top"), bottom = CALayerContentsGravity(rawValue: "bottom")
}
public struct CALayerCornerCurve: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let circular = CALayerCornerCurve(rawValue: "circular"), continuous = CALayerCornerCurve(rawValue: "continuous")
}
public struct CACornerMask: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let layerMinXMinYCorner = CACornerMask(rawValue: 1), layerMaxXMinYCorner = CACornerMask(rawValue: 2)
    public static let layerMinXMaxYCorner = CACornerMask(rawValue: 4), layerMaxXMaxYCorner = CACornerMask(rawValue: 8)
}
public struct CATransform3D: Equatable, Sendable {
    public var m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44: CGFloat
}
public let CATransform3DIdentity = CATransform3D(m11: 1, m12: 0, m13: 0, m14: 0, m21: 0, m22: 1, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
public func CATransform3DMakeScale(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { var t = CATransform3DIdentity; t.m11 = x; t.m22 = y; t.m33 = z; return t }
public func CATransform3DMakeTranslation(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { var t = CATransform3DIdentity; t.m41 = x; t.m42 = y; t.m43 = z; return t }

public protocol CAAnimationDelegate: AnyObject {
    func animationDidStart(_ anim: CAAnimation)
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool)
}
extension CAAnimationDelegate {
    public func animationDidStart(_ anim: CAAnimation) {}
    public func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {}
}

open class CAAnimation: NSObject {
    open var duration: CFTimeInterval = 0.25
    open var beginTime: CFTimeInterval = 0
    open var timingFunction: CAMediaTimingFunction?
    open var isRemovedOnCompletion = true
    open var fillMode: CAMediaTimingFillMode = .removed
    open var repeatCount: Float = 0
    open var autoreverses = false
    open weak var delegate: CAAnimationDelegate?
}
open class CAPropertyAnimation: CAAnimation {
    open var keyPath: String?
    public init(keyPath: String?) { self.keyPath = keyPath; super.init() }
    public override init() { super.init() }
}
open class CABasicAnimation: CAPropertyAnimation {
    open var fromValue: Any?, toValue: Any?, byValue: Any?
}
open class CAKeyframeAnimation: CAPropertyAnimation {
    open var values: [Any]?, keyTimes: [NSNumber]?
}
open class CAAnimationGroup: CAAnimation { open var animations: [CAAnimation]? }
public typealias CFTimeInterval = Double
public func CACurrentMediaTime() -> CFTimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

public struct CAMediaTimingFillMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let removed = CAMediaTimingFillMode(rawValue: "removed"), forwards = CAMediaTimingFillMode(rawValue: "forwards")
    public static let backwards = CAMediaTimingFillMode(rawValue: "backwards"), both = CAMediaTimingFillMode(rawValue: "both")
}
public struct CAMediaTimingFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = CAMediaTimingFunctionName(rawValue: "linear"), easeIn = CAMediaTimingFunctionName(rawValue: "easeIn")
    public static let easeOut = CAMediaTimingFunctionName(rawValue: "easeOut"), easeInEaseOut = CAMediaTimingFunctionName(rawValue: "easeInEaseOut")
    public static let `default` = CAMediaTimingFunctionName(rawValue: "default")
}
open class CAMediaTimingFunction: NSObject {
    public let name: CAMediaTimingFunctionName
    public init(name: CAMediaTimingFunctionName) { self.name = name }
    public init(controlPoints c1x: Float, _ c1y: Float, _ c2x: Float, _ c2y: Float) { name = .default }
}

/// Groups changes to layers. Their end state is shown at once.
public enum CATransaction {
    nonisolated(unsafe) private static var depth = 0
    nonisolated(unsafe) private static var completions: [[() -> Void]] = []
    nonisolated(unsafe) private static var pending: [() -> Void] = []
    public static func begin() { depth += 1; completions.append([]) }
    public static func commit() {
        guard depth > 0 else { return }
        depth -= 1
        let done = completions.popLast() ?? []
        if depth == 0 { let now = pending; pending = []; now.forEach { $0() } }
        done.forEach { $0() }
    }
    public static func flush() {}
    public static func setDisableActions(_ flag: Bool) {}
    public static func disableActions() -> Bool { true }
    public static func setAnimationDuration(_ d: CFTimeInterval) {}
    public static func animationDuration() -> CFTimeInterval { 0 }
    public static func setAnimationTimingFunction(_ f: CAMediaTimingFunction?) {}
    public static func setCompletionBlock(_ block: (() -> Void)?) {
        guard let block else { return }
        if depth > 0 { completions[completions.count - 1].append(block) } else { DispatchQueue.main.async(execute: block) }
    }
    static func whenDone(_ action: @escaping () -> Void) { if depth > 0 { pending.append(action) } else { action() } }
}
