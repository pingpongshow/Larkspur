import Foundation

/// Which classes, methods and properties of the app get registered with AppKit's
/// `ObjCRuntime`, and the Swift that registers them.
public final class Registry {
    let index: Index
    let module: String
    /// Selectors that AppKit's own classes answer as actions, which an app's overrides keep.
    let appKitActions: Set<String>
    public private(set) var classNames: Set<String> = []
    private var methods: [String: [Index.Method]] = [:]
    private var properties: [String: [Index.Property]] = [:]

    public init(index: Index, module: String) {
        (self.index, self.module) = (index, module)
        var actions: Set<String> = []
        for c in index.classes.values where !c.fromApp {
            for m in c.methods where m.parameters.count == 1 && m.parameters[0].label == "_" && ["Any?", "Any!", "AnyObject?"].contains(m.parameters[0].type) {
                actions.insert(m.selector)
            }
        }
        appKitActions = actions
        plan()
    }

    private func plan() {
        let wanted = index.nibSelectors.union(index.codeSelectors)
        for c in index.classes.values where c.fromApp && !c.isGeneric && index.isObjCClass(c.name) {
            classNames.insert(c.name)
            methods[c.name] = c.methods.filter { m in
                !m.isStatic && !m.isGeneric && (m.isAction || m.isObjC || wanted.contains(m.selector) || appKitActions.contains(m.selector))
                    && m.parameters.allSatisfy { Registry.convertible($0.type) }
            }
            properties[c.name] = c.properties.filter { p in
                (p.isOutlet || p.isObjC || index.nibSelectors.contains("outlet:" + p.name)) && Registry.convertible(p.type)
            }
        }
    }
    func registersMethod(_ cls: String, _ name: String) -> Bool { methods[cls]?.contains { $0.name == name } ?? false }
    func registersProperty(_ cls: String, _ name: String) -> Bool { properties[cls]?.contains { $0.name == name } ?? false }

    /// Types an argument given as `Any?` can be turned into.
    static func convertible(_ type: String) -> Bool { !type.contains("->") && !type.hasPrefix("inout") && !type.contains("...") && !type.hasPrefix("@") && !type.hasPrefix("some ") }

    /// An `Any?` named `value` as the type.
    static func convert(_ value: String, to type: String) -> String {
        switch type {
        case "Any?", "Any!": return value
        case "Any": return "\(value) as Any"
        case "AnyObject?", "AnyObject!": return "\(value) as AnyObject?"
        case "AnyObject": return "\(value) as AnyObject"
        default:
            if type.hasSuffix("?") || type.hasSuffix("!") { return "\(value) as? \(type.dropLast())" }
            return "\(value) as! \(type)"
        }
    }

    /// `PortRegistry.swift`: registers everything, before the app starts.
    public func source(mainType: String?, library: Bool = false, uses: [String] = []) -> String {
        var out = ["// Written by portkit. Do not edit: run portkit again.", "import AppKit"] + uses.map { "import \($0)" }
        out += ["", library ? "public func _portkitRegister_\(module)() {" : "func _portkitRegister() {"]
        out += uses.map { "    _portkitRegister_\($0)()" }
        for name in classNames.sorted() {
            let make: String
            let coder = index.hasCoderInit(name), plain = index.hasPlainInit(name)
            switch (coder, plain) {
            case (true, true): make = "{ c in (c as? NSCoder).flatMap { \(name)(coder: $0) } ?? \(name)() }"
            case (true, false): make = "{ c in (c as? NSCoder).flatMap { \(name)(coder: $0) } }"
            case (false, true): make = "{ _ in \(name)() }"
            case (false, false): make = "{ _ in nil }"
            }
            let short = name.split(separator: ".").last.map(String.init) ?? name
            let objc = index.classes[name]?.objcName
            out.append("    ObjCRuntime.registerClass(\"\(module).\(short)\", \(name).self) \(make)")
            if let objc { out.append("    ObjCRuntime.registerClass(\"\(objc)\", \(name).self) \(make)") }
            out.append("    ObjCRuntime.registerClass(\"\(short)\", \(name).self) \(make)")
            for m in methods[name] ?? [] {
                let args = m.parameters.enumerated().map { i, p in
                    let v = Registry.convert("(a.count > \(i) ? a[\(i)] : nil)", to: p.type)
                    return p.label == "_" ? v : "\(p.label): \(v)"
                }.joined(separator: ", ")
                var call = "o.\(m.name)(\(args))"
                if m.isAsync { call = "await " + call }
                if m.throwsErrors { call = "try? " + call }
                if m.isAsync { out.append("    ObjCRuntime.register(\"\(m.selector)\", \(name).self) { o, a in Task { @MainActor in _ = \(call) }; return nil }"); continue }
                out.append("    ObjCRuntime.register(\"\(m.selector)\", \(name).self) { o, a in \(call) as Any? }")
            }
            for p in properties[name] ?? [] {
                let base = p.type.hasSuffix("?") || p.type.hasSuffix("!") ? String(p.type.dropLast()) : p.type
                if !p.isLet && !p.isComputedReadOnly {
                    if p.type.hasSuffix("?") || p.type.hasSuffix("!") {
                        out.append("    ObjCRuntime.registerSetter(\"\(p.name)\", \(name).self) { $0.\(p.name) = $1 as? \(base) }")
                    } else {
                        out.append("    ObjCRuntime.registerSetter(\"\(p.name)\", \(name).self) { if let v = $1 as? \(base) { $0.\(p.name) = v } }")
                    }
                }
                out.append("    ObjCRuntime.registerGetter(\"\(p.name)\", \(name).self) { $0.\(p.name) }")
            }
        }
        out.append("}")
        if let mainType {
            out += ["", "extension \(mainType) {", "    static func main() {", "        _portkitRegister()", "        NSApplication.main(delegate: \(mainType).self)", "    }", "}"]
        }
        return out.joined(separator: "\n") + "\n"
    }
}
