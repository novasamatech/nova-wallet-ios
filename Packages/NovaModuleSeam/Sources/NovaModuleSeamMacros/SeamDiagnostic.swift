import SwiftDiagnostics
import SwiftSyntax

struct SeamDiagnostic: DiagnosticMessage {
    enum UnsupportedKind: String {
        case generic
        case async
        case throwing
        case staticMember = "static"
        case subscriptMember = "subscript"
        case associatedType = "associated type"
        case initializer
        case variadic
        case inoutParameter = "inout"
    }

    let message: String
    let diagnosticID = MessageID(domain: "NovaModuleSeam", id: "ModuleSeam")
    let severity = DiagnosticSeverity.error

    static let notAProtocol = SeamDiagnostic(message: "@ModuleSeam can only be attached to a protocol")

    static func unsupported(_ kind: UnsupportedKind, name: String) -> SeamDiagnostic {
        SeamDiagnostic(message: "@ModuleSeam cannot wrap '\(name)': \(kind.rawValue) requirements are not supported")
    }

    static func unnamedCase(name: String) -> SeamDiagnostic {
        SeamDiagnostic(message: "@ModuleSeam cannot name the call case for '\(name)'")
    }

    static func unsupportedRequirement(_ decl: DeclSyntax) -> Diagnostic? {
        unsupportedKind(of: decl).map { kind, name in
            Diagnostic(node: decl, message: unsupported(kind, name: name))
        }
    }
}

private extension SeamDiagnostic {
    static func unsupportedKind(of decl: DeclSyntax) -> (UnsupportedKind, String)? {
        if let function = decl.as(FunctionDeclSyntax.self) {
            return unsupportedKind(of: function).map { ($0, function.seamName) }
        }

        if let variable = decl.as(VariableDeclSyntax.self) {
            return unsupportedKind(of: variable).map { ($0, variable.seamName) }
        }

        if decl.is(SubscriptDeclSyntax.self) {
            return (.subscriptMember, "subscript")
        }

        if let associatedType = decl.as(AssociatedTypeDeclSyntax.self) {
            return (.associatedType, associatedType.name.text)
        }

        if let initializer = decl.as(InitializerDeclSyntax.self) {
            return (.initializer, initializer.signature.parameterClause.parameters.seamName(baseName: "init"))
        }

        return nil
    }

    static func unsupportedKind(of function: FunctionDeclSyntax) -> UnsupportedKind? {
        let parameters = function.signature.parameterClause.parameters
        let effects = function.signature.effectSpecifiers

        if function.genericParameterClause != nil || function.genericWhereClause != nil {
            return .generic
        }

        if parameters.contains(where: { $0.type.isOpaque }) {
            return .generic
        }

        if effects?.asyncSpecifier != nil {
            return .async
        }

        if effects?.throwsClause != nil {
            return .throwing
        }

        if function.modifiers.isStatic {
            return .staticMember
        }

        if parameters.contains(where: { $0.ellipsis != nil }) {
            return .variadic
        }

        if parameters.contains(where: { $0.type.isInout }) {
            return .inoutParameter
        }

        return nil
    }

    static func unsupportedKind(of variable: VariableDeclSyntax) -> UnsupportedKind? {
        let effects = variable.seamAccessors?.compactMap(\.effectSpecifiers) ?? []

        if effects.contains(where: { $0.asyncSpecifier != nil }) {
            return .async
        }

        if effects.contains(where: { $0.throwsClause != nil }) {
            return .throwing
        }

        return variable.modifiers.isStatic ? .staticMember : nil
    }
}

private extension DeclModifierListSyntax {
    var isStatic: Bool {
        contains { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) }
    }
}

private extension TypeSyntax {
    var isOpaque: Bool {
        self.as(SomeOrAnyTypeSyntax.self)?.someOrAnySpecifier.tokenKind == .keyword(.some)
    }

    var isInout: Bool {
        guard let attributed = self.as(AttributedTypeSyntax.self) else {
            return false
        }

        return attributed.specifiers.contains { specifier in
            guard case let .simpleTypeSpecifier(simple) = specifier else {
                return false
            }

            return simple.specifier.tokenKind == .keyword(.inout)
        }
    }
}
