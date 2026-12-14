import UIKit

struct SwapOperationViewModel {
    enum Action {
        case repeatOperation
        case contactSupport
    }

    let time: String
    let status: SwapHistoryDisplayStatus
    let amount: BalanceViewModelProtocol
    let details: OperationSwapDetailsViewModel
    let action: Action?
}

struct SwapOperationRecipientViewModel {
    let walletName: String
    let details: String
}

struct SwapOperationContext {
    let record: SwapHistoryRecord
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let feeAsset: ChainAsset?
    let depositAsset: ChainAsset
    let chains: [ChainModel.Id: ChainModel]
    let currencyId: Int?
    let wallet: MetaAccountModel
    let presentation: SwapOrderPresentation

    var order: ExchangerOrderRecord? { record.order }
    var status: SwapHistoryDisplayStatus { presentation.status }
    var receivedAmount: Balance? { presentation.receivedAmount }
    var refundedAmount: Balance? { presentation.refundedAmount }

    var depositTxHash: String? {
        guard let order else {
            return record.status == .completed ? nil : record.txHashes.last?.hash
        }

        return order.depositTxHash
    }

    func price(for chainAsset: ChainAsset) -> PriceData? {
        record.fiatPrice(of: chainAsset.chainAssetId, currencyId: currencyId)
    }
}

struct SwapOperationStatusViewModel {
    let title: String
    let color: UIColor?
    let icon: UIImage?

    init(status: SwapHistoryDisplayStatus, locale: Locale) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let pendingIcon = R.image.iconPending()?.withRenderingMode(.alwaysTemplate)
            .tinted(with: R.color.colorIconSecondary()!)

        switch status {
        case .pending:
            title = strings.transactionStatusPending()
            color = R.color.colorTextSecondary()
            icon = pendingIcon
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
