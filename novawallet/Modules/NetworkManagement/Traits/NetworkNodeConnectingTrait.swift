import Foundation
import SubstrateSdk

protocol NetworkNodeConnectingTrait: AnyObject, WebSocketEngineDelegate {
    var chainRegistry: ChainRegistryProtocol { get }
    var connectionFactory: ConnectionFactoryProtocol { get }
}

extension NetworkNodeConnectingTrait {
    func connect(
        to node: ChainNodeModel,
        replacing existingNode: ChainNodeModel?,
        chain: ChainNodeConnectable,
        urlPredicate: NSPredicate
    ) throws -> ChainConnection {
        if let existingNode = findExistingNode(with: node.url, for: chain.chainId, ignoring: existingNode) {
            throw NetworkNodeConnectingError.alreadyExists(
                node: existingNode.node,
                chain: existingNode.chain
            )
        }

        let isEthereum = chain.chainId == KnowChainId.ethereum
        let candidate = isEthereum ? node.url.lowercased() : node.url
        guard urlPredicate.evaluate(with: candidate),
              !isEthereum || node.getUrl(for: chain.chainId)?.isEligibleEthereumSocket == true else {
            throw NetworkNodeConnectingError.wrongFormat
        }

        return try connectionFactory.createConnection(
            for: node,
            chain: chain,
            delegate: self
        )
    }

    private func findExistingNode(
        with url: String,
        for chainId: ChainModel.Id,
        ignoring replacedNode: ChainNodeModel?
    ) -> (node: ChainNodeModel, chain: ChainModel)? {
        guard let chainIds = chainRegistry.availableChainIds else { return nil }

        for id in chainIds {
            guard let chain = chainRegistry.getChain(for: id) else { continue }

            let match: ChainNodeModel?
            if id == chainId {
                let current = replacedNode.flatMap { original in
                    chain.nodes.first { $0.url == original.url }
                }
                match = chain.conflictingNode(with: url, ignoring: current)
            } else {
                match = chain.nodes.first { $0.url == url }
            }

            if let match { return (match, chain) }
        }

        return nil
    }
}

extension ChainModel {
    func replacingUserNode(_ original: ChainNodeModel, with edited: ChainNodeModel) -> ChainModel? {
        guard
            original.source == .user,
            let current = nodes.first(where: { $0.url == original.url && $0.source == .user }),
            conflictingNode(with: edited.url, ignoring: current) == nil
        else {
            return nil
        }

        return replacing(current, with: current.updating(edited.url, edited.name))
    }

    fileprivate func conflictingNode(with url: String, ignoring original: ChainNodeModel?) -> ChainNodeModel? {
        let candidate = nodeComparisonKey(url)
        return nodes.first { $0 != original && nodeComparisonKey($0.url) == candidate }
    }

    private func nodeComparisonKey(_ url: String) -> String {
        guard chainId == KnowChainId.ethereum, let separator = url.range(of: "://") else { return url }
        return url[..<separator.lowerBound].lowercased() + url[separator.lowerBound...]
    }
}

// MARK: Errors

enum NetworkNodeConnectingError: Error {
    case alreadyExists(node: ChainNodeModel, chain: ChainModel)
    case unableToConnect(networkName: String)
    case wrongFormat
}

extension NetworkNodeConnectingError: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let title: String
        let message: String

        switch self {
        case let .alreadyExists(node, _):
            title = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertAlreadyExistsTitle()
            message = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertAlreadyExistsMessage(
                node.name
            )
        case .wrongFormat:
            title = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertNodeErrorTitle()
            message = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertNodeErrorMessageWss()
        case let .unableToConnect(networkName):
            title = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertWrongNetworkTitle()
            message = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.networkNodeAddAlertWrongNetworkMessage(
                networkName,
                networkName
            )
        }

        return ErrorContent(title: title, message: message)
    }
}
