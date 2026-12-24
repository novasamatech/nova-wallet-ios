# Networking

Three kinds of traffic, three sets of tools. All of them are wrapped in operations
(see code/concurrency.md).

| Traffic                          | Tooling                                                    |
|----------------------------------|------------------------------------------------------------|
| Substrate JSON-RPC over WebSocket| `SubstrateSdk` + `ChainConnection` from `ConnectionPool`    |
| Plain HTTP (REST/GraphQL/JSON)   | `NetworkOperation` from `Operation_iOS`                     |
| EVM JSON-RPC                     | `web3swift` / `Web3Core` + `EvmWebSocketOperationFactory`   |

## Substrate JSON-RPC

Always get the connection from the chain registry — never construct an engine. Use the throwing
accessors of `ChainRegistry+Get.swift` (`getConnectionOrError`, `getRuntimeProviderOrError`,
`getChainOrError`; `chainAssetOrError` on `ChainModel`); a wrapper factory catches and returns the
error as a wrapper:

```swift
do {
    let connection = try chainRegistry.getConnectionOrError(for: chainId)
    let runtimeProvider = try chainRegistry.getRuntimeProviderOrError(for: chainId)
    ...
} catch {
    return .createWithError(error)
}
```

### Storage queries

Use `StorageRequestFactory` (from `SubstrateSdk`), constructed with `StorageKeyFactory` and an
`OperationManager`:

```swift
let requestFactory = StorageRequestFactory(
    remoteFactory: StorageKeyFactory(),
    operationManager: OperationManager(operationQueue: operationQueue)
)

let wrapper: CompoundOperationWrapper<[StorageResponse<StakingLedger>]> = requestFactory.queryItems(
    engine: connection,
    keyParams: { [accountId] },
    factory: { try codingFactoryOperation.extractNoCancellableResultData() },
    storagePath: Staking.stakingLedger
)
```

- Storage paths are declared as `StorageCodingPath` constants in `Common/Substrate/Types/` — add new
  ones there, never inline `("Staking", "Ledger")` tuples.
- For prefix scans use the factory's `queryByPrefix` / paged variants rather than fetching keys and
  values in two hand-written steps.
- Decoding always needs a coder factory from the chain's own `RuntimeProvider`.

### Runtime calls (state calls)

`Common/Substrate/Operations/StateCall/` plus the API-specific folders (`XcmPaymentApi`,
`DryRun`, `BlockLimit`, `HydrationApi`, `Multisig`, `Identity`). Add a new runtime API as a factory
there, with an integration test in `novawalletIntegrationTests/StateCall/`.

### Subscriptions

On-chain subscriptions are owned by the remote subscription services
(`Common/Services/RemoteSubscription/`), not by modules. They are refcounted per key — see
architecture/data-flow.md.

`JSONRPCTimeout` and `ConnectionAutobalancing` handle timeouts and node failover; do not add
per-request retry loops on top.

## HTTP

`BaseFetchOperationFactory` (`Common/Network/BaseOperationFactory/`) is the base class for simple
JSON GET endpoints:

```swift
final class SomeOperationFactory: BaseFetchOperationFactory {
    func createFetchWrapper() -> CompoundOperationWrapper<SomeDTO> {
        createFetchWrapper(from: url)
    }
}
```

For anything more complex, build the `BlockNetworkRequestFactory` +
`AnyNetworkResultFactory` pair directly and wrap them in a `NetworkOperation`.

Conventions:

- Use the typed HTTP constants from `Operation_iOS` — `HttpMethod`, `HttpContentType`,
  `HttpHeaderKey` — not string literals.
- Responses are `Decodable` DTOs decoded with `JSONDecoder`; **parse at the boundary** and hand
  domain models (not `[String: Any]`) to the rest of the code.
- All base URLs come from `ApplicationConfig` or `GlobalConfig` (see
  architecture/services-lifecycle.md). API keys come from `CIKeys.generated.swift`.

### Config mirror

