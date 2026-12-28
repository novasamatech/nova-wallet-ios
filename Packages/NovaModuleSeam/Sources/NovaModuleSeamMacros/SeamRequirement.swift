import SwiftDiagnostics
import SwiftSyntax

struct SeamRequirement {
    let caseName: String?
    let payloadTypes: [String]
    let forwardingDeclaration: String

    var caseDeclaration: String? {
        guard let caseName = caseName else {
            return nil
        }

        return payloadTypes.isEmpty ? "case \(caseName)" : "case \(caseName)(\(payloadTypes.joined(separator: ", ")))"
    }
}

struct SeamOwner {
    let name: String
    let access: String

    var optionalTarget: String { "(seamTarget as? any \(name))?" }
    var requiredTarget: String { "seamRequiredTarget((any \(name)).self)" }
}

enum SeamSource {
    static func block(_ header: String, _ members: [String], separator: String = "\n") -> String {
        guard !members.isEmpty else {
            return "\(header) {}"
        }

        let body = members.joined(separator: separator)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : "    \($0)" }

        return ([header + " {"] + body + ["}"]).joined(separator: "\n")
    }
}

extension SeamRequirement {
    static func parse(_ protocolDecl: ProtocolDeclSyntax, owner: SeamOwner) throws -> [SeamRequirement] {
        let members = protocolDecl.memberBlock.members.map(\.decl)
        let unsupported = members.compactMap(SeamDiagnostic.unsupportedRequirement)

        guard unsupported.isEmpty else {
            throw DiagnosticsError(diagnostics: unsupported)
        }

        let caseNames = try caseNames(of: members.compactMap { $0.as(FunctionDeclSyntax.self) })

        return members.compactMap { member in
            if let function = member.as(FunctionDeclSyntax.self), let caseName = caseNames[function.id] {
                return method(function, caseName: caseName, owner: owner)
            }

            return member.as(VariableDeclSyntax.self).flatMap { property($0, owner: owner) }
        }
    }
}

private extension SeamRequirement {
    static func caseNames(of functions: [FunctionDeclSyntax]) throws -> [SyntaxIdentifier: String] {
        let grouped = Dictionary(grouping: functions, by: \.name.text)
        let names = functions.map { function -> String? in
            let baseName = function.name.text

            guard let overloads = grouped[baseName], overloads.count > 1 else {
                return baseName
            }

            let labels = function.signature.parameterClause.parameters.map(\.firstName.text)
            let otherLabels = overloads.filter { $0.id != function.id }.map {
                $0.signature.parameterClause.parameters.map(\.firstName.text)
            }

            guard labels.first != "_", let (_, label) = labels.enumerated().first(where: { index, label in
                label != "_" && otherLabels.allSatisfy { !$0.indices.contains(index) || $0[index] != label }
            }) else {
                return nil
            }

            return baseName + label.prefix(1).uppercased() + label.dropFirst()
        }

        let collisions = duplicates(in: names.compactMap { $0 })
        let unnamed = zip(functions, names).filter { function, name in
            name.map { $0 != function.name.text && collisions.contains($0) } ?? true
        }

        guard unnamed.isEmpty else {
            throw DiagnosticsError(diagnostics: unnamed.map { function, _ in
                Diagnostic(node: function, message: SeamDiagnostic.unnamedCase(name: function.seamName))
            })
        }

        return Dictionary(uniqueKeysWithValues: zip(functions.map(\.id), names.compactMap { $0 }))
    }

    static func duplicates(in values: [String]) -> Set<String> {
        Set(Dictionary(grouping: values) { $0 }.filter { $0.value.count > 1 }.keys)
    }

    static func method(_ function: FunctionDeclSyntax, caseName: String, owner: SeamOwner) -> SeamRequirement {
        let parameters = function.signature.parameterClause.parameters.enumerated().map {
            SeamParameter(index: $0.offset, syntax: $0.element)
        }

        let returnClause = function.signature.returnClause
        let returnsValue = returnClause.map { !$0.type.isVoid } ?? false
        let returnsOptional = returnClause?.type.isOptional ?? false
        let target = returnsValue && !returnsOptional ? owner.requiredTarget : owner.optionalTarget
        let arguments = parameters.map(\.argument).joined(separator: ", ")
        let call = parameters.isEmpty ? caseName : "\(caseName)(\(parameters.map(\.local).joined(separator: ", ")))"

        let header = "\(owner.access)func \(function.name.text)"
            + "(\(parameters.map(\.declaration).joined(separator: ", ")))"
            + (returnClause.map { " \($0.trimmedDescription)" } ?? "")

        let forwarding = SeamSource.block(
            (returnsValue ? "let moduleSeamResult = " : "") + "ModuleSeamScope.withCurrent(seamScope)",
            ["\(target).\(function.name.text)(\(arguments))"]
        )

        let body = [
            "let moduleSeamCall = \(owner.name)Call.\(call)",
            "let moduleSeamObserver = seamObserver as? any \(owner.name)Observer",
            "moduleSeamObserver?.observe(moduleSeamCall, phase: .will)",
            forwarding,
            "moduleSeamObserver?.observe(moduleSeamCall, phase: .did)"
        ] + (returnsValue ? ["return moduleSeamResult"] : [])

        return SeamRequirement(
            caseName: caseName,
            payloadTypes: parameters.map(\.payloadType),
            forwardingDeclaration: SeamSource.block(header, body)
        )
    }

