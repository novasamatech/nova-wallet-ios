import Foundation

public final class ModuleSeamScope: @unchecked Sendable {
    @TaskLocal public static var current: ModuleSeamScope?

    public private(set) weak var observer: AnyObject?

    private let lock = NSLock()
    private var members: [AnyObject] = []

    public init(observer: AnyObject?) {
        self.observer = observer
    }

    func retain(_ member: AnyObject) {
        lock.lock()
        members.append(member)
        lock.unlock()
    }
}
