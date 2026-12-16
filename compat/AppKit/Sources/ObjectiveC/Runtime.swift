@_exported import Foundation

/// The name of a method, as Objective-C knows it: `copy:`, `tableView:viewForTableColumn:row:`.
///
/// Elsewhere the Objective-C runtime finds a method by this name. Swift on Linux has no such
/// runtime, so `portkit` writes down, for every method an app marks `@objc`,
/// `@IBAction` or names in `#selector`, how to call it; `ObjCRuntime` keeps that table.
public struct Selector: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible, CustomDebugStringConvertible {
    public let name: String
    public init(_ name: String) { self.name = name }
    public init(stringLiteral name: String) { self.name = name }
    public var description: String { name }
    public var debugDescription: String { "#selector(\(name))" }
    /// How many arguments the method takes: one for each colon.
    public var argumentCount: Int { name.reduce(0) { $1 == ":" ? $0 + 1 : $0 } }
}

public func NSStringFromSelector(_ selector: Selector) -> String { selector.name }
public func NSSelectorFromString(_ name: String) -> Selector { Selector(name) }
public func sel_getName(_ selector: Selector) -> String { selector.name }
public func sel_registerName(_ name: String) -> Selector { Selector(name) }

/// What `portkit` registers about the classes of an app, and what AppKit registers
/// about its own: methods that can be called by name, outlets that can be set by
/// name, and how to make an object of a class named in a nib or storyboard.
public enum ObjCRuntime {
    public typealias Call = (AnyObject, [Any?]) -> Any?

    struct Method {
        let type: AnyClass
        let matches: (AnyObject) -> Bool
        let isSubclass: (AnyClass) -> Bool
        let call: Call
    }
    public struct ClassInfo {
        public let type: AnyClass
        /// Makes an object, given what a nib says about it; nil if it can't.
        public let make: (Any?) -> AnyObject?
    }

    // Classes register themselves as they are first used, on any thread; the tables are read meanwhile.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var methods: [String: [Method]] = [:]
    nonisolated(unsafe) private static var setters: [String: [Method]] = [:]
    nonisolated(unsafe) private static var getters: [String: [Method]] = [:]
    nonisolated(unsafe) private static var classTable: [String: ClassInfo] = [:]
    nonisolated(unsafe) private static var names: [ObjectIdentifier: String] = [:]
    public static var classes: [String: ClassInfo] { lock.withLock { classTable } }

    /// Says how to call `selector` on objects of class `C` and its subclasses.
    public static func register<C: AnyObject>(_ selector: String, _ type: C.Type, _ call: @escaping (C, [Any?]) -> Any?) {
        let m = method(type) { call($0 as! C, $1) }
        lock.withLock { methods[selector, default: []].append(m) }
    }
    /// Says how to set the property `key` of objects of class `C`, for outlets and key-value coding.
    public static func registerSetter<C: AnyObject>(_ key: String, _ type: C.Type, _ set: @escaping (C, Any?) -> Void) {
        let m = method(type) { set($0 as! C, $1.first ?? nil); return nil }
        lock.withLock { setters[key, default: []].append(m) }
    }
    public static func registerGetter<C: AnyObject>(_ key: String, _ type: C.Type, _ get: @escaping (C) -> Any?) {
        let m = method(type) { o, _ in get(o as! C) }
        lock.withLock { getters[key, default: []].append(m) }
    }
    /// Says how to make an object of class `C` for a nib, by its name.
    public static func registerClass<C: AnyObject>(_ name: String, _ type: C.Type, make: @escaping (Any?) -> C?) {
        let info = ClassInfo(type: type, make: { make($0) })
        lock.withLock { classTable[name] = info; names[ObjectIdentifier(type)] = name }
    }
    public static func name(of type: AnyClass) -> String {
        lock.withLock { names[ObjectIdentifier(type)] } ?? String(describing: type).split(separator: ".").last.map(String.init) ?? "\(type)"
    }

