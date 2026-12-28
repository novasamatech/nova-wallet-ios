protocol AccountConfirmViewProtocol: ControllerBackedProtocol {
    func update(
        with mnemonicCardViewModel: MnemonicCardView.Model,
        gridUnits: [MnemonicGridView.UnitType],
        afterConfirmationFail: Bool
    )
}

protocol AccountConfirmPresenterProtocol: AnyObject {
    func setup()
    func requestWords()
    func confirm(words: [String])
    func skip()
}

protocol AccountConfirmInteractorInputProtocol: AnyObject {
    func requestWords()
    func confirm(words: [String])
    func skipConfirmation()
}

protocol AccountConfirmInteractorOutputProtocol: AnyObject {
    func didReceive(words: [String], afterConfirmationFail: Bool)
    func didCompleteConfirmation()
    func didReceive(error: Error)
}

protocol AccountConfirmWireframeProtocol: AlertPresentable, ErrorPresentable {
    func proceed(from view: AccountConfirmViewProtocol?)
}

protocol AccountConfirmViewFactoryProtocol: AnyObject {
    static func createViewForOnboarding(
        request: MetaAccountCreationRequest,
        metadata: MetaAccountCreationMetadata
    ) -> AccountConfirmViewProtocol?

    static func createViewForAdding(
        request: MetaAccountCreationRequest,
        metadata: MetaAccountCreationMetadata
    ) -> AccountConfirmViewProtocol?

    static func createViewForSwitch(
        request: MetaAccountCreationRequest,
        metadata: MetaAccountCreationMetadata
    ) -> AccountConfirmViewProtocol?

    static func createViewForReplace(
        request: ChainAccountImportMnemonicRequest,
        metaAccountModel: MetaAccountModel,
        chainModelId: ChainModel.Id,
        completion: (() -> Void)?
    ) -> AccountConfirmViewProtocol?
}
