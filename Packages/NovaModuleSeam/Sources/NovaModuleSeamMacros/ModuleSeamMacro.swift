import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

public struct ModuleSeamMacro: PeerMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in _: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let protocolDecl = declaration.as(ProtocolDeclSyntax.self) else {
            throw DiagnosticsError(diagnostics: [Diagnostic(node: node, message: SeamDiagnostic.notAProtocol)])
        }

        let name = protocolDecl.name.text
        let access = protocolDecl.seamAccess
        let requirements = try SeamRequirement.parse(protocolDecl, owner: SeamOwner(name: name, access: access))
        // Swift 6.4 WMO misses conformances on top-level peers (swiftlang/swift#94996).
        // Let a source-written extension opt the seam into all its protocols at once.
        let forwardingParents = [name, "ModuleSeamForwarding"]
            + (protocolDecl.seamParents + node.seamRefinedProtocols).map { "\($0)Forwarding" }

        let initializer = SeamSource.block(
            "\(access)init(_ target: any \(name) & AnyObject, scope: ModuleSeamScope, role: ModuleSeamRole)",
            ["super.init(target: target, scope: scope, role: role)"]
        )

        return [
            SeamSource.block("\(access)enum \(name)Call", requirements.compactMap(\.caseDeclaration)),
            SeamSource.block(
                "\(access)protocol \(name)Observer: AnyObject",
                ["func observe(_ call: \(name)Call, phase: ModuleSeamPhase)"]
            ),
            SeamSource.block("\(access)protocol \(name)Forwarding: \(forwardingParents.joined(separator: ", "))", []),
            SeamSource.block(
                "\(access)final class \(name)Seam: ModuleSeamBase",
                [initializer]
            )
        ].map { DeclSyntax(stringLiteral: $0) }
    }

    public static func expansion(
        of _: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo _: [TypeSyntax],
        in _: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let protocolDecl = declaration.as(ProtocolDeclSyntax.self) else {
            return []
        }

        let owner = SeamOwner(name: type.trimmedDescription, access: protocolDecl.seamAccess)

        guard let requirements = try? SeamRequirement.parse(protocolDecl, owner: owner) else {
            return []
        }

        let source = SeamSource.block(
            "extension \(owner.name) where Self: \(owner.name)Forwarding",
            requirements.map(\.forwardingDeclaration),
            separator: "\n\n"
        )

        return DeclSyntax(stringLiteral: source).as(ExtensionDeclSyntax.self).map { [$0] } ?? []
    }
}

private extension ProtocolDeclSyntax {
    var seamAccess: String {
        let levels: Set<String> = ["public", "package", "internal", "fileprivate", "private"]

        guard let access = modifiers.map(\.name.text).first(where: levels.contains) else {
            return ""
        }

        return access == "private" ? "fileprivate " : "\(access) "
    }

    var seamParents: [String] {
        let parents = inheritanceClause?.inheritedTypes.map(\.type) ?? []

        return parents.filter { type in
            !type.is(ClassRestrictionTypeSyntax.self) && type.as(IdentifierTypeSyntax.self)?.name.text != "AnyObject"
        }.map(\.trimmedDescription)
    }
}

private extension AttributeSyntax {
    var seamRefinedProtocols: [String] {
        guard case let .argumentList(arguments) = arguments else {
            return []
        }

        return arguments.compactMap { argument in
            guard
                let metatype = argument.expression.as(MemberAccessExprSyntax.self),
                metatype.declName.baseName.tokenKind == .keyword(.self) else {
                return nil
            }

            return metatype.base?.trimmedDescription
        }
    }
}

@main
struct NovaModuleSeamPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [ModuleSeamMacro.self]
}
