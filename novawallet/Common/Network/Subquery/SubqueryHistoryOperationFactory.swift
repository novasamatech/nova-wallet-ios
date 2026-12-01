import Foundation
import Operation_iOS
import SubstrateSdk

protocol SubqueryHistoryOperationFactoryProtocol {
    func createWrapper(
        accountId: AccountId,
        count: Int,
        cursor: String?
    ) -> CompoundOperationWrapper<SubqueryHistoryData>
}

enum SubqueryHistoryError: Error {
    /// The history source has no pool rewards in its schema and refused a request that asked for them
    case poolRewardsNotSupported
}

final class SubqueryHistoryOperationFactory {
    let url: URL
    let filter: WalletHistoryFilter
    let assetId: String?
    let poolStakingSupportClosure: () -> CompoundOperationWrapper<Bool>
    let hasSwaps: Bool
    let chainFormat: ChainFormat

    init(
        url: URL,
        filter: WalletHistoryFilter,
        assetId: String?,
        poolStakingSupportClosure: @escaping () -> CompoundOperationWrapper<Bool>,
        hasSwaps: Bool,
        chainFormat: ChainFormat
    ) {
        self.url = url
        self.filter = filter
        self.assetId = assetId
        self.poolStakingSupportClosure = poolStakingSupportClosure
        self.hasSwaps = hasSwaps
        self.chainFormat = chainFormat
    }
}

private extension SubqueryHistoryOperationFactory {
    enum Constants {
        static let poolRewardField = "poolReward"
        static let validationFailedCode = "GRAPHQL_VALIDATION_FAILED"
        static let suggestionSeparator = " Did you mean "
    }

    struct Refusal: Decodable {
        struct Extensions: Decodable {
            let code: String?
        }

        struct Reason: Decodable {
            let message: String
            let extensions: Extensions?
        }

        let errors: [Reason]
    }
}

// MARK: Private

private extension SubqueryHistoryOperationFactory {
    func prepareExtrinsicInclusionFilter() -> String {
        let transferCallNames = ["transfer", "transferKeepAlive", "forceTransfer", "transferAll", "transferAllowDeath"]

        let transferFilters = transferCallNames.map { transferCallName in
            SubqueryContainsFilter(
                fieldName: "extrinsic",
                inner: SubqueryValueFilter(fieldName: "call", value: transferCallName)
            )
        }

        let swapCallNames = ["swapExactTokensForTokens", "swapTokensForExactTokens"]

        let swapFilters = swapCallNames.map { swapCallName in
            SubqueryContainsFilter(
                fieldName: "extrinsic",
                inner: SubqueryValueFilter(fieldName: "call", value: swapCallName)
            )
        }

        return SubqueryInnerFilter(
            inner: SubqueryCompoundFilter.and(
                [
                    SubqueryIsNotNullFilter(fieldName: "extrinsic"),
                    SubqueryNotWithCompoundFilter(
                        inner: .or([
                            SubqueryCompoundFilter.and([
                                SubqueryContainsFilter(
                                    fieldName: "extrinsic",
                                    inner: SubqueryValueFilter(fieldName: "module", value: "balances")
                                ),
                                SubqueryCompoundFilter.or(transferFilters)
                            ]),
                            SubqueryCompoundFilter.and([
                                SubqueryContainsFilter(
                                    fieldName: "extrinsic",
                                    inner: SubqueryValueFilter(fieldName: "module", value: "assetConversion")
                                ),
                                SubqueryCompoundFilter.or(swapFilters)
                            ])
                        ])
                    )
                ]
            )
        ).rawSubqueryFilter()
    }

    func prepareAssetIdFilter(_ assetId: String) -> String {
        """
        {
            assetTransfer: { contains: {assetId: \"\(assetId)\"} }
        }
        """
    }