Pass the original GitHub URL to `BaseFetchOperationFactory.createFetchWrapper` for JSON models
or `DataOperationFactory.createFetchWrapper` for raw files. Schedule the whole wrapper, including
its dependencies. For nova-utils `master` URLs, `ConfigMirrorURLResolver` maps the repository
path to `ApplicationConfig.configMirrorBaseURL`. This base is compiled in because global config
also uses the mirror. Other URLs keep their single request.

`ConfigMirrorFetchOperationFactory` makes the original operation depend on the mirror operation.
On success its configuration block copies the result, so Operation-iOS skips the GitHub request.
Failure triggers the original request for that file. Cancellation stops the sequence. Typed
requests decode before choosing a source. Raw JSON files get a syntax check before consumers
decode them. URLSession handles HTTP caching separately for each URL. Each file can come from
a different snapshot.

For images, use `ConfigMirrorImageSource` with Kingfisher's manager or image view APIs.
The original URL stays the cache key and GitHub is the alternative source. A direct call to
`ImageDownloader` bypasses alternative sources.

### Backends in use

| Directory                     | Backend                                                     |
|-------------------------------|-------------------------------------------------------------|
| `Network/Subquery/`           | Transaction history, rewards, multistaking aggregation       |
| `Network/Coingecko/`          | Fiat prices                                                  |
| `Network/Etherscan/`          | EVM transaction history                                      |
| `Network/Ethereum/`           | EVM RPC helpers                                              |
| `Network/DistributedStorage/` | IPFS-style content for NFTs/metadata                         |
| `Network/GovMetadataOperationFactory/` | Referendum metadata                                 |
| `Network/Files/`              | Remote JSON files (chain list, XCM config, dApp list)        |
| `Network/IPAddressProvider/`  | Region detection for on-ramp availability                    |

## EVM

`EvmWebSocketOperationFactory` and the `web3swift` types back
`Common/Services/ExtrinsicService/Evm/`. Gas estimation, nonce, and price handling live there — a
module should call `EvmTransactionService`, not the RPC layer.

On any route-enabled chain, Nova RPC appears first under Default Nodes and is selected by default
once `EvmRpcProxyRouting` publishes the route to `ConnectionPool`. In `.autoBalanced` mode,
`ConnectionFactory` puts Nova RPC first for both HTTPS and WSS, and the SDK can rotate through
configured nodes. Explicitly selecting Nova RPC pins both transports to Nova and persists only
the `.novaRpc` mode. The proxy URL is never stored or added to `ChainModel.nodes`.
`EvmRpcProxyURLProtocol` handles HTTPS, and `ConnectionTransportFactory` selects
`EvmRpcProxySocketEngine` for WSS. If NovaAuth is unsupported or the route is unavailable, both
modes fall back to usable configured nodes. Routing retries transient resolution failures on the
next app activation.

## Error Handling

- JSON-RPC failures surface as `JSONRPCError`; `JSONRPCError+Presentable` maps them to user-facing
  copy. `JSONRPCError+Evm` adds EVM-specific decoding.
- Network errors are never swallowed: propagate through the wrapper and let the Interactor decide
  between a retry alert (`CommonRetryable`) and an inline error state.
- Do **not** implement reachability pre-checks. Attempt the request and handle the failure — the app
  has `Reachability` only for connection status UI (`NetworkAvailabilityLayer`).

## Hard Rules

1. **Connections come from `ChainRegistry`.** No ad-hoc `WebSocketEngine`/`HTTPEngine`.
2. **Decode with the chain's runtime coder factory.** Never assume a type layout.
3. **Storage paths and call factories are declared types**, not string tuples at the call site.
4. **URLs and keys are configuration**, never literals in a module.
5. **Parse at the boundary.** `Decodable` DTO in, domain model out.
6. **No custom retry/failover on top of the connection layer.**

## Related

- architecture/chain-registry.md — connections, runtime providers, sync modes
- code/concurrency.md — wrapping and executing these operations
- architecture/transactions.md — the extrinsic-specific network path

## Nova backend bearer authentication

