import Foundation
@testable import novawallet

/// Keeps the warnings and errors a component under test logs
final class RecordingLogger: LoggerProtocol {
    @Atomic(defaultValue: []) private(set) var warnings: [String]
    @Atomic(defaultValue: []) private(set) var errors: [String]

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}

    func debug(message _: String, file _: String, function _: String, line _: Int) {}

    func info(message _: String, file _: String, function _: String, line _: Int) {}

    func warning(message: String, file _: String, function _: String, line _: Int) {
        warnings.append(message)
    }

    func error(message: String, file _: String, function _: String, line _: Int) {
        errors.append(message)
    }
}
