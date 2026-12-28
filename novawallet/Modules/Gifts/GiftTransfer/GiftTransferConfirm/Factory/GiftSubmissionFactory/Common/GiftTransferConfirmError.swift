import Foundation

struct GiftTransferConfirmError: Error {
    let giftAccountId: AccountId
    let underlyingError: Error?
    let canRollback: Bool

    static func evmFailure(giftAccountId: AccountId, underlyingError: Error?) -> Self {
        if case let EvmTrackedSubmissionError.beforeBroadcast(error)? = underlyingError {
            return Self(giftAccountId: giftAccountId, underlyingError: error, canRollback: true)
        }

        return Self(giftAccountId: giftAccountId, underlyingError: underlyingError, canRollback: false)
    }

    static func substrateFailure(giftAccountId: AccountId, underlyingError: Error?) -> Self {
        Self(
            giftAccountId: giftAccountId,
            underlyingError: underlyingError,
            canRollback: !(underlyingError is FinalExtrinsicStatusError)
        )
    }

    private init(giftAccountId: AccountId, underlyingError: Error?, canRollback: Bool) {
        self.giftAccountId = giftAccountId
        self.underlyingError = underlyingError
        self.canRollback = canRollback
    }
}

extension GiftTransferConfirmError: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        return ErrorContent(title: strings.commonErrorGeneralTitle(), message: strings.commonTransactionFailed())
    }
}