`Packages/NovaAuth` owns profile-3 bootstrap, the single persisted bearer and bounded renewal; it
has no HTTP cache. App consumers inject `NovaAuthFacade.shared`; never build a per-feature auth
provider. `BittensorApiResponseCache` is the app-owned max-age store: a fresh decoded body
short-circuits before admission, an expired one stays only as a stale display seed, `no-store`
bodies are never kept, account `operations/search` pages (sent `private`) are kept like any other
max-age body, and own trades drop those pages (a page fetched before the drop is not kept). On a miss Bittensor completes auth admission, then authorizes again
before the request. There is no request coalescing, negative availability TTL or client TTL.
Older recommendation generations return `generationStale`, preserving a newer seed without refetch.
Endpoint admissions carry the auth scope (origin + generation); the store keeps seeds per scope
and drops them all, including the cost-basis pages, when a different scope is admitted. Config is
fetched once per process, so `NovaAuthFacade` maps `infraUrl` to one memoised endpoint and nothing
observes config or context changes. Chain data is never cached client-side. Host
activation authorizes later demand-driven bootstrap; Bittensor requests use the default
user-driven intent.

Main-owner admission returns a usable bearer before issuance cooldown checks. NovaAuth checks
the shared origin cooldown before sending each authorized request. Only `429 rate_limited`
and `503 attestation_unavailable` responses to authorized requests start that cooldown.
Consumers handle other 429s, other 5xx responses and transport failures.
Success does not clear an active shared deadline.
Issuance Retry-After is memory-only; pending-probe cooldown persists. Failed authentication fails
the operation. A later independently created operation can retry after short auth backoff; proof
or policy denial preserves an existing binding rather than rotating its key. A refused registration
keeps the client ID and drops only its key. `NovaAuthRequest.intent` separates user-driven demands
(Bittensor, the default), which re-register at once, from `.background` ones (analytics), which wait
for a persisted 1 h / 6 h / 24 h refusal delay that resets on an app version or context change.

Bittensor maps bootstrap `401 attestation_failed`, `403 app_not_allowed` and
`403 binding_not_allowed` to `deviceBound` with no user retry. `409 client_already_registered` and
`403 insufficient_scope` map to non-device-bound `rejected`, also without retry. Invalid challenge,
503 and transport errors remain retryable.

The dashboard max APY is one burst: `GET /recommendations` joined with the alpha yields of each
recommended netuid and the root d30, with no spacing, retries or memo. A netuid whose yields fail
is skipped; the burst fails with the first error only when no rate is left. No result is kept
between requests, so nothing can mask authentication recovery in the same context.
Alpha yield rows carry `rateReliability` (ADR-0045 of nova-infrastructure); an `UNRELIABLE` rate
is treated as absent (`SubtensorReportedYield.annualRate` is `nil`, `droppingUnreliable()` removes
it from multistaking) except in the validator list when its unusual-APY filter is off, an absent
verdict is trusted and logged, and any other value fails decoding of that netuid's yields.

One origin/API-major bearer serves ordinary protected GET/HEAD and POST routes. NovaAuth has no
route allowlist or per-flow scope. Consumers validate the method, path and body and set the
retry policy for authorized requests. Bittensor uses `/v1/bittensor/...`.
Root yields come from `GET /root/validators` (per-hotkey `stakeYield.d30.apy`, served by the
yield service as netuid 0) and `GET /root/overview` (`stakeIndex.stakeYield.d30.apy`); alpha
netuid 0 is rejected locally.

Only conclusive `invalid_token` permits one replay preserving method/path/query/body: same
expected HTTPS origin, 401 and the exact Bearer error header, plus a valid envelope for GET/POST.
HEAD uses status/header without a body. Ingress rejects invalid tokens before route handlers run.
NovaAuth never replays a POST after a transport failure or 5xx response. The NovaAuth session has no URL cache; any response
reuse belongs to the consumer and never extends credential lifetime. No refresh token
exists; renewal obtains a fresh token challenge and App Attest assertion. See
[NovaAuth](../../../Packages/NovaAuth/README.md) and the
[client diagrams](../architecture/novaauth-client-diagrams.md).
