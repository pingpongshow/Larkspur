import Foundation
import SwiftSyntax
import SwiftParser

/// What portkit knows about the classes of an app and of AppKit: enough to say how to
/// make each class by name and how to call its actions and set its outlets.
public final class Index {
    public struct Parameter: Equatable { public var label: String; public var type: String }
    public struct Method: Equatable {
        public var name: String
        public var parameters: [Parameter]
        public var objcName: String?
        public var isAction: Bool
        public var isObjC: Bool
        public var isStatic: Bool
        public var isGeneric: Bool
        public var isPrivate: Bool
        public var isAsync: Bool
        public var throwsErrors: Bool
        /// The selector the method has in Objective-C.
        public var selector: String { objcName ?? Index.selector(name, parameters.map(\.label)) }
    }
    public struct Property: Equatable {
        public var name: String
        public var type: String
        public var isOutlet: Bool
        public var isObjC: Bool
        public var isPrivate: Bool
        public var isLet: Bool
        public var isComputedReadOnly: Bool
    }
    public final class ClassInfo {
        public let name: String
        public var superclass: String?
        public var conformances: [String] = []
        public var methods: [Method] = []
        public var properties: [Property] = []
        /// Designated initializers it declares, by their argument labels.
        public var initializers: [[String]] = []
        public var isGeneric = false
        public var isPrivate = false
        public var objcName: String?
        public var fromApp: Bool
        init(name: String, fromApp: Bool) { (self.name, self.fromApp) = (name, fromApp) }
    }
    public struct OptionalRequirement: Equatable {
        public var protocolName: String
        public var name: String
        public var returnType: String?
        public var declaration: String
    }

    public private(set) var classes: [String: ClassInfo] = [:]
    public private(set) var optionalRequirements: [OptionalRequirement] = []
    /// Selectors named in nibs and storyboards, for actions.
    public var nibSelectors: Set<String> = []
    /// Selectors named by `#selector` in the app.
    public var codeSelectors: Set<String> = []

    public init() {}

    /// Swift's rule for the Objective-C name of a method: `foo(_:bar:)` is `foo:bar:`,
    /// `foo(sender:)` is `fooWithSender:`.
    public static func selector(_ base: String, _ labels: [String]) -> String {
        guard let first = labels.first else { return base }
        var s = base
        if first != "_" { s += "With" + first.prefix(1).uppercased() + first.dropFirst() }
        s += ":"
        for l in labels.dropFirst() { s += (l == "_" ? "" : l) + ":" }
        return s
    }

    /// Reads the classes of one file.
    public func add(source: String, fromApp: Bool) {
        let tree = Parser.parse(source: source)
        let collector = Collector(index: self, fromApp: fromApp)
        collector.walk(tree)
    }

    func info(_ name: String, fromApp: Bool) -> ClassInfo {
        if let c = classes[name] {
            if fromApp { c.fromApp = true }
            return c
        }
        let c = ClassInfo(name: name, fromApp: fromApp)
        classes[name] = c
        return c
    }
    func addOptional(_ r: OptionalRequirement) { optionalRequirements.append(r) }

    /// The chain of superclasses, the class first.
    public func ancestors(_ name: String) -> [String] {
        var out: [String] = []
        var cur: String? = name
        while let c = cur, !out.contains(c) {
            out.append(c)
            cur = classes[c]?.superclass
        }
        return out
    }
    /// Whether the class is an Objective-C class elsewhere: it comes down from NSObject.
    public func isObjCClass(_ name: String) -> Bool {
        let chain = ancestors(name)
        return chain.contains("NSObject") || chain.dropFirst().contains { classes[$0]?.fromApp == false && $0.hasPrefix("NS") }
            || chain.last.map { $0.hasPrefix("NS") || $0.hasPrefix("WK") || $0.hasPrefix("CA") } ?? false
    }
    /// Whether `init?(coder:)` can make it: some class in its chain has one, and so all below must.
    public func hasCoderInit(_ name: String) -> Bool {
        for c in ancestors(name) {
            guard let info = classes[c] else { continue }
            if info.initializers.contains(["coder"]) { return true }
        }
        return false
    }
    /// Whether `init()` can make it.
    public func hasPlainInit(_ name: String) -> Bool {
        for c in ancestors(name) {
            guard let info = classes[c] else { return c == "NSObject" }
            if info.initializers.contains([]) { return true }
            // Declaring other designated initializers hides those of the superclass.
            if info.initializers.contains(where: { $0 != ["coder"] }) { return false }
            if c == "NSObject" { return true }
        }
        return false
    }
    /// Methods of the class and its app superclasses that have this selector.
    public func methods(named base: String, in className: String?) -> [Method] {
        var out: [Method] = []
        let scope = className.map { ancestors($0) } ?? Array(classes.keys)
        for c in scope { out += classes[c]?.methods.filter { $0.name == base } ?? [] }
        if out.isEmpty, className != nil { for c in classes.values { out += c.methods.filter { $0.name == base } } }
        return out
    }
}

/// Walks a file for classes, their members and protocols with optional requirements.
final class Collector: SyntaxVisitor {
    let index: Index
    let fromApp: Bool
    var stack: [String] = []

