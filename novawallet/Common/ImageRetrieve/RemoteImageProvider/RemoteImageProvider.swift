import Kingfisher
import Operation_iOS
import UIKit

protocol RemoteImageProvider {
    associatedtype ImageInfo

    func downloadImageOperation(using imageInfo: ImageInfo) -> BaseOperation<UIImage>
}

extension RemoteImageProvider {
    func createDownloadOperation(
        url: URL?,
        processor: ImageProcessor,
        imageManager: KingfisherManager,
        cacheKey: String?,
        transform: @escaping (UIImage) -> UIImage = { $0 }
    ) -> BaseOperation<UIImage> {
        guard let url else {
            return .createWithError(ImageRetrievingError.logoDownloadError)
        }

        let image = ConfigMirrorImageSource(url: url)
        // The providers manage their own keys for the final, transformed image.
        let options: KingfisherOptionsInfo = [
            .processor(processor), .forceRefresh, .cacheMemoryOnly, .memoryCacheExpiration(.expired)
        ] + image.options

        var task: DownloadTask?

        return AsyncClosureOperation(operationClosure: { completion in
            let handleResult: (Result<RetrieveImageResult, KingfisherError>) -> Void = { result in
                task = nil

                guard case let .success(value) = result, value.image.cgImage != nil else {
                    completion(.failure(ImageRetrievingError.logoDownloadError))
                    return
                }

                let resultImage = transform(value.image)

                if let cacheKey {
                    imageManager.cache.store(
                        resultImage,
                        forKey: cacheKey,
                        options: KingfisherParsedOptionsInfo(.cacheOptions)
                    )
                }

                completion(.success(resultImage))
            }

            // Kingfisher delivers task replacements on its callback queue (main by default).
            DispatchQueue.main.async {
                task = imageManager.retrieveImage(
                    with: image.source,
                    options: options,
                    downloadTaskUpdated: { task = $0 },
                    completionHandler: handleResult
                )
            }
        }, cancelationClosure: {
            DispatchQueue.main.async {
                task?.cancel()
                task = nil
            }
        })
    }
}
