import Foundation
import BigInt
import Operation_iOS
import SubstrateSdk

final class DAppEthereumConfirmInteractor: DAppOperationBaseInteractor {
    let request: DAppOperationRequest
    let ethereumOperationFactory: EthereumOperationFactoryProtocol
    let validationProviderFactory: EvmValidationProviderFactoryProtocol
    let operationQueue: OperationQueue
    let signingWrapperFactory: SigningWrapperFactoryProtocol
    let shouldSendTransaction: Bool
    let forcesLegacyTransactions: Bool
    let chainId: String

    private var transaction: DAppEthereumTransaction?
    private var ethereumService: EvmTransactionServiceProtocol?
    private var signingWrapper: SigningWrapperProtocol?
    private var quoteId = UUID()
    private var lastFee: EvmFeeModel?

    init(
        chainId: String,
        request: DAppOperationRequest,
        ethereumOperationFactory: EthereumOperationFactoryProtocol,
        validationProviderFactory: EvmValidationProviderFactoryProtocol,
        operationQueue: OperationQueue,
        signingWrapperFactory: SigningWrapperFactoryProtocol,
        shouldSendTransaction: Bool,
        forcesLegacyTransactions: Bool
    ) {
        self.chainId = chainId
        self.request = request
        self.ethereumOperationFactory = ethereumOperationFactory
        self.validationProviderFactory = validationProviderFactory
        self.operationQueue = operationQueue
        self.signingWrapperFactory = signingWrapperFactory
        self.shouldSendTransaction = shouldSendTransaction
        self.forcesLegacyTransactions = forcesLegacyTransactions
    }
}

private extension DAppEthereumConfirmInteractor {
    func setupServices() throws {
        let transaction = try DAppEthereumTransaction(
            json: request.operationData,
            chainId: chainId,
            forcesLegacy: forcesLegacyTransactions
        )

        guard
            let chainAccountId = try? AccountId(hexString: transaction.from),
            let accountResponse = request.wallet.fetchEthereum(for: chainAccountId),
            request.transportName != DAppTransports.walletConnect || chainAccountId == request.accountId else {
            throw DAppOperationConfirmInteractorError.extrinsicBadField(name: "from")
        }

        self.transaction = transaction

        let nonceProvider: EvmNonceProviderProtocol

        if let nonce = transaction.nonce {
            nonceProvider = EvmConstantNonceProvider(value: nonce)
        } else {
            nonceProvider = EvmDefaultNonceProvider(operationFactory: ethereumOperationFactory)
        }

        ethereumService = EvmTransactionService(
            accountId: chainAccountId,
            operationFactory: ethereumOperationFactory,
            maxPriorityGasPriceProvider: transaction.requiresLegacy ? nil :
                EvmMaxPriorityGasPriceProvider(operationFactory: ethereumOperationFactory),
            defaultGasPriceProvider: EvmLegacyGasPriceProvider(operationFactory: ethereumOperationFactory),
            gasLimitProvider: EvmDefaultGasLimitProvider(operationFactory: ethereumOperationFactory),
            nonceProvider: nonceProvider,
            chainFormat: .ethereum,
            evmChainId: chainId,
            operationQueue: operationQueue
        )

        signingWrapper = signingWrapperFactory.createSigningWrapper(for: accountResponse)

        let model = DAppOperationConfirmModel(
            accountName: request.wallet.name,
            walletIdenticon: request.wallet.walletIdenticonData(),
            chainAccountId: chainAccountId,
            chainAddress: transaction.from,
            feeAsset: nil,
            dApp: request.dApp,
            dAppIcon: request.dAppIcon
        )

        presenter?.didReceive(modelResult: .success(model))
    }

