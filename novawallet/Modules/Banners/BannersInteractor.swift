import UIKit
import Operation_iOS
import Foundation_iOS
import Keystore_iOS

final class BannersInteractor {
    weak var presenter: BannersInteractorOutputProtocol?

    private let bannersFactory: BannersFetchOperationFactoryProtocol
    private let localizationFactory: BannersLocalizationFactoryProtocol
    private let settingsManager: SettingsManagerProtocol
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol
    private let domain: Banners.Domain
    private let fetchCallStore = CancellableCallStore()

    init(
        domain: Banners.Domain,
        bannersFactory: BannersFetchOperationFactoryProtocol,
        localizationFactory: BannersLocalizationFactoryProtocol,
        settingsManager: SettingsManagerProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.domain = domain
        self.bannersFactory = bannersFactory
        self.localizationFactory = localizationFactory
        self.settingsManager = settingsManager
        self.operationQueue = operationQueue
        self.logger = logger
    }

    deinit {
        fetchCallStore.cancel()
    }
}

// MARK: Private

private extension BannersInteractor {
    func fetchBanners(
        for locale: Locale,
        availableTextWidth: CGFloat
    ) {
        let fullFetchWrapper = createFullFetchWrapper(
            for: locale,
            availableTextWidth: availableTextWidth
        )

        fetchCallStore.cancel()
        executeCancellable(
            wrapper: fullFetchWrapper,
            inOperationQueue: operationQueue,
            backingCallIn: fetchCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(fetchResult):
                self?.presenter?.didReceive(fetchResult)
            case let .failure(error):
                self?.handleFailure(error, source: "fetch")
            }
        }
    }

    func handleFailure(_ error: Error, source: String) {
        let failure = error as NSError
        logger.error("Banners \(domain.rawValue) \(source) failed: \(failure.domain) (\(failure.code))")
        presenter?.didReceive(error)
    }

    func createFullFetchWrapper(
        for locale: Locale,
        availableTextWidth: CGFloat
    ) -> CompoundOperationWrapper<BannersFetchResult> {
        let backgroundImageInfo = CommonImageInfo(
            size: CGSize(width: 343, height: 110),
            scale: UIScreen.main.scale
        )
        let contentImageInfo = CommonImageInfo(
            size: CGSize(width: 126, height: 96),
            scale: UIScreen.main.scale
        )
        let bannersFetchWrapper = bannersFactory.createWrapper(
            backgroundImageInfo: backgroundImageInfo,
            contentImageInfo: contentImageInfo
        )
        let localizationFetchWrapper = localizationFactory.createWrapper(
            for: locale,
            availableWidth: availableTextWidth
        )

        let mergeOperation: ClosureOperation<BannersFetchResult> = ClosureOperation { [weak self] in
            guard let self else {
                throw BaseOperationError.parentOperationCancelled
            }

            let banners = try bannersFetchWrapper.targetOperation.extractNoCancellableResultData()
            let localizations = try localizationFetchWrapper.targetOperation.extractNoCancellableResultData()

            return BannersFetchResult(
                banners: banners,
                closedBanners: settingsManager.closedBanners,
                localizedResources: localizations
            )
        }

        mergeOperation.addDependency(bannersFetchWrapper.targetOperation)
        mergeOperation.addDependency(localizationFetchWrapper.targetOperation)

        let dependencies = bannersFetchWrapper.allOperations + localizationFetchWrapper.allOperations

        return CompoundOperationWrapper(
            targetOperation: mergeOperation,
            dependencies: dependencies
        )
    }
}

// MARK: BannersInteractorInputProtocol

extension BannersInteractor: BannersInteractorInputProtocol {
    func updateResources(
        for locale: Locale,
        availableTextWidth: CGFloat
    ) {
        let localizationFetchWrapper = localizationFactory.createWrapper(
            for: locale,
            availableWidth: availableTextWidth
        )

        fetchCallStore.cancel()
        executeCancellable(
            wrapper: localizationFetchWrapper,
            inOperationQueue: operationQueue,
            backingCallIn: fetchCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(fetchResult):
                self?.presenter?.didReceive(fetchResult)
            case let .failure(error):
                self?.handleFailure(error, source: "localization")
            }
        }
    }

    func setup(
        with locale: Locale,
        availableTextWidth: CGFloat
    ) {
        fetchBanners(
            for: locale,
            availableTextWidth: availableTextWidth
        )
    }

    func refresh(
        for locale: Locale,
        availableTextWidth: CGFloat
    ) {
        fetchBanners(
            for: locale,
            availableTextWidth: availableTextWidth
        )
    }

    func closeBanner(with id: String) {
        var closedBanners = settingsManager.closedBanners
        closedBanners.add(id)
        settingsManager.closedBanners = closedBanners

        presenter?.didReceive(closedBanners)
    }
}
