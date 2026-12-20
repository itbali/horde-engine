#if canImport(GoogleMobileAds) && canImport(UserMessagingPlatform)
import GoogleMobileAds
import UIKit
import UserMessagingPlatform

/// Google AdMob + окно согласия Google (UMP, ЕС/Великобритания/Швейцария). Собирается, только если игра подключила
/// пакет swift-package-manager-google-mobile-ads; ID приложения — `GADApplicationIdentifier` в Info.plist игры.
/// Окно «Разрешить отслеживание» (ATT) не показываем (свод монетизации): реклама без IDFA, неперсональная вне согласия.
final class GoogleAdProvider: NSObject, AdProvider, FullScreenContentDelegate {
    private var units: [AdPlacement: String] = [:]
    private var rewarded: [AdPlacement: RewardedAd] = [:]
    private var interstitial: InterstitialAd?
    private var loading: Set<AdPlacement> = []
    /// Показанный ролик → место и что сделать при закрытии
    private var showing: [ObjectIdentifier: (placement: AdPlacement, close: () -> Void)] = [:]
    private var started = false
    private var onReady: ((Bool) -> Void)?

    func start(units: [AdPlacement: String], from viewController: UIViewController?, ready: @escaping (Bool) -> Void) {
        self.units = units
        onReady = ready
        let parameters = RequestParameters()
        #if DEBUG
        // `-demoEEA`: окно согласия как у игрока из ЕС (проверка на симуляторе)
        if ProcessInfo.processInfo.arguments.contains("-demoEEA") {
            let debug = DebugSettings()
            debug.geography = .EEA
            parameters.debugSettings = debug
        }
        #endif
        ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { [weak self] _ in
            // Ошибка обновления не мешает: canRequestAds помнит согласие прошлых запусков
            ConsentForm.loadAndPresentIfRequired(from: viewController) { _ in
                guard let self else { return }
                if ConsentInformation.shared.canRequestAds { self.startSDK() } else { self.finish(false) }
            }
        }
        // Согласие уже есть с прошлого раза — не ждём сети
        if ConsentInformation.shared.canRequestAds { startSDK() }
    }

    private func startSDK() {
        guard !started else { return }
        started = true
        MobileAds.shared.start { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                for placement in self.units.keys { self.load(placement) }
                self.finish(true)
            }
        }
    }

    private func finish(_ ok: Bool) {
        onReady?(ok)
        onReady = nil
    }

    private func load(_ placement: AdPlacement) {
        guard let unit = units[placement], !loading.contains(placement), !isLoaded(placement) else { return }
        loading.insert(placement)
        let retry: () -> Void = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self?.load(placement) }
        }
        if placement.isRewarded {
            RewardedAd.load(with: unit, request: Request()) { [weak self] ad, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading.remove(placement)
                    guard let ad else { retry(); return }
                    ad.fullScreenContentDelegate = self
                    self.rewarded[placement] = ad
                    Ads.onChange?()
                }
            }
        } else {
            InterstitialAd.load(with: unit, request: Request()) { [weak self] ad, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading.remove(placement)
                    guard let ad else { retry(); return }
                    ad.fullScreenContentDelegate = self
                    self.interstitial = ad
                    Ads.onChange?()
                }
            }
        }
    }

    func isLoaded(_ placement: AdPlacement) -> Bool {
        placement.isRewarded ? rewarded[placement] != nil : interstitial != nil
    }

    func show(_ placement: AdPlacement, from viewController: UIViewController,
              onReward: @escaping () -> Void, onClose: @escaping () -> Void) -> Bool {
        let close: () -> Void = { [weak self] in
            onClose()
            self?.load(placement)
        }
        if placement.isRewarded {
            guard let ad = rewarded.removeValue(forKey: placement) else { return false }
            showing[ObjectIdentifier(ad)] = (placement, close)
            ad.present(from: viewController, userDidEarnRewardHandler: onReward)
        } else {
            guard let ad = interstitial else { return false }
            interstitial = nil
            showing[ObjectIdentifier(ad)] = (placement, close)
            ad.present(from: viewController)
        }
        return true
    }

    private func closed(_ ad: FullScreenPresentingAd) {
        showing.removeValue(forKey: ObjectIdentifier(ad))?.close()
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { closed(ad) }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) { closed(ad) }

    /// Доход с показа (от AdMob): в аналитику — для ARPDAU и LTV
    func ad(_ ad: FullScreenPresentingAd, didRecordPaidEventWith value: AdValue) {
        let placement = showing[ObjectIdentifier(ad)]?.placement
        Telemetry.adPaid(placement, value: value.value.doubleValue, currency: value.currencyCode)
    }

    var privacyOptionsRequired: Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    func presentPrivacyOptions(from viewController: UIViewController) {
        ConsentForm.presentPrivacyOptionsForm(from: viewController) { _ in }
    }
}
#endif
