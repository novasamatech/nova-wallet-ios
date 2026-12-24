# Testing

Two test targets, XCTest, Cuckoo for mocks.

| Target                        | Runs in PR CI | Purpose                                             |
|-------------------------------|---------------|-----------------------------------------------------|
| `novawalletTests`             | yes           | Unit tests — domain logic, factories, mappers, helpers |
| `novawalletIntegrationTests`  | no            | Live chain/backend tests, run manually               |

PR CI runs `bundle exec fastlane run_unit_tests`, which builds and tests the `novawallet` scheme.

## Layout

```
novawalletTests/
  Modules/<same shape as novawallet/Modules>/   # module tests mirror the source tree
  Common/                                       # tests for Common/ subsystems
  Helper/                                       # generators and test facades
  Mocks/                                        # hand-written stubs + generated Cuckoo mocks
  Resources/, KeystoreDefinition/               # fixtures (keystore JSONs, runtime metadata)
  Constants.swift                               # shared test constants
```

New tests go in the folder mirroring the file under test. Do not create a parallel structure.

## Helpers & Fixtures

`novawalletTests/Helper/`:

| Helper                          | Provides                                             |
|---------------------------------|------------------------------------------------------|
| `ChainModelGenerator`           | Synthetic `ChainModel`/`AssetModel` (staking flags, precision, prefix) |
| `AccountGenerator`, `AccountCreationHelper` | Wallets and chain accounts, real keystore entries |
| `SubstrateStorageTestFacade`, `UserDataStorageTestFacade` | In-memory CoreData stores    |
| `RuntimeHelper`, `WestendStub`  | Real runtime metadata + coder factories for decoding tests |
| `AssetTransactionGenerator`     | Transaction history fixtures                          |
| `WalletsFetchHelper`, `CloudBackupFetchHelper` | Query helpers over the test stores     |
| `AnyProviderAutoCleaner`        | Provider cleanup in teardown                          |

Use these instead of building fixtures inline — they keep tests consistent and short.

## Cuckoo Mocks

Protocol mocks are **generated** from `Cuckoofile.toml` (root) into
`novawalletTests/Mocks/ModuleMocks.swift` and `CommonMocks.swift`, and are checked in.

```toml
[modules.NovaModules]
imports = ["Foundation", "Foundation_iOS", "Keystore_iOS", "SubstrateSdk"]
testableImports = ["novawallet"]
sources = [ "novawallet/.../SomeProtocols.swift", ... ]
exclude = [ "SomeViewFactoryProtocol", ... ]
```

**When you add a protocol that a test needs to mock, add its file to `sources` and regenerate.**
`ViewFactory` protocols are excluded (they are static factories, not injectable seams).

Typical usage:

```swift
let view = MockStakingUnbondSetupViewProtocol()
let wireframe = MockStakingUnbondSetupWireframeProtocol()

stub(view) { stub in
    when(stub.didReceiveInput(viewModel: any())).then { _ in expectation.fulfill() }
    when(stub.didReceiveFee(viewModel: any())).thenDoNothing()
}
```

Every method a test path touches must be stubbed — an unstubbed Cuckoo call traps. Hand-written
stubs exist for things Cuckoo cannot express well: `ChainRegistryStub`, `ExtrinsicServiceStub`,
`SigningWrapperFactoryStub`, `CurrencyManagerStub`, `ExtrinsicSenderResolutionStub`,
`TestSecretStoreManager`, `TestJSONRPCEngine`. Prefer extending an existing stub over forking one.

## Test Shape

```swift
final class SomeLimitCheckTests: XCTestCase {
    func testAmountBelowTheExistentialDepositIsBlocked() throws {
        let route = makeRoute(amount: 999_999_999_999)

        let result = try runCheck(route)

        XCTAssertEqual(result, .belowMinimum(.init(minimumAmount: 1_000_000_000_000)))
    }
}

private extension SomeLimitCheckTests {
    func runCheck(_ route: AssetExchangeRoute) throws -> SomeLimitCheck {
        let wrapper = SomeLimitCheck.createWrapper(for: route)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
```

Conventions:

- **Test names are behaviour sentences**: `test<Subject><Does><Condition>`, no underscores
  (e.g. `testFailedExistentialDepositFetchWithoutPoolLimitAsksForRetry`).
- **`final class <Subject>Tests: XCTestCase`**; fixtures and helpers (`make…`, `run…`) go in a
  `private extension <Subject>Tests` below the class.
- **No `// given` / `// when` / `// then` or other explanatory comments** in new tests; blank
  lines separate arrange, act and assert. Older suites that have them keep them.
