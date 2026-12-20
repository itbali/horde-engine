import SpriteKit
import UIKit

/// Сервис рекламы под движком: согласие (ЕС), загрузка и показ. Реализации — `GoogleAdProvider`
/// (если игра подключила Google Mobile Ads), `FakeAdProvider` (тесты, `-demoAds`), без SDK — `NoAdProvider`.
protocol AdProvider: AnyObject {
    /// Окно согласия (где нужно) и запуск SDK; `ready(true)` — рекламу можно грузить
    func start(units: [AdPlacement: String], from viewController: UIViewController?, ready: @escaping (Bool) -> Void)
    func isLoaded(_ placement: AdPlacement) -> Bool
    /// Показ. `onReward` — досмотрел видео за награду (до `onClose`); `onClose` — закрыт всегда.
    /// false — показать нечего (кнопка не должна была быть видна)
    func show(_ placement: AdPlacement, from viewController: UIViewController,
              onReward: @escaping () -> Void, onClose: @escaping () -> Void) -> Bool
    /// Нужна ли кнопка «Настройки конфиденциальности» (ЕС: игрок может отозвать согласие)
    var privacyOptionsRequired: Bool { get }
    func presentPrivacyOptions(from viewController: UIViewController)
}

final class NoAdProvider: AdProvider {
    func start(units: [AdPlacement: String], from viewController: UIViewController?, ready: @escaping (Bool) -> Void) { ready(false) }
    func isLoaded(_ placement: AdPlacement) -> Bool { false }
    func show(_ placement: AdPlacement, from viewController: UIViewController,
              onReward: @escaping () -> Void, onClose: @escaping () -> Void) -> Bool { false }
    var privacyOptionsRequired: Bool { false }
    func presentPrivacyOptions(from viewController: UIViewController) {}
}

/// Реклама «понарошку»: всегда загружена, показ мгновенный и с наградой (`rewards: false` — игрок закрыл видео)
final class FakeAdProvider: AdProvider {
    var loaded = true
    var rewards = true
    private(set) var shown: [AdPlacement] = []
    func start(units: [AdPlacement: String], from viewController: UIViewController?, ready: @escaping (Bool) -> Void) { ready(true) }
    func isLoaded(_ placement: AdPlacement) -> Bool { loaded }
    func show(_ placement: AdPlacement, from viewController: UIViewController,
              onReward: @escaping () -> Void, onClose: @escaping () -> Void) -> Bool {
        guard loaded else { return false }
        shown.append(placement)
        if rewards && placement.isRewarded { onReward() }
        onClose()
        return true
    }
    var privacyOptionsRequired: Bool { true }
    func presentPrivacyOptions(from viewController: UIViewController) {}
}

/// Реклама в игре: что можно показать сейчас (правила — `AdPolicy`, наличие ролика — сервис) и сам показ.
/// Включает игра в `skin.json` → `ads` и пакетом SDK в своём project.yml; иначе всё «недоступно» и кнопок нет.
enum Ads {
    private static let stateKey = "ads_state"

    static var provider: AdProvider = makeProvider()
    static private(set) var policy = AdPolicy(config: Skin.current.ads, state: loadState())
    /// Сервис готов (согласие получено, SDK запущен)
    static private(set) var ready = false
    /// Что-то поменялось (ролик загрузился, покупка) — экран может перерисовать кнопки
    static var onChange: (() -> Void)?

    static var enabled: Bool { policy.config.enabled }

    private static func makeProvider() -> AdProvider {
        guard Skin.current.ads.enabled else { return NoAdProvider() }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoAds") { return FakeAdProvider() }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return NoAdProvider() }
        #endif
        #if canImport(GoogleMobileAds)
        return GoogleAdProvider()
        #else
        return NoAdProvider()
        #endif
    }

    /// Тестовые блоки Google вместо своих: в отладке и в сборке для своего телефона (Info.plist `AdsTestUnits` = YES,
    /// напр. из настройки сборки `ADS_TEST_UNITS=YES`) — свою настоящую рекламу смотреть и нажимать нельзя
    static var useTestUnits: Bool {
        #if DEBUG
        return true
        #else
        let value = Bundle.main.object(forInfoDictionaryKey: "AdsTestUnits")
        if let flag = value as? Bool { return flag }
        if let text = value as? String { return ["YES", "TRUE", "1"].contains(text.uppercased()) }
        return false
        #endif
    }

