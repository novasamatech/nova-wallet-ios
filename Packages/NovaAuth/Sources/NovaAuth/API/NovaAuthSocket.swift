import Foundation
import Operation_iOS

public enum NovaAuthSocketMessage: Equatable {
    case text(String)
    case binary(Data)
}

public enum NovaAuthSocketEvent {
    case message(NovaAuthSocketMessage)
    case closed(code: Int, reason: Data?)
    case failed(Error)
}

public protocol NovaAuthSocketProtocol: AnyObject {
    func startReceiving(on queue: DispatchQueue, handler: @escaping (NovaAuthSocketEvent) -> Void)
    func send(_ message: NovaAuthSocketMessage, completion: @escaping (Error?) -> Void)
    func sendPing(completion: @escaping (Error?) -> Void)
    func close(code: Int)
}

public enum NovaAuthSocketOpening {
    case opened(NovaAuthSocketProtocol)
    case refused(NovaAuthResponse)
}

public protocol NovaAuthSocketClientProtocol: AnyObject {
    func createSocketWrapper(for request: NovaAuthRequest) -> CompoundOperationWrapper<NovaAuthSocketOpening>
}
