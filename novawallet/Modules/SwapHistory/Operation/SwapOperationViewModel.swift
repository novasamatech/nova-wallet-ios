import UIKit
import Kingfisher

struct SwapOperationViewModel {
    enum Action {
        case repeatOperation
        case contactSupport
    }

    let time: String
    let status: SwapHistoryDisplayStatus
    let amount: BalanceViewModelProtocol
    let details: OperationSwapViewModel
    let action: Action?
}

struct SwapOperationRecipientViewModel {
    let walletName: String
    let details: String
}

typealias SwapOperationContextObservable = Observable<NotEqualWrapper<SwapOperationContext>>

struct SwapOperationContext {
    let record: SwapHistoryRecord
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let feeAsset: ChainAsset?
    let depositAsset: ChainAsset
    let chains: [ChainModel.Id: ChainModel]
    let prices: SwapHistoryPrices?
    let wallet: MetaAccountModel
    let presentation: SwapOrderPresentation

    var order: ExchangerOrderRecord? { record.order }
    var status: SwapHistoryDisplayStatus { presentation.status }
    var receivedAmount: Balance? { presentation.receivedAmount }
    var refundedAmount: Balance? { presentation.refundedAmount }

    var depositTxHash: SwapHistoryTxHash? { record.displayTxHash }

    func price(for chainAsset: ChainAsset) -> PriceData? {
        prices?.price(for: chainAsset, at: record.createdAt)
    }
}

struct SwapOperationStatusViewModel {
    let title: String
    let color: UIColor?
    let icon: UIImage?

    init(status: SwapHistoryDisplayStatus, locale: Locale, showsStages: Bool = false) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let pendingIcon = R.image.iconPending()?.withRenderingMode(.alwaysTemplate)
            .tinted(with: R.color.colorIconSecondary()!)

        switch status {
        case .pending:
            title = strings.transactionStatusPending()
            color = showsStages ? R.color.colorButtonTextAccent() : R.color.colorTextSecondary()
            let size = CGSize(width: 12, height: 12)
            icon = showsStages ? R.image.countdownTimerImage()?.kf.resize(to: size) : pendingIcon
        case .onHold:
            title = strings.swapsExchangeStatusOnHold()
            color = R.color.colorTextWarning()
            icon = R.image.iconWarningFilled()
        case .completed:
            title = strings.transactionStatusCompleted()
            color = R.color.colorTextPositive()
            icon = R.image.iconAlgoItem()
        case .failed:
            title = strings.transactionStatusFailed()
            color = R.color.colorTextNegative()
            icon = R.image.iconErrorFilled()
        case .refunded:
            title = strings.swapsExchangeStatusRefunded()
            color = R.color.colorTextSecondary()
            icon = R.image.iconRefundStatus()
        case .expired:
            title = strings.commonStatusExpired()
            color = R.color.colorTextNegative()
            icon = R.image.iconErrorFilled()
        case .resultUnknown:
            title = strings.swapsHistoryStatusUnknown()
            color = R.color.colorTextSecondary()
            icon = pendingIcon
        case .statusUnavailable:
            title = strings.swapsExchangeStatusUnavailable()
            color = R.color.colorTextWarning()
            icon = Self.createStatusUnavailableIcon()
        }
    }
}

private extension SwapOperationStatusViewModel {
    static func createStatusUnavailableIcon() -> UIImage {
        let size = CGSize(width: 16, height: 16)
        let glyph = NSAttributedString(
            string: "!",
            attributes: [.font: UIFont.semiBoldFootnote, .foregroundColor: R.color.colorTextWarning()!]
        )
        let glyphSize = glyph.size()

        return UIGraphicsImageRenderer(size: size).image { context in
            R.color.colorWarningBlockBackground()!.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))

            glyph.draw(
                at: CGPoint(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2)
            )
        }
    }
}
