import Foundation
import Operation_iOS

final class JsonSingleProviderSource<T: Decodable> {
    let url: URL

    private lazy var operationFactory = DataOperationFactory()

    init(url: URL) {
        self.url = url
    }
}

extension JsonSingleProviderSource: SingleValueProviderSourceProtocol {
    typealias Model = T

    func fetchOperation() -> CompoundOperationWrapper<Model?> {
        operationFactory.createFetchWrapper(from: url).mapped { data in
            try JSONDecoder().decode(T.self, from: data)
        }
    }
}