    private static func method<C: AnyObject>(_ type: C.Type, _ call: @escaping Call) -> Method {
        Method(type: type, matches: { $0 is C }, isSubclass: { $0 is C.Type }, call: call)
    }

    /// The most specific of those that apply to `object`.
    private enum Table { case methods, setters, getters }
    private static func find(_ table: Table, _ name: String, _ object: AnyObject) -> Method? {
        let found = lock.withLock { () -> [Method]? in
            switch table { case .methods: methods[name]; case .setters: setters[name]; case .getters: getters[name] }
        }
        guard let candidates = found else { return nil }
        var best: Method?
        for m in candidates where m.matches(object) {
            if let current = best, !current.isSubclass(m.type) || current.type == m.type { continue }
            best = m
        }
        return best
    }

    /// The class whose method `object` would run for `selector`.
    public static func implementingClass(_ object: AnyObject, _ selector: Selector) -> AnyClass? {
        find(.methods, selector.name, object)?.type
    }
    public static func responds(_ object: AnyObject, to selector: Selector) -> Bool {
        find(.methods, selector.name, object) != nil
    }
    /// Calls the method; nil if `object` has none by that name, `.some(nil)` if it returned nothing.
    @discardableResult
    public static func perform(_ object: AnyObject, _ selector: Selector, _ arguments: [Any?] = []) -> Any?? {
        guard let m = find(.methods, selector.name, object) else { return nil }
        var args = arguments
        while args.count < selector.argumentCount { args.append(nil) }
        return .some(m.call(object, args))
    }
    @discardableResult
    public static func setValue(_ value: Any?, forKey key: String, of object: AnyObject) -> Bool {
        guard let m = find(.setters, key, object) else { return false }
        _ = m.call(object, [value])
        return true
    }
    public static func value(forKey key: String, of object: AnyObject) -> Any?? {
        guard let m = find(.getters, key, object) else { return nil }
        return .some(m.call(object, []))
    }
}

/// The part of `NSObject` that needs the runtime.
extension NSObject {
    public func responds(to selector: Selector?) -> Bool {
        guard let selector else { return false }
        return ObjCRuntime.responds(self, to: selector)
    }
    @discardableResult
    public func perform(_ selector: Selector?) -> Unmanaged<AnyObject>? { perform(selector, with: nil, with: nil) }
    @discardableResult
    public func perform(_ selector: Selector?, with object: Any?) -> Unmanaged<AnyObject>? { perform(selector, with: object, with: nil) }
    @discardableResult
    public func perform(_ selector: Selector?, with a: Any?, with b: Any?) -> Unmanaged<AnyObject>? {
        guard let selector, let result = ObjCRuntime.perform(self, selector, [a, b]) else {
            if let selector { NSLog("-[\(type(of: self)) \(selector.name)]: unrecognized selector sent to instance") }
            return nil
        }
        return (result as AnyObject?).map { Unmanaged.passUnretained($0) }
    }
    public func perform(_ selector: Selector, with object: Any?, afterDelay delay: TimeInterval) {
        let target = self
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { _ = target.perform(selector, with: object) }
    }

    /// Key-value coding, as far as `portkit` registered the properties.
    public func setValue(_ value: Any?, forKey key: String) {
        if !ObjCRuntime.setValue(value, forKey: key, of: self) {
            NSLog("[<\(type(of: self))> setValue:forUndefinedKey:]: this class is not key value coding-compliant for the key \(key).")
        }
    }
    public func value(forKey key: String) -> Any? {
        ObjCRuntime.value(forKey: key, of: self) ?? nil
    }
    public class func className() -> String { ObjCRuntime.name(of: self) }
    public var className: String { ObjCRuntime.name(of: type(of: self)) }
}

/// Out-parameters of object type: an ordinary pointer here, which `&variable` makes just as with Objective-C.
public typealias AutoreleasingUnsafeMutablePointer<Pointee> = UnsafeMutablePointer<Pointee>
