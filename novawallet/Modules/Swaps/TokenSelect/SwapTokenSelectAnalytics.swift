import NovaAnalytics
import NovaModuleSeam

protocol SwapTokenSelectAnalyticsSource: AnyObject {
    var selectedNetworks: Set<ChainModel.Id> { get }
    var isRoutesRetryShown: Bool { get }
    var hasUsableRoutes: Bool { get }
}

extension SwapTokenSelectPresenter: SwapTokenSelectAnalyticsSource {
    var hasUsableRoutes: Bool {
        routeUniverse?.isEmpty == false && (context.counterpart == nil || swappable != nil)
    }
}

final class SwapTokenSelectAnalytics: AnalyticsTracking {
    weak var source: SwapTokenSelectAnalyticsSource?

    private let side: SwapTokenPickerSide
    private var activeNetworks = Set<ChainModel.Id>()
    private var wasShowingRetry = false

    init(side: SwapTokenSelectionSide) {
        self.side = side == .pay ? .pay : .receive
    }

    private func recordFilterChange(from origin: SwapNetworkFilterSource) {
        guard let networks = source?.selectedNetworks, networks != activeNetworks else { return }

        activeNetworks = networks
        trackAnalytics(.swapNetworkFilterChanged(source: origin, mode: networks.isEmpty ? .all : .filtered))
    }
}

extension SwapTokenSelectAnalytics: SwapTokenSelectPresenterProtocolObserver {
    func observe(_ call: SwapTokenSelectPresenterProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .did, case .selectChip = call else { return }

        recordFilterChange(from: .chip)
    }
}

extension SwapTokenSelectAnalytics: SwapTokenSelectInteractorInputProtocolObserver {
    func observe(_ call: SwapTokenSelectInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .save = call else { return }

        recordFilterChange(from: .networksSheet)
    }
}

extension SwapTokenSelectAnalytics: SwapTokenSelectInteractorOutputProtocolObserver {
    func observe(_ call: SwapTokenSelectInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard case let .didReceiveError(.routes(error)) = call, let source else { return }

        switch phase {
        case .will:
            wasShowingRetry = source.isRoutesRetryShown
        case .did:
            guard !wasShowingRetry, source.isRoutesRetryShown, !source.hasUsableRoutes else { return }

            trackAnalytics(.swapTokenPickerLoadFailed(side: side, reason: error.analyticsSwapLoadFailureReason))
        }
    }
}
