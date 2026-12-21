import Foundation
import Operation_iOS

enum ConfigMirrorFetchOperationFactory {
    private static let attemptTimeout: TimeInterval = 10

    private static let mirrorSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForResource = attemptTimeout
        return URLSession(configuration: config, delegate: MirrorSessionDelegate(), delegateQueue: nil)
    }()

    static func createWrapper<T>(
        from url: URL,
        original: NetworkOperation<T>,
        mirrorResultFactory: AnyNetworkResultFactory<T>? = nil
    ) -> CompoundOperationWrapper<T> {
        guard let mirrorURL = ConfigMirrorURLResolver.shared.mirrorURL(for: url) else {
            return CompoundOperationWrapper(targetOperation: original)
        }

        let requestFactory = BlockNetworkRequestFactory { [factory = original.requestFactory] in
            var request = try factory.createRequest()
            request.url = mirrorURL
            request.timeoutInterval = min(attemptTimeout, request.timeoutInterval / 2)
            return request
        }

        let factory = mirrorResultFactory ?? original.resultFactory
        let mirror = NetworkOperation(requestFactory: requestFactory, resultFactory: factory)
        mirror.networkSession = mirrorSession
        mirror.resultFactory = AnyNetworkResultFactory { [weak mirror] data, response, error in
            let result = factory.createResult(data: data, response: response, error: error)

            if case .failure = result, error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
               let cache = mirror?.networkSession.configuration.urlCache,
               let request = try? requestFactory.createRequest(),
               let cached = cache.cachedResponse(for: request), cached.data == data {
                cache.removeCachedResponse(for: request)
            }

            return result
        }

        original.addDependency(mirror)
        original.configurationBlock = { [weak original] in
            do {
                original?.result = .success(try mirror.extractNoCancellableResultData())
            } catch BaseOperationError.parentOperationCancelled {
                original?.result = .failure(BaseOperationError.parentOperationCancelled)
            } catch {}
        }

        return CompoundOperationWrapper(targetOperation: original, dependencies: [mirror])
    }
}

private final class MirrorSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
