import Foundation

final class AHMInfoInteractor {
    weak var presenter: AHMInfoInteractorOutputProtocol?

    private let info: AHMRemoteData
    private let chainRegistry: ChainRegistryProtocol

    init(
        info: AHMRemoteData,
        chainRegistry: ChainRegistryProtocol
    ) {
        self.info = info
        self.chainRegistry = chainRegistry
    }
}

// MARK: - AHMInfoInteractorInputProtocol

extension AHMInfoInteractor: AHMInfoInteractorInputProtocol {
    func setup() {
        if let sourceChain = chainRegistry.getChain(for: info.sourceData.chainId) {
            presenter?.didReceive(sourceChain: sourceChain)
        }

        if let destinationChain = chainRegistry.getChain(for: info.destinationData.chainId) {
            presenter?.didReceive(destinationChain: destinationChain)
        }
    }
}
