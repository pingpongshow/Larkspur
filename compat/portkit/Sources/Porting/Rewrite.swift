import Foundation
import SwiftSyntax
import SwiftParser

/// A change to a file: bytes from `start` to `end` become `text`.
struct Edit { var start: Int; var end: Int; var text: String }

extension String {
    /// Applies edits that do not overlap, given in any order.
    func applying(_ edits: [Edit]) -> String {
        var bytes = Array(utf8)
        for e in edits.sorted(by: { $0.start > $1.start }) where e.start <= e.end && e.end <= bytes.count {
            bytes.replaceSubrange(e.start..<e.end, with: Array(e.text.utf8))
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Works out the Objective-C selector that a `#selector` names.
struct Selectors {
    let index: Index

    func name(of node: MacroExpansionExprSyntax, inClass context: String?) -> String? {
        guard node.macroName.text == "selector", let arg = node.arguments.first else { return nil }
        let label = arg.label?.text
        var expr = ExprSyntax(arg.expression)
        while true {
            if let a = expr.as(AsExprSyntax.self) { expr = a.expression; continue }
            if let t = expr.as(TupleExprSyntax.self), t.elements.count == 1, let only = t.elements.first { expr = only.expression; continue }
            break
        }
        var base: String?, labels: [String]?, owner: String? = context
        if let ref = expr.as(DeclReferenceExprSyntax.self) {
            base = ref.baseName.text
            labels = ref.argumentNames.map { $0.arguments.map { $0.name.text } }
        } else if let member = expr.as(MemberAccessExprSyntax.self) {
            base = member.declName.baseName.text
            labels = member.declName.argumentNames.map { $0.arguments.map { $0.name.text } }
            if let b = member.base?.trimmedDescription, b != "self", b != "Self" { owner = b }
        }
        guard let base else { return nil }
        if label == "getter" { return base }
        if label == "setter" { return "set" + base.prefix(1).uppercased() + base.dropFirst() + ":" }
        let found = index.methods(named: base, in: owner)
        if let labels {
            if let m = found.first(where: { $0.parameters.map(\.label) == labels }), let custom = m.objcName { return custom }
            return Index.selector(base, labels)
        }
        if let m = found.first { return m.selector }
        // Not known: most selectors written without arguments name an action.
        return base + ":"
    }
}

/// Finds the selectors an app's code names, before anything is rewritten.
final class SelectorFinder: SyntaxVisitor {
    let selectors: Selectors
    var found: Set<String> = []
    var classes: [String] = []
    init(_ index: Index) { selectors = Selectors(index: index); super.init(viewMode: .sourceAccurate) }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { classes.append(node.name.text); return .visitChildren }
    override func visitPost(_ node: ClassDeclSyntax) { classes.removeLast() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind { classes.append(node.extendedType.trimmedDescription); return .visitChildren }
    override func visitPost(_ node: ExtensionDeclSyntax) { classes.removeLast() }
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        if let s = selectors.name(of: node, inClass: classes.last) { found.insert(s) }
        return .visitChildren
    }
}

/// Rewrites one file: what needs the Objective-C runtime becomes plain Swift.
final class Rewriter: SyntaxVisitor {
    let index: Index
    let plan: Registry
    let selectors: Selectors
    var edits: [Edit] = []
    var notes: [String] = []
    private var classes: [String] = []
    private let converter: SourceLocationConverter
    let file: String
    /// Protocols of this file with optional requirements, which get defaults.
    var defaults: [String] = []

    static let dropped: Set<String> = ["objc", "objcMembers", "IBAction", "IBOutlet", "IBOutletCollection", "IBInspectable", "IBDesignable",
                                       "IBSegueAction", "NSManaged", "GKInspectable", "nonobjc", "NSCopying"]

    init(index: Index, plan: Registry, file: String, tree: SourceFileSyntax) {
        (self.index, self.plan, self.file) = (index, plan, file)
        selectors = Selectors(index: index)
        converter = SourceLocationConverter(fileName: file, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    private func start(_ n: some SyntaxProtocol) -> Int { n.positionAfterSkippingLeadingTrivia.utf8Offset }
    private func end(_ n: some SyntaxProtocol) -> Int { n.endPositionBeforeTrailingTrivia.utf8Offset }
    /// Removes a node and the space after it.
    private func remove(_ n: some SyntaxProtocol) { edits.append(Edit(start: start(n), end: n.endPosition.utf8Offset, text: "")) }
    private func replace(_ n: some SyntaxProtocol, _ text: String) { edits.append(Edit(start: start(n), end: end(n), text: text)) }
    private func line(_ n: some SyntaxProtocol) -> Int { converter.location(for: n.positionAfterSkippingLeadingTrivia).line }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        classes.append((classes + [node.name.text]).joined(separator: "."))
        if Collector.isPrivate(node.modifiers), plan.classNames.contains(classes.last!) {
            for m in node.modifiers where ["private", "fileprivate"].contains(m.name.text) { remove(m) }
        }
        return .visitChildren
    }
    override func visitPost(_ node: ClassDeclSyntax) { classes.removeLast() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind { classes.append(node.extendedType.trimmedDescription); return .visitChildren }
    override func visitPost(_ node: ExtensionDeclSyntax) { classes.removeLast() }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { classes.append((classes + [node.name.text]).joined(separator: ".")); return .visitChildren }
    override func visitPost(_ node: StructDeclSyntax) { classes.removeLast() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { classes.append((classes + [node.name.text]).joined(separator: ".")); return .visitChildren }
    override func visitPost(_ node: EnumDeclSyntax) { classes.removeLast() }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        let name = node.attributeName.trimmedDescription
        if name == "NSApplicationMain" || name == "UIApplicationMain" { replace(node, "@main") }
        else if Rewriter.dropped.contains(name) { remove(node) }
        return .skipChildren
    }

    override func visit(_ node: DeclModifierSyntax) -> SyntaxVisitorContinueKind {
        if node.name.text == "dynamic" { remove(node) }
        return .skipChildren
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        // Optional requirements need the Objective-C runtime; they get defaults instead.
        var lines: [String] = []
        for member in node.memberBlock.members {
            if let f = member.decl.as(FunctionDeclSyntax.self), let opt = f.modifiers.first(where: { $0.name.text == "optional" }) {
                remove(opt)
                var decl = f.with(\.modifiers, f.modifiers.filter { $0.name.text != "optional" }).with(\.attributes, AttributeListSyntax([]))
                decl = decl.with(\.leadingTrivia, []).with(\.trailingTrivia, [])
                let body: String
                switch f.signature.returnClause?.type.trimmedDescription {
                case nil, "Void", "()": body = "{}"
                case let t? where t.hasSuffix("?") || t.hasSuffix("!"): body = "{ nil }"
                case "Bool": body = "{ false }"
                case "Int", "CGFloat", "Double", "Float", "UInt", "Int32": body = "{ 0 }"
                case "String": body = "{ \"\" }"
                case let t?: notes.append("\(file):\(line(f)): optional requirement \(f.name.text) returns \(t); give it a default by hand"); continue
                }
                lines.append("    " + decl.trimmedDescription.replacingOccurrences(of: "\n", with: " ") + " " + body)
            } else if let v = member.decl.as(VariableDeclSyntax.self), let opt = v.modifiers.first(where: { $0.name.text == "optional" }) {
                remove(opt)
                notes.append("\(file):\(line(v)): optional property requirement in \(node.name.text); give it a default by hand")
            }
        }
        if !lines.isEmpty {
            let access = node.modifiers.contains { $0.name.text == "public" } ? "public " : ""
            defaults.append("\(access)extension \(node.name.text) {\n" + lines.map { access.isEmpty ? $0 : $0.replacingOccurrences(of: "    func ", with: "    public func ") }.joined(separator: "\n") + "\n}")
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let owner = classes.last, plan.registersMethod(owner, node.name.text) {
            for m in node.modifiers where ["private", "fileprivate"].contains(m.name.text) { remove(m) }
        }
        return .visitChildren
    }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if let owner = classes.last, node.bindings.contains(where: { b in b.pattern.as(IdentifierPatternSyntax.self).map { plan.registersProperty(owner, $0.identifier.text) } ?? false }) {
            for m in node.modifiers where ["private", "fileprivate"].contains(m.name.text) {
                // `private(set)` keeps its setter private, which the registry needs.
                remove(m)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        switch node.macroName.text {
        case "selector":
            if let s = selectors.name(of: node, inClass: classes.last) { replace(node, "Selector(\"\(s)\")") }
        case "keyPath":
            if let arg = node.arguments.first {
                let path = arg.expression.trimmedDescription.split(separator: ".").drop { $0.first?.isUppercase == true || $0 == "self" }.joined(separator: ".")
                replace(node, "\"\(path)\"")
            }
        default: break
        }
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if node.base?.trimmedDescription == "Bundle", node.declName.baseName.text == "main" { replace(node, "Bundle.app") }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callee = node.calledExpression.trimmedDescription
        // A class's bundle: a port is one program, its frameworks' resources in the app's bundle.
        if callee == "Bundle", node.arguments.count == 1, node.arguments.first?.label?.text == "for" {
            replace(node, "Bundle.app")
            return .skipChildren
        }
        if ["NSAttributedString", "NSMutableAttributedString"].contains(callee), node.arguments.isEmpty, node.trailingClosure == nil {
            replace(node, "\(callee)(string: \"\")")
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: IfConfigClauseSyntax) -> SyntaxVisitorContinueKind {
        // Code for the original platform is code for Larkspur now.
        if let c = node.condition {
            let text = c.trimmedDescription
            if text.contains("os(macOS)") || text.contains("os(OSX)") {
                replace(c, text.replacingOccurrences(of: "os(macOS)", with: "(os(macOS) || os(Linux))").replacingOccurrences(of: "os(OSX)", with: "(os(OSX) || os(Linux))"))
            }
        }
        return .visitChildren
    }

    override func visit(_ node: OptionalChainingExprSyntax) -> SyntaxVisitorContinueKind {
        // `delegate?.method?(x)`: the method is no longer optional.
        if let m = node.expression.as(MemberAccessExprSyntax.self), index.optionalRequirements.contains(where: { $0.name == m.declName.baseName.text }),
           node.parent?.is(FunctionCallExprSyntax.self) == true {
            edits.append(Edit(start: end(node.expression), end: end(node), text: ""))
        }
        return .visitChildren
    }
}
