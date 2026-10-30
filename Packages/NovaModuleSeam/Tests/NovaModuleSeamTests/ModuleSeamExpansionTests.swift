#if canImport(NovaModuleSeamMacros)
import NovaModuleSeamMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

final class ModuleSeamExpansionTests: XCTestCase {
    func testExpandsSharedBaseNamesAndEscapingClosures() {
        assertMacroExpansion(
            """
            @ModuleSeam
            protocol ProbeOutput: AnyObject {
                func didReceive(price: Decimal?)
                func didReceive(completion: @escaping () -> Void)
            }
            """,
            expandedSource: """
            protocol ProbeOutput: AnyObject {
                func didReceive(price: Decimal?)
                func didReceive(completion: @escaping () -> Void)
            }

            enum ProbeOutputCall {
                case didReceivePrice(Decimal?)
                case didReceiveCompletion(() -> Void)
            }

            protocol ProbeOutputObserver: AnyObject {
                func observe(_ call: ProbeOutputCall, phase: ModuleSeamPhase)
            }

            protocol ProbeOutputForwarding: ModuleSeamForwarding {
            }

            final class ProbeOutputSeam: ModuleSeamBase, ProbeOutput, ProbeOutputForwarding {
                init(_ target: any ProbeOutput & AnyObject, scope: ModuleSeamScope, role: ModuleSeamRole) {
                    super.init(target: target, scope: scope, role: role)
                }
            }

            extension ProbeOutput where Self: ProbeOutputForwarding {
                func didReceive(price: Decimal?) {
                    let moduleSeamCall = ProbeOutputCall.didReceivePrice(price)
                    let moduleSeamObserver = seamObserver as? any ProbeOutputObserver
                    moduleSeamObserver?.observe(moduleSeamCall, phase: .will)
                    ModuleSeamScope.$current.withValue(seamScope) {
                        (seamTarget as? any ProbeOutput)?.didReceive(price: price)
                    }
                    moduleSeamObserver?.observe(moduleSeamCall, phase: .did)
                }

                func didReceive(completion: @escaping () -> Void) {
                    let moduleSeamCall = ProbeOutputCall.didReceiveCompletion(completion)
                    let moduleSeamObserver = seamObserver as? any ProbeOutputObserver
                    moduleSeamObserver?.observe(moduleSeamCall, phase: .will)
                    ModuleSeamScope.$current.withValue(seamScope) {
                        (seamTarget as? any ProbeOutput)?.didReceive(completion: completion)
                    }
                    moduleSeamObserver?.observe(moduleSeamCall, phase: .did)
                }
            }
            """,
            macros: ["ModuleSeam": ModuleSeamMacro.self]
        )
    }

    func testRejectsGenericRequirement() {
        let message = "@ModuleSeam cannot wrap 'load(_:)': generic requirements are not supported"
        assertMacroExpansion(
            "@ModuleSeam\nprotocol ProbeLoading {\n    func load<T>(_ value: T)\n}",
            expandedSource: "protocol ProbeLoading {\n    func load<T>(_ value: T)\n}",
            diagnostics: [DiagnosticSpec(message: message, line: 3, column: 5)],
            macros: ["ModuleSeam": ModuleSeamMacro.self]
        )
    }
}
#endif
