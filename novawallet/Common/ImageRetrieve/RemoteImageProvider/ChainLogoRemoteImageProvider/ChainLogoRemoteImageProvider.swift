import Foundation
import Kingfisher
import Operation_iOS
import UIKit

struct ChainLogoRemoteImageProvider: RemoteImageProvider {
    typealias ImageInfo = ChainLogoImageInfo

    let imageManager: KingfisherManager

    func downloadImageOperation(using imageInfo: ImageInfo) -> BaseOperation<UIImage> {
        createDownloadOperation(
            url: imageInfo.url,
            processor: SVGImageProcessor() |> ResizingImageProcessor(referenceSize: imageInfo.scaledSize),
            imageManager: imageManager,
            cacheKey: imageInfo.type?.cacheKey
        ) { image in
            guard case .remoteTransparent = imageInfo.type else {
                return image
            }

            return image.redrawWithBackground(
                color: R.color.colorTextPrimaryOnWhite()!,
                shape: .circle
            )
        }
    }
}
