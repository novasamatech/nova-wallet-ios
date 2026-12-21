import Foundation
import Operation_iOS

protocol DataOperationFactoryProtocol {
    func createFetchWrapper(from url: URL) -> CompoundOperationWrapper<Data>
}

final class DataOperationFactory: DataOperationFactoryProtocol {
    let timeout: TimeInterval?
    let ignoresCache: Bool

    init(timeout: TimeInterval? = nil, ignoresCache: Bool = false) {
        self.timeout = timeout
        self.ignoresCache = ignoresCache
    }

    func createFetchWrapper(from url: URL) -> CompoundOperationWrapper<Data> {
        let requestFactory = BlockNetworkRequestFactory { [timeout, ignoresCache] in
            var request = URLRequest(url: url)
            request.httpMethod = HttpMethod.get.rawValue

            if let timeout {
                request.timeoutInterval = timeout
            }

            if ignoresCache {
                request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            }

            return request
        }

        let original = NetworkOperation(
            requestFactory: requestFactory,
            resultFactory: AnyNetworkResultFactory<Data> { $0 }
        )

        // Raw file consumers decode after this wrapper has already selected a source.
        let mirrorResultFactory = AnyNetworkResultFactory<Data> { data in
            guard !data.isEmpty else {
                throw NetworkBaseError.unexpectedEmptyData
            }

            if url.pathExtension.lowercased() == "json" {
                _ = try JSONSerialization.jsonObject(with: data)
            }

            return data
        }

        return ConfigMirrorFetchOperationFactory.createWrapper(
            from: url,
            original: original,
            mirrorResultFactory: mirrorResultFactory
        )
    }
}
