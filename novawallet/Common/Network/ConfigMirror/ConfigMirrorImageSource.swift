import Foundation
import Kingfisher

struct ConfigMirrorImageSource {
    let source: Source
    let options: KingfisherOptionsInfo

    init(url: URL) {
        guard let mirrorURL = ConfigMirrorURLResolver.shared.mirrorURL(for: url) else {
            source = url.convertToSource()
            options = []
            return
        }

        source = .network(Kingfisher.ImageResource(downloadURL: mirrorURL, cacheKey: url.cacheKey))
        // Kingfisher reuses the options for the alternative source.
        options = [
            .alternativeSources([url.convertToSource()]),
            .requestModifier(AnyModifier { request in
                guard request.url == mirrorURL else { return request }

                var request = request
                request.timeoutInterval = min(10, request.timeoutInterval / 2)
                return request
            }),
            .redirectHandler(AnyRedirectHandler { _, response, request, completion in
                completion(response.url == mirrorURL ? nil : request)
            })
        ]
    }
}
