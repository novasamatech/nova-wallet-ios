import XCTest
import Foundation_iOS
@testable import novawallet

final class TransactionHistoryViewModelFactoryTests: XCTestCase {
    func testTransactionsAreGroupedByDayStartingFromTheLatest() throws {
        // given
        let wallet = AccountGenerator.generateMetaAccount()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let chainAsset = try XCTUnwrap(chain.chainAsset(for: 0))
        let calendar = Calendar.current
        let noon = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))
        let previousNoon = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: noon))

        let transactions = [
            previousNoon,
            noon,
            noon.addingTimeInterval(.secondsInHour)
        ].map { date in
            AssetTransactionGenerator.generateExtrinsic(
                for: wallet,
                chainAsset: chainAsset,
                timestamp: Int64(date.timeIntervalSince1970)
            )
        }

        // when
        let sections = try createSections(from: transactions, wallet: wallet, chainAsset: chainAsset)

        // then
        XCTAssertEqual(
            sections.map { $0.items.map(\.identifier) },
            [
                [transactions[2].identifier, transactions[1].identifier],
                [transactions[0].identifier]
            ]
        )
        XCTAssertEqual(
            sections.map(\.date),
            [calendar.startOfDay(for: noon), calendar.startOfDay(for: previousNoon)]
        )
    }

    func testEmptyHistoryHasNoSections() throws {
        // given
        let wallet = AccountGenerator.generateMetaAccount()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let chainAsset = try XCTUnwrap(chain.chainAsset(for: 0))

        // when
        let sections = try createSections(from: [], wallet: wallet, chainAsset: chainAsset)

        // then
        XCTAssertTrue(sections.isEmpty)
    }
}

// MARK: - Private

private extension TransactionHistoryViewModelFactoryTests {
    func createSections(
        from transactions: [TransactionHistoryItem],
        wallet: MetaAccountModel,
        chainAsset: ChainAsset
    ) throws -> [TransactionSectionModel] {
        let account = try XCTUnwrap(wallet.fetch(for: chainAsset.chain.accountRequest()))

        let factory = TransactionHistoryViewModelFactory(
            chainAsset: chainAsset,
            dateFormatter: DateFormatter.txHistory,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: chainAsset.assetDisplayInfo,
                priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())
            ),
            assetIconViewModelFactory: AssetIconViewModelFactory(),
            groupDateFormatter: DateFormatter.txHistoryDate.localizableResource()
        )

        return factory.createGroupModel(
            transactions,
            priceCalculator: nil,
            address: try account.accountId.toAddress(using: chainAsset.chain.chainFormat),
            locale: Locale(identifier: "en")
        )
    }
}
