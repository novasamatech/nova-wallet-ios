import Foundation

final class IdentifiedDataValidation: DataValidating {
    let inner: DataValidating
    let validationId: DataValidationId?

    init(inner: DataValidating, validationId: DataValidationId) {
        self.inner = inner
        self.validationId = validationId
    }

    func validate(notifying delegate: DataValidatingDelegate) -> DataValidationProblem? {
        inner.validate(notifying: delegate)
    }
}

extension DataValidating {
    func identified(as id: DataValidationId) -> DataValidating {
        IdentifiedDataValidation(inner: self, validationId: id)
    }
}
