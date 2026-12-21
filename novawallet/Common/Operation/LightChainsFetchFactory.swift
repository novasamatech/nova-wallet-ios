import Foundation
import Operation_iOS

protocol LightChainsFetchFactoryProtocol {
    func createWrapper() -> CompoundOperationWrapper<[LightChainModel]>
}

class LightChainsFetchFactory {
    private let dataFetchFactory: DataOperationFactoryProtocol

    init(dataFetchFactory: any DataOperationFactoryProtocol) {
        self.dataFetchFactory = dataFetchFactory
    }
}

extension LightChainsFetchFactory: LightChainsFetchFactoryProtocol {
    func createWrapper() -> CompoundOperationWrapper<[LightChainModel]> {
        let url = ApplicationConfig.shared.preConfiguredLightChainListURL

        return dataFetchFactory.createFetchWrapper(from: url).mapped { data in
            try JSONDecoder().decode([LightChainModel].self, from: data)
        }
    }
}
