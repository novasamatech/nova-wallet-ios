import Foundation

extension MainTabBarInteractor {
    func openPendingScreenIfNeeded() -> Bool {
        if
            let message = walletMigrationService.consumePendingMessage(),
            case let .start(content) = message {
            presenter?.didRequestWalletMigration(with: content)
        } else if let pendingScreen = screenOpenService.consumePendingScreenOpen() {
            presenter?.didRequestScreenOpen(pendingScreen)
        } else if let pushPendingScreen = pushScreenOpenService.consumePendingScreenOpen() {
            presenter?.didRequestPushScreenOpen(pushPendingScreen)
        } else {
            return false
        }

        return true
    }

    func startLaunchQueue(openedPendingScreen: Bool) {
        let promptActions: [OnLaunchActionProtocol] = [
            OnLaunchAction.AnalyticsConsent(),
            OnLaunchAction.PushNotificationsSetup(),
            OnLaunchAction.MultisigNotificationsPromo()
        ]

        onLaunchQueue = OnLaunchActionsQueue(
            possibleActions: [OnLaunchAction.LegalConsent()] + (openedPendingScreen ? [] : promptActions)
        )
        onLaunchQueue.delegate = self

        onLaunchQueue.runNext()
    }

    func suppressMultisigPromo() {
        guard !didSetupMultisigPromo || pendingMultisigPromo != nil else { return }

        isMultisigPromoSuppressed = true
        clearPendingMultisigPromo()
    }
}

// MARK: - Private

private extension MainTabBarInteractor {
    func presentMultisigPromoIfReady() {
        guard pendingMultisigPromo != nil else { return }

        securedLayer.scheduleExecution { [weak self] isAuthorized in
            guard let self, let params = pendingMultisigPromo else { return }

            guard isAuthorized else {
                suppressMultisigPromo()
                return
            }

            switch cloudBackupMediator.syncService.getState() {
            case .disabled, .unavailable, .enabled(.noUpdates, _):
                suppressMultisigPromo()
                presenter?.didRequestMultisigNotificationsPromoOpen(with: params)
            case .enabled(.issue, _):
                suppressMultisigPromo()
            case let .enabled(.changes(changes), _) where changes.isDestructive:
                suppressMultisigPromo()
            case .enabled:
                // Automatic changes trigger another sync. Wait for its result as well.
                return
            }
        }
    }

    func showLegalConsentOrNextAction() {
        guard walletSettings.hasValue else {
            onLaunchQueue.runNext()
            return
        }

        let wrapper = legalConsentRepository.consentRequiredWrapper()

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            guard case let .success(required) = result, required else {
                onLaunchQueue.runNext()
                return
            }

            // Not `scheduleExecutionIfAuthorized`: it drops its closure when authorization fails,
            // which at the head of the queue would suppress every later prompt for the session.
            securedLayer.scheduleExecution { [weak self] isAuthorized in
                guard let self else { return }

                guard isAuthorized else {
                    onLaunchQueue.runNext()
                    return
                }

                didPresentLegalConsentThisLaunch = true

                presenter?.didRequestLegalConsentOpen()
            }
        }
    }

    func canPresentAnalyticsConsent() -> Bool {
        AnalyticsConsentPromptGate.isPossible(
            hasWallet: walletSettings.hasValue,
            isPromptSeen: analyticsConsent.isPromptSeen,
            isAvailable: analyticsConsent.isAvailable,
            isEnabled: analyticsConsent.isEnabled,
            didPresentLegalConsentThisLaunch: didPresentLegalConsentThisLaunch
        )
    }

    func showAnalyticsConsentOrNextAction() {
        guard !didPresentAnalyticsConsentThisLaunch else { return }

        guard canPresentAnalyticsConsent() else {
            onLaunchQueue.runNext()
            return
        }

        let wrapper = legalConsentRepository.legalConsentStatusWrapper()

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            guard
                case let .success(legalStatus) = result,
                AnalyticsConsentPromptGate.allows(legalStatus: legalStatus),
                canPresentAnalyticsConsent()
            else {
                onLaunchQueue.runNext()
                return
            }

            // Not `scheduleExecutionIfAuthorized`: it drops its closure when authorization
            // fails, which would stall the queue and suppress every later prompt.
            securedLayer.scheduleExecution { [weak self] isAuthorized in
                guard let self, !didPresentAnalyticsConsentThisLaunch else { return }

                guard isAuthorized, canPresentAnalyticsConsent() else {
                    onLaunchQueue.runNext()
                    return
                }

                didPresentAnalyticsConsentThisLaunch = true

                presenter?.didRequestAnalyticsConsentOpen()
            }
        }
    }

    func showPushNotificationsSetupOrNextAction() {
        if !settingsManager.notificationsSetupSeen {
            securedLayer.scheduleExecutionIfAuthorized { [weak self] in
                self?.presenter?.didRequestPushNotificationsSetupOpen()
            }
        } else {
            onLaunchQueue.runNext()
        }
    }

    func clearPendingMultisigPromo() {
        guard pendingMultisigPromo != nil else { return }

        pendingMultisigPromo = nil
        cloudBackupMediator.syncService.unsubscribeState(self)
    }

    func setupNotificationPromoObserver() {
        guard !isMultisigPromoSuppressed else { return }

        didSetupMultisigPromo = true

        notificationsPromoService.add(
            observer: self,
            sendStateOnSubscription: true,
            queue: .main
        ) { [weak self] _, newState in
            guard let self, !isMultisigPromoSuppressed else { return }

            guard case let .requestingShow(params) = newState else {
                clearPendingMultisigPromo()
                return
            }

            if pendingMultisigPromo == nil {
                cloudBackupMediator.syncService.subscribeState(self, notifyingIn: .main) { [weak self] _ in
                    // The initial notification can run under the sync service's lock.
                    DispatchQueue.main.async {
                        self?.presentMultisigPromoIfReady()
                    }
                }
            }

            pendingMultisigPromo = params
        }
    }

    func setupMultisigNotificationPromoOrNextAction() {
        securedLayer.scheduleExecutionIfAuthorized { [weak self] in
            self?.setupNotificationPromoObserver()
            self?.onLaunchQueue.runNext()
        }
    }
}

// MARK: - OnLaunchActionsQueueDelegate

extension MainTabBarInteractor: OnLaunchActionsQueueDelegate {
    func onLaunchProcessLegalConsent(_: OnLaunchAction.LegalConsent) {
        showLegalConsentOrNextAction()
    }

    func onLaunchProcessAnalyticsConsent(_: OnLaunchAction.AnalyticsConsent) {
        showAnalyticsConsentOrNextAction()
    }

    func onLaunchProccessPushNotificationsSetup(_: OnLaunchAction.PushNotificationsSetup) {
        showPushNotificationsSetupOrNextAction()
    }

    func onLaunchProcessMultisigNotificationPromo(_: OnLaunchAction.MultisigNotificationsPromo) {
        setupMultisigNotificationPromoOrNextAction()
    }
}