    func provideFeeModel(
        for transaction: DAppEthereumTransaction,
        service: EvmTransactionServiceProtocol
    ) {
        lastFee = nil
        quoteId = UUID()

        service.estimateFee(transaction.builderClosure, runningIn: .main) { [weak self, quoteId] result in
            guard let self, self.quoteId == quoteId else {
                return
            }

            do {
                let automatic = try result.get()
                let model = try transaction.resolveFee(using: automatic)
                self.lastFee = model
                let validation = self.validationProviderFactory.createGasPriceValidation(
                    for: model,
                    comparingTo: automatic
                )

                let output = FeeOutputModel(
                    value: ExtrinsicFee(amount: model.reserve, displayAmount: model.fee, payer: nil, weight: .zero),
                    validationProvider: validation
                )

                self.presenter?.didReceive(feeResult: .success(output))
            } catch let error as DAppOperationConfirmInteractorError {
                self.presenter?.didReceive(modelResult: .failure(error))
            } catch {
                self.presenter?.didReceive(feeResult: .failure(error))
            }
        }
    }

    func confirmSend(
        for transaction: DAppEthereumTransaction,
        price: EvmTransactionPrice,
        service: EvmTransactionServiceProtocol,
        signer: SigningWrapperProtocol
    ) {
        service.submit(
            transaction.builderClosure,
            price: price,
            signer: signer,
            runningIn: .main
        ) { [weak self] result in
            guard let self = self else {
                return
            }

            do {
                switch result {
                case let .success(txHash):
                    let txHashData = try Data(hexString: txHash)
                    let response = DAppOperationResponse(signature: txHashData, modifiedTransaction: nil)
                    let result: Result<DAppOperationResponse, Error> = .success(response)
                    self.presenter?.didReceive(responseResult: result, for: self.request)
                case let .failure(error):
                    throw error
                }
            } catch {
                let result: Result<DAppOperationResponse, Error> = .failure(error)
                self.presenter?.didReceive(responseResult: result, for: self.request)
            }
        }
    }

    func confirmSign(
        for transaction: DAppEthereumTransaction,
        price: EvmTransactionPrice,
        service: EvmTransactionServiceProtocol,
        signer: SigningWrapperProtocol
    ) {
        service.sign(
            transaction.builderClosure,
            price: price,
            signer: signer,
            runningIn: .main
        ) { [weak self] result in
            guard let self = self else {
                return
            }

            do {
                switch result {
                case let .success(signedTransaction):
                    let response = DAppOperationResponse(signature: signedTransaction, modifiedTransaction: nil)
                    let result: Result<DAppOperationResponse, Error> = .success(response)
                    self.presenter?.didReceive(responseResult: result, for: self.request)
                case let .failure(error):
                    throw error
                }
            } catch {
                let result: Result<DAppOperationResponse, Error> = .failure(error)
                self.presenter?.didReceive(responseResult: result, for: self.request)
            }
        }
    }
}

extension DAppEthereumConfirmInteractor: DAppOperationConfirmInteractorInputProtocol {
    func setup() {
        do {
            try setupServices()
            estimateFee()
        } catch {
            presenter?.didReceive(modelResult: .failure(error))
        }
    }

    func estimateFee() {
        guard
            let transaction = transaction,
            let ethereumService = ethereumService else {
            return
        }

        provideFeeModel(for: transaction, service: ethereumService)
    }

    func confirm() {
        guard
            let transaction = transaction,
            let ethereumService = ethereumService,
            let signer = signingWrapper else {
            presenter?.didReceive(modelResult: .failure(CommonError.dataCorruption))
            return
        }

        guard let feeModel = lastFee else {
            presenter?.didReceive(feeResult: .failure(CommonError.dataCorruption))
            return
        }

        let txPrice = feeModel.transactionPrice

        if shouldSendTransaction {
            confirmSend(for: transaction, price: txPrice, service: ethereumService, signer: signer)
        } else {
            confirmSign(for: transaction, price: txPrice, service: ethereumService, signer: signer)
        }
    }

    func reject() {
        let response = DAppOperationResponse(signature: nil, modifiedTransaction: nil)
        presenter?.didReceive(responseResult: .success(response), for: request)
    }

    func prepareTxDetails() {
        guard let transaction, let lastFee else {
            return
        }

        let details = transaction.details(for: lastFee.transactionPrice)
        presenter?.didReceive(txDetailsResult: .success(details))
    }
}
