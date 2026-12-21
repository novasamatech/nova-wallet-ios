import Foundation
import Operation_iOS

protocol DataOperationFactoryProtocol {
    func createFetchWrapper(from url: URL) -> CompoundOperationWrapper<Data>
    func createFetchWrapper<T>(
        from url: URL,
        transform: @escaping (Data) throws -> T
    ) -> CompoundOperationWrapper<T>
}

final class DataOperationFactory: DataOperationFactoryProtocol {
    let timeout: TimeInterval?
    let ignoresCache: Bool

    init(timeout: TimeInterval? = nil, ignoresCache: Bool = false) {
        self.timeout = timeout
        self.ignoresCache = ignoresCache
    }

    func createFetchWrapper(from url: URL) -> CompoundOperationWrapper<Data> {
        let original = NetworkOperation(
            requestFactory: createRequestFactory(from: url),
            resultFactory: AnyNetworkResultFactory<Data> { $0 }
        )

        // Runtime files are consumed as bytes, without a model decoder.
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

    func createFetchWrapper<T>(
        from url: URL,
        transform: @escaping (Data) throws -> T
    ) -> CompoundOperationWrapper<T> {
        let original = NetworkOperation(
            requestFactory: createRequestFactory(from: url),
            resultFactory: AnyNetworkResultFactory(processingBlock: transform)
        )

        return ConfigMirrorFetchOperationFactory.createWrapper(from: url, original: original)
    }

    private func createRequestFactory(from url: URL) -> BlockNetworkRequestFactory {
        BlockNetworkRequestFactory { [timeout, ignoresCache] in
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
    }
}