    func prepareSwapAssetIdFilter(_ assetId: String?) -> String {
        let assetIdOrNative = assetId ?? SubqueryHistoryElement.nativeFeeAssetId

        let filters = [
            SubqueryContainsFilter(
                fieldName: "swap",
                inner: SubqueryValueFilter(fieldName: "assetIdIn", value: assetIdOrNative)
            ),
            SubqueryContainsFilter(
                fieldName: "swap",
                inner: SubqueryValueFilter(fieldName: "assetIdOut", value: assetIdOrNative)
            )
        ]

        return SubqueryInnerFilter(inner: SubqueryCompoundFilter.or(filters)).rawSubqueryFilter()
    }

    func prepareFilter(hasPoolStaking: Bool) -> String {
        var filterStrings: [String] = []

        if filter.contains(.extrinsics) {
            filterStrings.append(prepareExtrinsicInclusionFilter())
        }

        if filter.contains(.rewardsAndSlashes) {
            var childFilters: [SubqueryFilter] = [SubqueryIsNotNullFilter(fieldName: "reward")]

            if hasPoolStaking {
                childFilters.append(SubqueryIsNotNullFilter(fieldName: Constants.poolRewardField))
            }

            let filter = SubqueryInnerFilter(inner:
                SubqueryCompoundFilter.or(childFilters)
            )
            filterStrings.append(filter.rawSubqueryFilter())
        }

        if filter.contains(.transfers) {
            if let assetId = assetId {
                filterStrings.append(prepareAssetIdFilter(assetId))
            } else {
                filterStrings.append("{ transfer: { isNull: false } }")
            }
        }

        if filter.contains(.swaps), hasSwaps {
            filterStrings.append(prepareSwapAssetIdFilter(assetId))
        }

        return filterStrings.joined(separator: ",")
    }

    func createQuery(
        _ accountId: AccountId,
        count: Int,
        cursor: String?,
        hasPoolStaking: Bool
    ) throws -> String {
        var address = try accountId.toAddress(using: chainFormat)
        var legacyAddress = try address.toLegacySubstrateAddress(for: chainFormat)

        if case .ethereum = chainFormat {
            address = address.toEthereumAddressWithChecksum() ?? address
            legacyAddress = legacyAddress?.toEthereumAddressWithChecksum() ?? legacyAddress
        }

        let after = cursor.map { "\"\($0)\"" } ?? "null"
        let transferField = assetId != nil ? "assetTransfer" : "transfer"
        let filterString = prepareFilter(hasPoolStaking: hasPoolStaking)
        let poolRewardField = hasPoolStaking ? Constants.poolRewardField : ""
        let swapField = hasSwaps ? "swap" : ""
        let addressFilter = if let legacyAddress {
            "address: { in: [\"\(address)\", \"\(legacyAddress)\"] }"
        } else {
            "address: { equalTo: \"\(address)\"}"
        }

        return """
        {
            historyElements(
                 after: \(after),
                 first: \(count),
                 orderBy: TIMESTAMP_DESC,
                 filter: {
                     \(addressFilter),
                     or: [
                        \(filterString)
                     ]
                 }
             ) {
                 pageInfo {
                     startCursor,
                     endCursor
                 },
                 nodes {
                     id
                     blockNumber
                     extrinsicIdx
                     extrinsicHash
                     timestamp
                     address
                     reward
                     extrinsic
                     \(transferField)
                     \(poolRewardField)
                     \(swapField)
                 }
             }
        }
        """
    }

    // The query is built when the request starts: only then it is known whether pool rewards are asked for
    func createFetchOperation(
        accountId: AccountId,
        count: Int,
        cursor: String?,
        hasPoolStakingClosure: @escaping () throws -> Bool
    ) -> NetworkOperation<SubqueryHistoryData> {
        let requestFactory = BlockNetworkRequestFactory {
            let queryString = try self.createQuery(
                accountId,
                count: count,
                cursor: cursor,
                hasPoolStaking: hasPoolStakingClosure()
            )

            var request = URLRequest(url: self.url)

            let info = JSON.dictionaryValue(["query": JSON.stringValue(queryString)])
            request.httpBody = try JSONEncoder().encode(info)
            request.setValue(
                HttpContentType.json.rawValue,
                forHTTPHeaderField: HttpHeaderKey.contentType.rawValue
            )

            request.httpMethod = HttpMethod.post.rawValue

            return request
        }

        return NetworkOperation(
            requestFactory: requestFactory,
            resultFactory: AnyNetworkResultFactory(block: createProcessingBlock())
        )
    }

