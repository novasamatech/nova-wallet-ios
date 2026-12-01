import Foundation

protocol OpenScreenUrlParsingServiceProtocol: AnyObject {
    func parse(
        url: URL,
        completion: @escaping (Result<UrlHandlingScreen, OpenScreenUrlParsingError>) -> Void
    )
    func cancel()
}

enum OpenScreenUrlParsingError: Error {
    case openGovScreen(GovScreenError)
    case openDAppScreen(DAppError)
    case openAHMScreen(AHMError)
    case cardScreen(CardError)
    case openGiftClaimScreen(GiftClaimError)
    case openStakingScreen(StakingScreenError)

    enum StakingScreenError: Error {
        case chainNotFound
        case assetNotFound
        case stakingNotSupported
    }

    enum GovScreenError: Error {
        case govTypeIsNotSpecified
        case invalidChainId
        case invalidReferendumId
        case chainNotSupportsGovType(type: String)
        case chainNotSupportsGov
        case chainNotFound
    }

    enum DAppError: Error {
        case invalidURL
        case loadListFailed
        case unknownURL
    }

    enum CardError: Error {
        case unsupportedProvider
    }

    enum AHMError: Error {
        case migrationDataNotFound
    }

    enum GiftClaimError: Error {
        case invalidURL
        case chainNotFound
        case alreadyClaimed
    }

    func message(locale: Locale) -> String? {
        switch self {
        case let .openGovScreen(govScreenError):
            govScreenError.message(locale: locale)
        case let .openDAppScreen(dAppError):
            dAppError.message(locale: locale)
        case let .openAHMScreen(ahmError):
            ahmError.message(locale: locale)
        case let .openGiftClaimScreen(giftError):
            giftError.message(locale: locale)
        case let .openStakingScreen(stakingError):
            stakingError.message(locale: locale)
        case .cardScreen:
            nil
        }
    }
}

extension OpenScreenUrlParsingError.StakingScreenError {
    func message(locale: Locale) -> String? {
        let languages = locale.rLanguages

        return switch self {
        case .chainNotFound:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidChainIdMessage()
        case .assetNotFound:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorStakingNotSupportedMessage()
        case .stakingNotSupported:
            // the asset exists but the app offers no staking for it: only here a DApp is worth a try
            R.string(preferredLanguages: languages).localizable.deeplinkErrorStakingNotSupportedDappHintMessage()
        }
    }
}

extension OpenScreenUrlParsingError.GovScreenError {
    func message(locale: Locale) -> String {
        let languages = locale.rLanguages

        return switch self {
        case .govTypeIsNotSpecified:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorNoGovernanceTypeMessage()
        case .invalidChainId:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidChainIdMessage()
        case .invalidReferendumId:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidReferendumIdMessage()
        case .chainNotSupportsGovType, .chainNotSupportsGov:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidGovernanceTypeMessage()
        case .chainNotFound:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidChainIdMessage()
        }
    }
}

extension OpenScreenUrlParsingError.DAppError {
    func message(locale: Locale) -> String? {
        let languages = locale.rLanguages

        return switch self {
        case .invalidURL:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidDappUrlMessage()
        case .loadListFailed, .unknownURL:
            nil
        }
    }
}

extension OpenScreenUrlParsingError.AHMError {
    func message(locale: Locale) -> String? {
        let languages = locale.rLanguages

        return switch self {
        case .migrationDataNotFound:
            R.string(
                preferredLanguages: languages
            ).localizable.ahmInfoNotFoundError()
        }
    }
}

extension OpenScreenUrlParsingError.GiftClaimError {
    func message(locale: Locale) -> String? {
        let languages = locale.rLanguages

        return switch self {
        case .invalidURL:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidDappUrlMessage()
        case .chainNotFound:
            R.string(preferredLanguages: languages).localizable.deeplinkErrorInvalidDappUrlMessage()
        case .alreadyClaimed:
            R.string(preferredLanguages: languages).localizable.giftErrorAlreadyClaimedMessage()
        }
    }
}
