import Foundation
@testable import novawallet
import Cuckoo
import Operation_iOS
import SubstrateSdk

enum PoolsRuntimeFixture {
    /// the pallet of pools without the pallet of delegated staking, as runtimes had it at first
    case withPools
    /// the same runtime after an upgrade that brought delegated staking
    case withPoolsAndDelegatedStaking
    case withoutPools

    func createCodingFactory() throws -> RuntimeCoderFactoryProtocol {
        switch self {
        case .withPools:
            return try RuntimeCodingServiceStub.createWestendCodingFactory()
        case .withPoolsAndDelegatedStaking:
            let runtimeMetadataContainer = try RuntimeHelper.createRuntimeMetadata("westend-metadata")
            let typeCatalog = try RuntimeHelper.createTypeRegistryCatalog(
                from: "runtime-default",
                networkName: "runtime-westend",
                runtimeMetadataContainer: runtimeMetadataContainer
            )

            return RuntimeCoderFactory(
                catalog: typeCatalog,
                specVersion: 49,
                txVersion: 4,
                metadata: DelegatedStakingMetadata(metadata: runtimeMetadataContainer.metadata)
            )
        case .withoutPools:
            return try RuntimeCodingServiceStub.createBittensorCodingFactory()
        }
    }
}

/// The metadata of a runtime with the storage of delegators added to it. The fixtures have no runtime with
/// both pallets; the added storage is shaped as the storage of pool members, which is also keyed by account.
private struct DelegatedStakingMetadata: RuntimeMetadataProtocol {
    let metadata: RuntimeMetadataProtocol

    func getStorageMetadata(in moduleName: String, storageName: String) -> StorageEntryMetadata? {
        let delegators = DelegatedStakingPallet.delegatorsPath

        guard moduleName == delegators.moduleName, storageName == delegators.itemName else {
            return metadata.getStorageMetadata(in: moduleName, storageName: storageName)
        }

        let poolMembers = NominationPools.poolMembersPath

        return metadata.getStorageMetadata(in: poolMembers.moduleName, storageName: poolMembers.itemName)
    }

    func getCall(from module: String, with name: String) -> CallMetadata? {
        metadata.getCall(from: module, with: name)
    }

    func getCallByModuleIndex(_ moduleIndex: UInt8, callIndex: UInt8) -> CallMetadata? {
        metadata.getCallByModuleIndex(moduleIndex, callIndex: callIndex)
    }

    func getModuleIndex(_ name: String) -> UInt8? {
        metadata.getModuleIndex(name)
    }

    func getModuleName(by index: UInt8) -> String? {
        metadata.getModuleName(by: index)
    }

    func getCallIndex(in moduleName: String, callName: String) -> UInt8? {
        metadata.getCallIndex(in: moduleName, callName: callName)
    }

    func getConstant(in moduleName: String, constantName: String) -> ModuleConstantMetadata? {
        metadata.getConstant(in: moduleName, constantName: constantName)
    }

    func getEventForModuleIndex(_ moduleIndex: UInt8, eventIndex: UInt32) -> EventMetadata? {
        metadata.getEventForModuleIndex(moduleIndex, eventIndex: eventIndex)
    }

    func getRuntimeApiMethod(for runtimeApiName: String, methodName: String) -> RuntimeApiQueryResult? {
        metadata.getRuntimeApiMethod(for: runtimeApiName, methodName: methodName)
    }

    func getSignedExtensions() -> [String] {
        metadata.getSignedExtensions()
    }

    func getSignedExtensionType(for identifier: String) -> String? {
        metadata.getSignedExtensionType(for: identifier)
    }
}

/// What the registry answers when it is asked for the runtime of a chain
enum PoolsRuntimeState {
    /// the runtime is built
    case ready(PoolsRuntimeFixture)
    /// the chain is followed but its runtime is not built yet; asking for the coder factory would wait
    case notBuilt
    /// the runtime is reported as built but the coder factory request fails
    case failing
    /// the registry has no runtime for the chain
    case missing
}

/// Holds what the registry answers at the moment, so that a test can let a chain change its sync mode or let
/// its runtime get built or upgraded
final class PoolsRegistryStateHolder {
    /// The chain as the registry has it now, which may differ from the one a screen was opened with
    var chain: ChainModel?

    private(set) var runtimeProvider: MockRuntimeProviderProtocol?

    fileprivate let answersChain: Bool
    fileprivate let answersRuntime: Bool

    init(chain: ChainModel?, runtime: PoolsRuntimeState?) throws {
        self.chain = chain
        answersChain = chain != nil
        answersRuntime = runtime != nil

        if let runtime {
            try set(runtime)
        }
    }

    func set(_ state: PoolsRuntimeState) throws {
        let runtimeProvider = MockRuntimeProviderProtocol()

        switch state {
        case let .ready(fixture):
            let codingFactory = try fixture.createCodingFactory()

            stub(runtimeProvider) { stub in
                stub.hasSnapshot.get.thenReturn(true)
                stub.fetchCoderFactoryOperation().then {
                    BaseOperation.createWithResult(codingFactory)
                }
            }
        case .notBuilt:
            stub(runtimeProvider) { stub in
                stub.hasSnapshot.get.thenReturn(false)
            }
        case .failing:
            stub(runtimeProvider) { stub in
                stub.hasSnapshot.get.thenReturn(true)
                stub.fetchCoderFactoryOperation().then {
                    BaseOperation.createWithError(RuntimeProviderError.providerUnavailable)
                }
            }
        case .missing:
            self.runtimeProvider = nil
            return
        }

        self.runtimeProvider = runtimeProvider
    }
}

extension MockChainRegistryProtocol {
    /// Stubs the chain and its runtime only. What is passed as nil is not stubbed at all, so a request for it
    /// fails the test: that is how a test proves that a chain was left alone or that nothing waited for a
    /// runtime.
    func applyingPools(chain: ChainModel?, runtime: PoolsRuntimeState?) throws -> MockChainRegistryProtocol {
        try applyingPools(PoolsRegistryStateHolder(chain: chain, runtime: runtime))
    }

    func applyingPools(_ holder: PoolsRegistryStateHolder) -> MockChainRegistryProtocol {
        stub(self) { stub in
            if holder.answersChain {
                stub.getChain(for: any()).then { _ in
                    holder.chain
                }
            }

            if holder.answersRuntime {
                stub.getRuntimeProvider(for: any()).then { _ in
                    holder.runtimeProvider
                }
            }
        }

        return self
    }
}
