import Foundation
@testable import novawallet
import Cuckoo
import Operation_iOS

enum PoolsRuntimeFixture {
    case withPools
    case withoutPools

    func createCodingFactory() throws -> RuntimeCoderFactoryProtocol {
        switch self {
        case .withPools:
            try RuntimeCodingServiceStub.createWestendCodingFactory()
        case .withoutPools:
            try RuntimeCodingServiceStub.createBittensorCodingFactory()
        }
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