- **One behaviour per test.** No messages on assertions; `XCTUnwrap` instead of an optional
  fallback.
- **A wrapper is tested by running it** on a fresh `OperationQueue()` with `waitUntilFinished: true`
  and reading `targetOperation.extractNoCancellableResultData()`, so a failure is thrown
  (`XCTAssertThrowsError`). Use an expectation only when the wrapper waits for something external
  (a timer, an injected callback).
- **Result, decision and error types are `Equatable`** so a test compares the whole value with
  `XCTAssertEqual` instead of `if case` (e.g. `SwapPoolTradeLimitCheck`, `TimeLimitedLongrunError`).
- Existing presenter suites of older modules drive the real Presenter with Cuckoo view/wireframe
  mocks and in-memory storage facades (see What to Test for when to touch them).
- Async assertions use `XCTestExpectation` + `wait(for:timeout:)`. **No `sleep()`**.
- `Constants.defaultExpectationDuration` for short waits; longer explicit timeouts where operations
  are involved.
- The app skips its whole launch sequence when the `-UNITTEST` argument is present
  (`EnviromentVariables.isUnitTesting`), so tests never hit the real Root flow.

## What to Test

Decision logic lives in pure types or static functions that take every input, `now` included, as
parameters (e.g. `HydraAave.CollateralPosition.calculateLimit(…)`,
`SwapTokenSelectNetworksArranger.savedNetworks(…)`); the service or interactor only feeds it and
applies the result. Test that type directly, without mocks.

| Layer                            | Test it because…                                    |
|----------------------------------|-----------------------------------------------------|
| Pure decision types / functions  | The rule itself, at its boundaries                    |
| Operation factories / services   | Wrapper composition and error propagation             |
| CoreData mappers                 | Round-trip fidelity and corrupt-data throwing        |
| Reward/fee/balance maths         | Silent numeric regressions are expensive              |
| Migrations                       | Data loss is unrecoverable                            |
| Parsing (SCALE, JSON, QR, links) | Format drift                                          |

- **No new presenter suites**: no Cuckoo view/wireframe mocks, hand-written spies (analytics
  included) or assertions on UI frames for a feature. Existing presenter suites are still updated
  when their module's behaviour changes.
- **Analytics is tested at the shared mechanism, not per event**: a new event gets no test of its
  own, neither a catalog case for its name and properties nor a check that a Presenter emits it.
  `Packages/NovaAnalytics/Tests` covers what every event passes through (buckets,
  `AnalyticsContentValue` validation, the envelope, consent, upload); add a test there only when
  that mechanism changes, such as a new bucket type or content kind.
- **A feature gets a few core tests** (the boundary at and below a limit, one failure path), sized
  like the sibling feature's suite (e.g. AssetHub swaps against Hydration), not one test per branch.
- **No production code that exists only for tests**: no test-only constant, `init` parameter or
  protocol requirement, and no restructuring or widened visibility of existing code to reach it
  from a test. New decision logic is written as a pure function from the start.
- A behaviour change in code that already has tests updates those tests in the same PR.

For [screen analytics](analytics.md), commit tests for the macro, runtime, funnels,
validation reporting and shared helpers only. Keep those tests within 10% of added
production lines. Verify screen behavior by comparing event streams.

## Integration Tests

`novawalletIntegrationTests/` hits real nodes and backends: chain registry setup, extrinsic
construction, storage/state calls, staking calculators, swaps routing, XCM transfers, NFT sync,
governance fetching, cloud backup.

- They are slow and network-dependent; not part of PR CI. Run the relevant file locally when you
  change chain interaction.
- `ChainRegistry+Setup.swift` builds a real registry for these tests.
- Any change to reward maths, exchange routing, XCM, or runtime-call factories should be validated
  against the matching integration test (`CalculatorServiceTests`, `AssetsExchangeTests`,
  `XcmTransfers`, `StateCall`, …).

## Hard Rules

1. **Mirror the source tree** when placing a test file.
2. **Reuse the generators and shared stubs**; no ad-hoc fixture duplication.
3. **Regenerate Cuckoo mocks** and update `Cuckoofile.toml` when protocols change.
4. **No `sleep()`, no arbitrary delays.** Expectations only.
5. **In-memory storage facades** for anything touching CoreData — never the real store.
6. **Update existing tests in the same PR as the behaviour change.**
7. **Test pure logic, factories, mappers, maths, migrations and parsing**; no new presenter
   suites, spies or per-event analytics tests.
8. **No production API, `init` parameter or widened visibility that only tests use.**

## Related

- code/build-and-tooling.md — how to run the suites
- code/migrations.md — why migration tests matter
- code/analytics.md — analytics verification and its test budget