    static func property(_ variable: VariableDeclSyntax, owner: SeamOwner) -> SeamRequirement? {
        guard
            let binding = variable.bindings.first,
            let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
            let type = binding.typeAnnotation?.type else {
            return nil
        }

        let header = "\(owner.access)var \(name): \(type.trimmedDescription)"
        let getter = "\(type.isOptional ? owner.optionalTarget : owner.requiredTarget).\(name)"
        let accessors: [String]

        if variable.isSettable {
            let setter = SeamSource.block(
                "if var target = seamTarget as? any \(owner.name)",
                ["target.\(name) = newValue"]
            )

            accessors = [SeamSource.block("get", [getter]), SeamSource.block("set", [setter])]
        } else {
            accessors = [getter]
        }

        return SeamRequirement(
            caseName: nil,
            payloadTypes: [],
            forwardingDeclaration: SeamSource.block(header, accessors)
        )
    }
}

private struct SeamParameter {
    static let payloadStrippedAttributes: Set<String> = ["escaping", "autoclosure", "Sendable"]

    let label: String
    let local: String
    let type: TypeSyntax

    init(index: Int, syntax: FunctionParameterSyntax) {
        let name = (syntax.secondName ?? syntax.firstName).text

        label = syntax.firstName.text
        local = name == "_" ? "moduleSeamArgument\(index)" : name
        type = syntax.type
    }

    var declaration: String {
        label == local ? "\(local): \(type.trimmedDescription)" : "\(label) \(local): \(type.trimmedDescription)"
    }

    var argument: String {
        let value = type.attributeNames.contains("autoclosure") ? "\(local)()" : local
        return label == "_" ? value : "\(label): \(value)"
    }

    var payloadType: String {
        guard let attributed = type.as(AttributedTypeSyntax.self) else {
            return type.trimmedDescription
        }

        let kept = attributed.attributes.filter { element in
            guard case let .attribute(attribute) = element else {
                return true
            }

            return !Self.payloadStrippedAttributes.contains(attribute.attributeName.trimmedDescription)
        }

        return attributed.with(\.attributes, kept).trimmedDescription
    }
}

extension FunctionDeclSyntax {
    var seamName: String {
        signature.parameterClause.parameters.seamName(baseName: name.text)
    }
}

extension FunctionParameterListSyntax {
    func seamName(baseName: String) -> String {
        "\(baseName)(\(map { "\($0.firstName.text):" }.joined()))"
    }
}

extension VariableDeclSyntax {
    var seamName: String {
        bindings.first?.pattern.trimmedDescription ?? "var"
    }

    var seamAccessors: AccessorDeclListSyntax? {
        guard case let .accessors(accessors) = bindings.first?.accessorBlock?.accessors else {
            return nil
        }

        return accessors
    }

    var isSettable: Bool {
        seamAccessors?.contains { $0.accessorSpecifier.tokenKind == .keyword(.set) } ?? false
    }
}

private extension TypeSyntax {
    var isVoid: Bool {
        if let tuple = self.as(TupleTypeSyntax.self) {
            return tuple.elements.isEmpty
        }

        return self.as(IdentifierTypeSyntax.self)?.name.text == "Void"
    }

    var isOptional: Bool {
        if self.is(OptionalTypeSyntax.self) || self.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return true
        }

        return self.as(IdentifierTypeSyntax.self)?.name.text == "Optional"
    }

    var attributeNames: [String] {
        self.as(AttributedTypeSyntax.self)?.attributes.compactMap { element in
            guard case let .attribute(attribute) = element else {
                return nil
            }

            return attribute.attributeName.trimmedDescription
        } ?? []
    }
}
