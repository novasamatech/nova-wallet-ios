import Foundation
import Kingfisher
import Operation_iOS
import UIKit

struct CommonRemoteImageProvider: RemoteImageProvider {
    typealias ImageInfo = CommonImageInfo

    let imageManager: KingfisherManager

    func downloadImageOperation(using imageInfo: ImageInfo) -> BaseOperation<UIImage> {
        createDownloadOperation(
            url: imageInfo.url,
            processor: DefaultImageProcessor() |> ResizingImageProcessor(referenceSize: imageInfo.scaledSize),
            imageManager: imageManager,
            cacheKey: imageInfo.cacheKey
        )
    }
}