    // The source answers so when a field or a filter of the request is not in its schema; a request refused
    // for any other reason, a malformed one included, is not a matter of pool rewards
    static func isPoolRewardsRefusal(_ data: Data) -> Bool {
        let refusal: Refusal

        do {
            refusal = try JSONDecoder().decode(Refusal.self, from: data)
        } catch {
            return false
        }

        return !refusal.errors.isEmpty && refusal.errors.allSatisfy { reason in
            // "Did you mean ..." names fields the source does have, not the one it refused
            let refusedPart = reason.message.components(separatedBy: Constants.suggestionSeparator).first

            return reason.extensions?.code == Constants.validationFailedCode &&
                refusedPart?.contains("\"\(Constants.poolRewardField)\"") == true
        }
    }
}

extension SubqueryHistoryOperationFactory: SubqueryHistoryOperationFactoryProtocol {
    func createWrapper(
        accountId: AccountId,
        count: Int,
        cursor: String?
    ) -> CompoundOperationWrapper<SubqueryHistoryData> {
        let poolStakingSupportWrapper = poolStakingSupportClosure()

        let fetchOperation = createFetchOperation(accountId: accountId, count: count, cursor: cursor) {
            try poolStakingSupportWrapper.targetOperation.extractNoCancellableResultData()
        }

        fetchOperation.addDependency(poolStakingSupportWrapper.targetOperation)

        // A source without pool rewards in its schema refuses the whole request, transfers included. That
        // refusal alone is answered with one more request without pool rewards, any other result is final.
        let fallbackOperation = createFetchOperation(accountId: accountId, count: count, cursor: cursor) { false }

        fallbackOperation.configurationBlock = {
            do {
                let history = try fetchOperation.extractNoCancellableResultData()

                fallbackOperation.result = .success(history)
            } catch SubqueryHistoryError.poolRewardsNotSupported {
                // no result is set, so the operation sends its request
            } catch {
                fallbackOperation.result = .failure(error)
            }
        }

        fallbackOperation.addDependency(fetchOperation)

        return poolStakingSupportWrapper
            .insertingTail(operation: fetchOperation)
            .insertingTail(operation: fallbackOperation)
    }

    private func createProcessingBlock() -> NetworkResultFactoryBlock<SubqueryHistoryData> {
        { data, response, error in
            if let connectionError = error {
                return .failure(connectionError)
            }

            if let data, Self.isPoolRewardsRefusal(data) {
                return .failure(SubqueryHistoryError.poolRewardsNotSupported)
            }

            if let error = Self.createError(from: response) {
                return .failure(error)
            }

            guard let data = data else {
                return .failure(NetworkBaseError.unexpectedEmptyData)
            }

            do {
                let history = try Self.decodeHistory(from: data)
                return .success(history)
            } catch {
                return .failure(error)
            }
        }
    }

    private static func decodeHistory(from data: Data) throws -> SubqueryHistoryData {
        let response = try JSONDecoder().decode(
            SubqueryResponse<SubqueryHistoryData>.self,
            from: data
        )
        switch response {
        case let .errors(error):
            throw error
        case let .data(response):
            return response
        }
    }

    private static func createError(from response: URLResponse?) -> Error? {
        guard let httpUrlResponse = response as? HTTPURLResponse else {
            return NetworkBaseError.unexpectedResponseObject
        }

        switch httpUrlResponse.statusCode {
        case 200, 201:
            return nil
        case 400:
            return NetworkResponseError.invalidParameters
        case 401:
            return NetworkResponseError.authorizationError
        case 404:
            return NetworkResponseError.resourceNotFound
        case 500:
            return NetworkResponseError.internalServerError
        default:
            return NetworkResponseError.unexpectedStatusCode
        }
    }
}
