# Localization

The app ships 14 languages: `en`, `es`, `fr`, `hu`, `id`, `it`, `ja`, `ko`, `pl`, `pt-PT`, `ru`,
`tr`, `vi`, `zh-Hans`. The notification service extension has its **own** copy of the same catalogs.

## Strings

Strings live in `novawallet/<lang>.lproj/Localizable.strings` (+ `Localizable.stringsdict` for
plurals) and are accessed through R.swift with an explicit language list:

```swift
let title = R.string(preferredLanguages: locale.rLanguages).localizable.walletReceiveTitleFormat(token)
```

- **Always pass `preferredLanguages:`.** The bare `R.string.localizable` form is not used here — the
  app supports in-app language switching, so the current `Locale` must be threaded through.
- `Locale.rLanguages` is `[identifier]`; `Optional<Locale>.rLanguages` yields `[]`. Both live in
  `Common/Extension/Foundation/Locale+Localization.swift`.
- Format arguments are positional in the generated API — R.swift derives the signature from the
  `%@`/`%d` placeholders in the English string.
- English (`en.lproj/Localizable.strings`) is the source of truth. Add the key there; translations
  are managed externally. Never ship a hardcoded user-visible string.
- **Reuse before adding.** Search `en.lproj/Localizable.strings` for a key with the same text or
  meaning, `common.*` first (`commonAll()`, `commonDone()`, `commonGotIt()`), before adding one.
- **New keys are dotted lowercase** `feature.screen.element`
  (e.g. `swaps.token.select.your.tokens`); generic ones go under `common.`.

## Localizable / LocalizationManager

`LocalizationManager.shared` owns the selected locale and notifies observers on change.

ViewControllers conform to `Localizable` (from `Foundation_iOS`) by having the localization manager
injected in `init`, then implement the refresh:

```swift
final class SomeViewController: UIViewController, ViewHolder {
    init(presenter: SomePresenterProtocol, localizationManager: LocalizationManagerProtocol) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLocalization()
        ...
    }

    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
        }
    }
}

private extension SomeViewController {
    func setupLocalization() {
        let languages = selectedLocale.rLanguages
        rootView.titleLabel.text = R.string(preferredLanguages: languages).localizable.someTitle()
    }
}
```

`selectedLocale` comes from the `Localizable` extension. `applyLocalization()` is called
automatically when the language changes — **every** screen with static copy must implement it
(there are ~330 implementations; a screen without one shows stale text after a language switch).

## Locale in View Models

View-model factories take the locale and return plain view models:

```swift
protocol SwapTokenSelectViewModelFactoryProtocol {
    func createListViewModel(
        from list: SwapTokenSelectList?,
        params: SwapTokenSelectListViewModelParams,
        locale: Locale
    ) -> SwapTokenSelectListViewModel
}
```

The Presenter keeps domain state, not view models. It conforms to `Localizable`
(`localizationManager` injected), passes `selectedLocale` to the factory from its `provideX()`
methods, and re-runs them when the language changes:

```swift
extension SomePresenter: Localizable {
    func applyLocalization() {
        guard view?.isSetup == true else {
            return
        }

        provideTitle()
        provideList()
    }
}
```

`applyLocalization()` re-renders without re-fetching data because the domain state is still there.
Error content takes the locale directly (`ErrorContentConvertible.toErrorContent(for:)`).

`LocalizableResource<T>` stays for:
- formatters injected into a factory (`LocalizableResource<NumberFormatter>`,
  `LocalizableResource<TokenFormatter>`), resolved inside it with `.value(for: locale)`
- existing APIs that return one (e.g. `BalanceViewModelFactoryFacade`) — resolve them inside your
  factory the same way
- static content handed to a sheet that resolves it later (e.g. `SwapSlippageSheetConfiguration`)

## Formatting

Numbers, dates, and balances are locale-sensitive — never use raw string interpolation:

- `AssetBalanceFormatterFactory` / `BalanceViewModelFactory` for token and fiat amounts.
- `Common/Helpers/AssetFormattingCache/`, `FormatterCache` — formatters are cached; do not construct
  `NumberFormatter` per call.
- `Currency` (`Common/Currency/`) supplies the user's fiat currency and its symbol/position.
- Dates go through the formatter helpers in `Common/Extension/Foundation/`, not
  `DateFormatter(dateFormat:)` literals.

## Plurals & Language Selection

- Plural forms belong in `Localizable.stringsdict` — do not branch on count in Swift.
- `Modules/LanguageSelection` is the in-app language picker; `Language` (`Common/Model/Language.swift`)
  and `SelectedLanguageMigrator` handle persistence and migration of the stored preference.

## Notification Extension

`NovaPushNotificationServiceExtension/<lang>.lproj/` is a **separate** catalog with its own
`R.generated.swift`. A push-facing string must be added there too, otherwise notifications fall back
to the key or to English.

## Hard Rules

1. **No hardcoded user-visible strings.** Every one goes through `R.string(preferredLanguages:)`.
2. **Always thread the locale.** Never call the string API without `preferredLanguages:`.
3. **Every screen implements `applyLocalization()`**: the ViewController re-runs
   `setupLocalization()`, the Presenter re-runs its `provideX()` methods.
4. **View-model factories take `locale: Locale` and return plain values.** `LocalizableResource<T>`
   is for injected formatters, existing APIs that return one, and sheet content.
5. **Reuse an existing key first; add new keys to `en.lproj` only** (and the extension's catalog
   when relevant); do not edit other languages by hand.
6. **Use the formatter factories** for amounts, prices, and dates — never manual interpolation.

## Related

- code/ui-uikit.md — where `setupLocalization` sits in the view lifecycle
- code/error-handling.md — localized error content
