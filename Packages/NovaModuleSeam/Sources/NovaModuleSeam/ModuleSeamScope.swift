import Foundation

public final class ModuleSeamScope: @unchecked Sendable {
    private struct WeakBinding: Sendable {
        weak var scope: ModuleSeamScope?
    }

    // Bound weakly: a task created inside a binding must never extend the screen's lifetime.
    @TaskLocal private static var binding: WeakBinding?

    public static var current: ModuleSeamScope? {
        binding?.scope
    }

    public private(set) weak var observer: AnyObject?

    private let lock = NSLock()
    private var members: [AnyObject] = []

    public init(observer: AnyObject?) {
        self.observer = observer
    }

    public static func withCurrent<Result>(
        _ scope: ModuleSeamScope?,
        operation: () throws -> Result
    ) rethrows -> Result {
        try $binding.withValue(WeakBinding(scope: scope), operation: operation)
    }

    func retain(_ member: AnyObject) {
        lock.lock()
        members.append(member)
        lock.unlock()
    }
}