    init(index: Index, fromApp: Bool) {
        (self.index, self.fromApp) = (index, fromApp)
        super.init(viewMode: .sourceAccurate)
    }

    static func attributes(_ list: AttributeListSyntax) -> [String] {
        list.compactMap { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription }
    }
    static func objcName(_ list: AttributeListSyntax) -> String? {
        for a in list {
            guard let attr = a.as(AttributeSyntax.self), attr.attributeName.trimmedDescription == "objc", let args = attr.arguments else { continue }
            let text = args.trimmedDescription.replacingOccurrences(of: " ", with: "")
            if !text.isEmpty { return text }
        }
        return nil
    }
    static func isPrivate(_ m: DeclModifierListSyntax) -> Bool { m.contains { ["private", "fileprivate"].contains($0.name.text) } }

    private func qualified(_ name: String) -> String { (stack + [name]).joined(separator: ".") }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = qualified(node.name.text)
        let c = index.info(name, fromApp: fromApp)
        let inherited = node.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        // The first inherited type is the superclass when it is a class; when it is a protocol
        // the chain simply ends at a name that is not a class, which nothing relies on.
        c.superclass = inherited.first
        c.conformances = Array(inherited.dropFirst())
        c.isGeneric = node.genericParameterClause != nil
        c.isPrivate = Collector.isPrivate(node.modifiers)
        c.objcName = Collector.objcName(node.attributes)
        stack.append(node.name.text)
        return .visitChildren
    }
    override func visitPost(_ node: ClassDeclSyntax) { stack.removeLast() }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = node.extendedType.trimmedDescription
        _ = index.info(name, fromApp: fromApp && index.classes[name]?.fromApp != false)
        if let more = node.inheritanceClause?.inheritedTypes.map({ $0.type.trimmedDescription }) { index.classes[name]?.conformances += more }
        stack.append(name)
        return .visitChildren
    }
    override func visitPost(_ node: ExtensionDeclSyntax) { stack.removeLast() }

    // Structs and enums are not classes, but classes may nest in them.
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { stack.append(node.name.text); return .visitChildren }
    override func visitPost(_ node: StructDeclSyntax) { stack.removeLast() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { stack.append(node.name.text); return .visitChildren }
    override func visitPost(_ node: EnumDeclSyntax) { stack.removeLast() }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        for member in node.memberBlock.members {
            guard let f = member.decl.as(FunctionDeclSyntax.self), f.modifiers.contains(where: { $0.name.text == "optional" }) else { continue }
            let ret = f.signature.returnClause?.type.trimmedDescription
            index.addOptional(.init(protocolName: node.name.text, name: f.name.text, returnType: ret, declaration: f.trimmedDescription))
        }
        return .skipChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let owner = stack.last.map({ _ in stack.joined(separator: ".") }), let c = index.classes[owner] else { return .skipChildren }
        let attrs = Collector.attributes(node.attributes)
        let params = node.signature.parameterClause.parameters.map { p in
            Index.Parameter(label: p.firstName.text, type: p.type.trimmedDescription)
        }
        let isStatic = node.modifiers.contains { ["static", "class"].contains($0.name.text) }
        c.methods.append(.init(name: node.name.text, parameters: params, objcName: Collector.objcName(node.attributes),
                               isAction: attrs.contains("IBAction") || attrs.contains("IBSegueAction"), isObjC: attrs.contains("objc"),
                               isStatic: isStatic, isGeneric: node.genericParameterClause != nil, isPrivate: Collector.isPrivate(node.modifiers),
                               isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
                               throwsErrors: node.signature.effectSpecifiers?.throwsClause != nil))
        return .skipChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        guard !stack.isEmpty, let c = index.classes[stack.joined(separator: ".")] else { return .skipChildren }
        // Convenience initializers do not hide those of the superclass, but say what can be called.
        let labels = node.signature.parameterClause.parameters.map { $0.firstName.text }
        let isConvenience = node.modifiers.contains { $0.name.text == "convenience" }
        if !isConvenience || labels.isEmpty { c.initializers.append(labels) }
        return .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard !stack.isEmpty, let c = index.classes[stack.joined(separator: ".")] else { return .skipChildren }
        if node.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) { return .skipChildren }
        let attrs = Collector.attributes(node.attributes)
        for b in node.bindings {
            guard let name = b.pattern.as(IdentifierPatternSyntax.self)?.identifier.text, let type = b.typeAnnotation?.type.trimmedDescription else { continue }
            var readOnly = false
            if let accessors = b.accessorBlock?.accessors {
                switch accessors {
                case .getter: readOnly = true
                case .accessors(let list): readOnly = !list.contains { $0.accessorSpecifier.text == "set" } && list.contains { $0.accessorSpecifier.text == "get" }
                }
            }
            c.properties.append(.init(name: name, type: type, isOutlet: attrs.contains("IBOutlet") || attrs.contains("IBOutletCollection"),
                                      isObjC: attrs.contains("objc") || node.modifiers.contains { $0.name.text == "dynamic" },
                                      isPrivate: Collector.isPrivate(node.modifiers), isLet: node.bindingSpecifier.text == "let", isComputedReadOnly: readOnly))
        }
        return .skipChildren
    }
}
