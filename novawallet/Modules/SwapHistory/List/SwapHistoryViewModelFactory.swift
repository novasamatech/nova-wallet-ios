import Foundation
import Foundation_iOS

struct SwapHistoryViewModelParams {
    let model: SwapHistoryModel
    let prices: [AssetModel.PriceId: PriceData]
    let filter: SwapHistoryFilter
    let date: Date
}

protocol SwapHistoryViewModelFactoryProtocol {
    func createSections(from params: SwapHistoryViewModelParams, locale: Locale) -> [TransactionSectionModel]
}

final class SwapHistoryViewModelFactory {
    let balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol
    let timeFormatter: LocalizableResource<DateFormatter>
    let sectionFormatter: LocalizableResource<DateFormatter>
    let calendar: Calendar

    init(
        balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol,
        timeFormatter: LocalizableResource<DateFormatter> = DateFormatter.txHistory,
        sectionFormatter: LocalizableResource<DateFormatter> = DateFormatter.txHistoryDate.localizableResource(),
        calendar: Calendar = .current
    ) {
        self.balanceViewModelFactoryFacade = balanceViewModelFactoryFacade
        self.timeFormatter = timeFormatter
        self.sectionFormatter = sectionFormatter
        self.calendar = calendar
    }
}

extension SwapHistoryViewModelFactory: SwapHistoryViewModelFactoryProtocol {
    func createSections(from params: SwapHistoryViewModelParams, locale: Locale) -> [TransactionSectionModel] {
        let rows = params.model.records
            .filter { params.filter.matches($0, at: params.date) }
            .compactMap { createRow(for: $0, params: params, locale: locale) }

        return TransactionSectionModel.groupedByDay(rows, calendar: calendar) {
            sectionFormatter.value(for: locale).string(from: $0)
        }
    }
}

private extension SwapHistoryViewModelFactory {
    func createRow(
        for record: SwapHistoryRecord,
        params: SwapHistoryViewModelParams,
        locale: Locale
    ) -> TransactionItemViewModel? {
        guard
            let payAsset = params.model.chains[record.payChainAssetId.chainId]?
            .chainAsset(for: record.payChainAssetId.assetId),
            let receiveAsset = params.model.chains[record.receiveChainAssetId.chainId]?
            .chainAsset(for: record.receiveChainAssetId.assetId) else {
            return nil
        }

        let status = record.displayStatus(at: params.date)
        let isCompleted = status == .completed
        let receivedAmount = isCompleted ? record.receivedAmount(precision: receiveAsset.asset.precision) : nil
        let isReceived = receivedAmount != nil
        let isEstimate = isCompleted && !isReceived

        let shownAsset = isCompleted ? receiveAsset : payAsset
        let shownAmount = isCompleted ? receivedAmount ?? record.amountOutEstimate : record.amountIn

        let balance = balanceViewModelFactoryFacade.balanceFromPrice(
            targetAssetInfo: shownAsset.assetDisplayInfo,
            amount: shownAmount.decimal(assetInfo: shownAsset.assetDisplayInfo),
            priceData: shownAsset.asset.priceId.flatMap { params.prices[$0] }
        ).value(for: locale)

        let time = timeFormatter.value(for: locale).string(from: record.createdAt)

        let amountDetails = balance.price.map {
            R.string(preferredLanguages: locale.rLanguages).localizable.walletHistoryAmountDetails($0, time)
        } ?? time

        return TransactionItemViewModel(
            identifier: record.identifier,
            timestamp: Int64(record.createdAt.timeIntervalSince1970),
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonSwapTitle(),
            subtitle: [payAsset.asset.symbol, receiveAsset.asset.symbol].joined(with: .arrow),
            amount: isEstimate ? balance.amount.approximatelyEqual() : balance.amount,
            amountDetails: amountDetails,
            typeViewModel: TransactionTypeViewModel(.swap, isIncome: isReceived, isSigned: isReceived),
            status: status.transactionStatus,
            imageViewModel: R.image.iconSwap().map { StaticImageViewModel(image: $0) }
        )
    }
}

private extension SwapHistoryDisplayStatus {
    var transactionStatus: TransactionHistoryItem.Status {
        switch group {
        case .pending:
            return .pending
        case .completed:
            return .success
        case .failedAndRefunded:
            return .failed
        }
    }
}
