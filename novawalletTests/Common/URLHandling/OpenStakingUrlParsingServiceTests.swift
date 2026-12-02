import XCTest
import Cuckoo
import Operation_iOS
@testable import novawallet

final class OpenStakingUrlParsingServiceTests: XCTestCase {
    private let chain = ChainModelGenerator.generateChain(
        generatingAssets: 2,
        addressPrefix: 42,
        hasStaking: true
    )

    func testLinkWithoutQueryOpensDashboard() throws {
        let result = parse(url: URL(string: "novawallet://nova/open/staking")!, chains: [])

        guard case let .success(.staking(navigation)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }

        XCTAssertNil(navigation)
    }

    func testLinkWithChainAndAssetOpensStakingForAsset() throws {
        let url = URL(string: "novawallet://nova/open/staking?chainId=\(chain.chainId)&assetId=1")!

        let result = parse(url: url, chains: [chain])

        guard case let .success(.staking(navigation)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }

        XCTAssertEqual(navigation, StakingNavigation(chainAssetId: ChainAssetId(chainId: chain.chainId, assetId: 1)))
    }

    func testAssetIdDefaultsToNativeAsset() throws {
        let url = URL(string: "novawallet://nova/open/staking?chainid=\(chain.chainId)")!

        let result = parse(url: url, chains: [chain])

        guard case let .success(.staking(navigation)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }

        XCTAssertEqual(navigation?.chainAssetId, ChainAssetId(chainId: chain.chainId, assetId: 0))
    }

    func testUnknownChainFails() throws {
        let url = URL(string: "novawallet://nova/open/staking?chainId=\(KnowChainId.bittensor)")!

        let result = parse(url: url, chains: [chain])

        guard case .failure(.openStakingScreen(.chainNotFound)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }
    }

    func testUnknownAssetFails() throws {
        let url = URL(string: "novawallet://nova/open/staking?chainId=\(chain.chainId)&assetId=7")!

        let result = parse(url: url, chains: [chain])

        guard case .failure(.openStakingScreen(.assetNotFound)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }
    }

    func testAssetWithoutStakingFails() throws {
        let plainChain = ChainModelGenerator.generateChain(
            generatingAssets: 1,
            addressPrefix: 42,
            hasStaking: false
        )

        let url = URL(string: "novawallet://nova/open/staking?chainId=\(plainChain.chainId)")!

        let result = parse(url: url, chains: [plainChain])

        guard case .failure(.openStakingScreen(.stakingNotSupported)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }
    }

    // A DApp is worth a try for an asset the app knows but offers no staking for, not for an asset that
    // does not exist
    func testOnlyUnsupportedStakingSuggestsDApp() {
        let locale = Locale(identifier: "en")
        let notSupported = "Staking is not supported for this asset"

        XCTAssertEqual(
            OpenScreenUrlParsingError.StakingScreenError.stakingNotSupported.message(locale: locale),
            notSupported + ". Try staking through a DApp."
        )

        XCTAssertEqual(
            OpenScreenUrlParsingError.StakingScreenError.assetNotFound.message(locale: locale),
            notSupported
        )
    }

    // The message of an asset that does not exist is the one the app had before the hint about a DApp was
    // written, so it is translated. The hint has its own key, which a language gets with a localisation
    // run: until then that language shows the message without the hint. A key that a language lacks comes
    // back as the key itself, and that must never be shown.
    private let hintKey = "deeplink.error.staking.not.supported.dapp.hint.message"

    func testMessagesAreNeverRawKeysInAnyLanguage() {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }

        XCTAssertEqual(languages.count, 14)

        let errors: [OpenScreenUrlParsingError.StakingScreenError] = [.assetNotFound, .stakingNotSupported]
        let keys = ["deeplink.error.staking.not.supported.message", hintKey]

        for language in languages {
            for error in errors {
                let message = error.message(locale: Locale(identifier: language))

                XCTAssertEqual(message?.isEmpty, false, "\(language) \(error)")
                XCTAssertEqual(message.map { keys.contains($0) }, false, "\(language) \(error)")
            }
        }
    }

    func testLanguageWithoutHintShowsTranslatedMessageWithoutIt() throws {
        let languageWithoutHint = Bundle.main.localizations.first { language in
            guard
                language != "Base",
                let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                let bundle = Bundle(path: path) else {
                return false
            }

            return bundle.localizedString(forKey: hintKey, value: nil, table: "Localizable") == hintKey
        }

        // once a localisation run has given the hint to every language there is nothing left to fall back from
        guard let language = languageWithoutHint else {
            throw XCTSkip("Every language has the hint")
        }

        let locale = Locale(identifier: language)

        XCTAssertEqual(
            OpenScreenUrlParsingError.StakingScreenError.stakingNotSupported.message(locale: locale),
            OpenScreenUrlParsingError.StakingScreenError.assetNotFound.message(locale: locale)
        )
    }

    // MARK: - Private

    private func parse(
        url: URL,
        chains: [ChainModel]
    ) -> Result<UrlHandlingScreen, OpenScreenUrlParsingError> {
        let chainRegistry = MockChainRegistryProtocol()

        stub(chainRegistry) { stub in
            when(
                stub.chainsSubscribe(
                    any(),
                    runningInQueue: any(),
                    filterStrategy: any(),
                    updateClosure: any()
                )
            ).then { _, _, _, updateClosure in
                updateClosure(chains.map { DataProviderChange.insert(newItem: $0) })
            }

            when(stub.chainsUnsubscribe(any())).thenDoNothing()
        }

        let service = OpenStakingUrlParsingService(chainRegistry: chainRegistry)

        let expectation = XCTestExpectation()
        var parsingResult: Result<UrlHandlingScreen, OpenScreenUrlParsingError>?

        service.parse(url: url) { result in
            parsingResult = result
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1)

        return parsingResult ?? .failure(.openStakingScreen(.chainNotFound))
    }
}
