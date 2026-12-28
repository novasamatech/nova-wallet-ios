# NovaModuleSeam

The `@ModuleSeam` macro and its small runtime. A seam wraps an object behind a protocol, tells an
observer about every method call, and forwards the call unchanged. The app uses seams to watch VIPER
boundaries from an analytics companion; the package itself knows nothing about analytics. App-side
rules, lifetime and recipes: [.claude/docs/code/analytics.md](../../.claude/docs/code/analytics.md).

## Wrap a protocol

```swift
@ModuleSeam
protocol PresenterProtocol: AnyObject {
    func setup()
}

extension PresenterProtocolSeam: PresenterProtocolForwarding {}
```

Add the extension next to each protocol whose seam you instantiate. Parent protocols only
need the annotation unless you also instantiate their seams. Keeping the conformance in
source lets Swift 6.4 see both implementations under whole-module optimization
([swiftlang/swift#94996](https://github.com/swiftlang/swift/issues/94996)).

## What `@ModuleSeam` generates

Attached to a protocol `P`:

- `enum PCall`: one case per method. Overloads append the first label distinct at its position
  (`didReceive(price:)` → `.didReceivePrice`). With a shared prefix like `from:available:fee:`, the
  next distinct label separates `presentUpToForFeeMaxClosure` from `presentUpToForFeeGetToken`.
  Payloads drop `@escaping`, `@autoclosure` and `@Sendable`. Properties have no case.
- `protocol PObserver: AnyObject` with `observe(_ call: PCall, phase: ModuleSeamPhase)`.
- `protocol PForwarding`, refining `P`, `ModuleSeamForwarding` and the forwarding protocols of
  all parents and `refining:` arguments.
- `final class PSeam: ModuleSeamBase`, built with `PSeam(target, scope:role:)`.
- `extension P where Self: PForwarding`: each method notifies `.will`, forwards inside
  `ModuleSeamScope.withCurrent(seamScope)`, then notifies `.did`. Properties forward without
  notifying. Calls are reported to the observer of the protocol that declares them.

Every parent in `P`'s inheritance clause (except `AnyObject`) must be annotated too.
`@ModuleSeam(refining: A.self, B.self)` resolves "multiple matching functions" against constrained
default extensions: list the union of the constraints of every constrained default extension of
`P`; each listed protocol must itself be annotated.

## Roles and scope

| `ModuleSeamRole` | Target | Scope | Retained by the scope |
|---|---|---|---|
| `.anchor` | strong | strong | no |
| `.member` | strong | weak | yes |
| `.weakMember` | weak | weak | yes |

Every seam also holds the scope's observer strongly (`seamObserver`); `ModuleSeamScope` holds it
weakly. Non-optional method results and non-optional property getters forward through
`seamRequiredTarget`, which preconditions when the target is gone; other calls then forward nowhere.

`ModuleSeamScope.current` is a task-local, bound by `ModuleSeamScope.withCurrent(_:operation:)` for
the duration of each forwarded call. The binding is weak, so a `Task` started inside a call cannot
keep the scope alive; a `nil` scope hides an outer binding.

## Diagnostics

`@ModuleSeam cannot wrap '<name>': <kind> requirements are not supported` for generic (including
`some` parameters), `async`, `throws`, `static`, variadic, `inout`, subscript, associated type and
initializer requirements. Also `@ModuleSeam can only be attached to a protocol`, and
`@ModuleSeam cannot name the call case for '<name>'` when an overload has no distinct label
or its first label is `_` (`reload()` next to `reload(animated:)`, two `didReceive(_:)` overloads), or when two
overloads end up with the same case name.

## Testing

```bash
cd Packages/NovaModuleSeam && swift test
```

The tests run on the macOS host and are not part of CI. SwiftPM does not re-expand unchanged test
files after a macro change: `touch Tests/NovaModuleSeamTests/*.swift` before trusting a run.

### Optimized dispatch

Swift 6.4.4 can call a concrete presenter's method with the seam as `self` when the macro
generates the conformance. This crashed Swaps on first load. Testability masks the problem.
After `swift test`, run this standalone check from this package directory on Xcode 27.3.

```bash
bin=$(swift build --show-bin-path)
swiftc -O -whole-module-optimization -I "$bin" -L "$bin" -lNovaModuleSeam \
  -load-plugin-executable "$bin/NovaModuleSeamMacros#NovaModuleSeamMacros" \
  Tests/OptimizedDispatch.swift -o "$bin/OptimizedDispatch" && "$bin/OptimizedDispatch"
```

The check exits successfully only if the presenter receives the call and the observer
receives both phases in order.

## Dependencies

swift-syntax is pinned `exact: "601.0.1"`, the version the app already resolves for Cuckoo
(Cuckoo accepts `600.1.0..<603.0.0`). Move the pin deliberately and rerun the tests. Only the
`novawallet` app target links this package. Clean builds compile swift-syntax from source (about
+30 s on a clean Debug build); incremental builds do not.
