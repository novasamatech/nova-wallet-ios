public enum ModuleSeamRole {
    case anchor
    case member
    case weakMember
}

public protocol ModuleSeamForwarding: AnyObject {
    var seamTarget: AnyObject? { get }
    var seamObserver: AnyObject? { get }
    var seamScope: ModuleSeamScope? { get }
}

public extension ModuleSeamForwarding {
    func seamRequiredTarget<Target>(_: Target.Type) -> Target {
        guard let target = seamTarget as? Target else {
            // A seam never outlives its screen; a released target here is a lifetime bug.
            preconditionFailure("\(Self.self) has no \(Target.self) target")
        }

        return target
    }
}

open class ModuleSeamBase: ModuleSeamForwarding {
    public private(set) weak var seamTarget: AnyObject?
    public private(set) weak var seamScope: ModuleSeamScope?
    public let seamObserver: AnyObject?

    private let retainedTarget: AnyObject?
    private let retainedScope: ModuleSeamScope?

    public init(target: AnyObject, scope: ModuleSeamScope, role: ModuleSeamRole) {
        seamTarget = target
        seamScope = scope
        seamObserver = scope.observer
        retainedTarget = role == .weakMember ? nil : target
        retainedScope = role == .anchor ? scope : nil

        if role != .anchor {
            scope.retain(self)
        }
    }
}