    /// Запуск при появлении окна игры (окно согласия ЕС показывается поверх него)
    static func start(from viewController: UIViewController?) {
        guard enabled else { return }
        policy.sessionStarted()
        saveState()
        Store.shared.start()
        var units: [AdPlacement: String] = [:]
        for p in AdPlacement.allCases {
            guard let unit = p.unit(policy.config.units) else { continue }
            units[p] = useTestUnits ? p.testUnit : unit
        }
        provider.start(units: units, from: viewController) { ok in
            ready = ok
            onChange?()
        }
    }

    // MARK: Что доступно

    static func isLoaded(_ p: AdPlacement) -> Bool { enabled && ready && provider.isLoaded(p) }

    static func canRevive(revivedThisRun: Bool, daily: Bool) -> Bool {
        policy.canOfferRevive(revivedThisRun: revivedThisRun, daily: daily) && isLoaded(.revive)
    }

    static func canDoubleCoins(runCoins: Int, doubled: Bool) -> Bool {
        policy.canOfferDoubleCoins(runCoins: runCoins, doubled: doubled) && isLoaded(.doubleCoins)
    }

    static func chestReady(now: Date = Date()) -> Bool { policy.chestReady(now: now) }
    static var chestReadyAt: Date? { policy.state.chestReadyAt }
    static func chestCoins(bestWave: Int) -> Int { policy.chestCoins(bestWave: bestWave) }

    // MARK: Показ

    /// Видео за награду. `reward` вызывается ровно один раз и только при досмотре — награду начислять и сохранять
    /// там же; `closed` — всегда, после награды или без неё
    @discardableResult
    static func showRewarded(_ p: AdPlacement, from scene: SKScene, reward: @escaping () -> Void,
                             closed: @escaping () -> Void = {}) -> Bool {
        guard p.isRewarded, isLoaded(p), let vc = scene.view?.window?.rootViewController else { return false }
        Telemetry.adShow(p)
        var rewarded = false
        MusicManager.shared.pause()
        let shown = provider.show(p, from: vc, onReward: {
            guard !rewarded else { return }
            rewarded = true
            policy.rewardedShown(p, now: Date())
            saveState()
            Telemetry.adReward(p)
            reward()
        }, onClose: {
            MusicManager.shared.resume()
            closed()
            onChange?()
        })
        if !shown { MusicManager.shared.resume() }
        return shown
    }

    /// Конец забега: межстраничная, если правила разрешают, затем `then` (всегда — с рекламой или без)
    static func runFinished(from scene: SKScene, then: @escaping () -> Void) {
        guard enabled else { then(); return }
        policy.runFinished()
        saveState()
        guard policy.canShowInterstitial(now: Date()), isLoaded(.interstitial),
              let vc = scene.view?.window?.rootViewController else { then(); return }
        Telemetry.adShow(.interstitial)
        MusicManager.shared.pause()
        let shown = provider.show(.interstitial, from: vc, onReward: {}, onClose: {
            policy.interstitialShown(now: Date())
            saveState()
            MusicManager.shared.resume()
            then()
        })
        if !shown { MusicManager.shared.resume(); then() }
    }

    /// Показ кнопки «видео за награду» (для воронки: предложили → посмотрели)
    static func offered(_ p: AdPlacement) { Telemetry.adOffer(p) }

    // MARK: Покупка и согласие

    static func setAdsRemoved(_ removed: Bool) {
        guard policy.adsRemoved != removed else { return }
        policy.adsRemoved = removed
        onChange?()
    }

    static var privacyOptionsRequired: Bool { enabled && provider.privacyOptionsRequired }

    static func presentPrivacyOptions(from scene: SKScene) {
        guard let vc = scene.view?.window?.rootViewController else { return }
        provider.presentPrivacyOptions(from: vc)
    }

    // MARK: Состояние

    private static func loadState() -> AdPolicy.State {
        guard let raw = UserDefaults.standard.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(AdPolicy.State.self, from: raw) else { return AdPolicy.State() }
        return state
    }

    private static func saveState() {
        if let raw = try? JSONEncoder().encode(policy.state) { UserDefaults.standard.set(raw, forKey: stateKey) }
    }

    #if DEBUG
    /// Тесты: свой сервис и правила
    static func replace(provider new: AdProvider, policy newPolicy: AdPolicy, ready isReady: Bool = true) {
        provider = new
        policy = newPolicy
        ready = isReady
    }
    #endif
}
