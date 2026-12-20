import Foundation

/// Реклама игры — `skin.json` → `ads`. Нет раздела или `enabled: false` — рекламы нет (базовая игра).
///
/// Места показа (свод монетизации): видео за награду — возрождение раз за забег, ×2 монеты в итогах,
/// бесплатный сундук раз в несколько часов; межстраничная — только между забегами и не чаще правил ниже.
/// Видео за награду всегда по выбору игрока. Покупка `removeAds` убирает межстраничную, видео остаются.
struct AdConfig: Decodable, Equatable {
    var enabled: Bool = false
    /// ID блоков AdMob по местам (`ca-app-pub-…/…`). В отладочной сборке всегда тестовые блоки Google
    var units: Units = Units()
    var interstitial: InterstitialRules = InterstitialRules()
    var chest: Chest = Chest()
    /// Доля здоровья после возрождения
    var reviveHealth: Double = 0.5
    /// Неуязвимость после возрождения, с
    var reviveShield: Double = 3
    /// Возрождение за видео и в задании дня (по умолчанию — нет: испытание с одной жизнью)
    var reviveInDaily = false
    /// ID покупки «Убрать рекламу» в App Store Connect (non-consumable); nil — покупки нет
    var removeAdsProduct: String?

    struct Units: Decodable, Equatable {
        var revive: String?
        var doubleCoins: String?
        var chest: String?
        var interstitial: String?
    }

    struct InterstitialRules: Decodable, Equatable {
        /// Не в первую сессию
        var skipFirstSessions: Int = 1
        /// Не чаще раза в N забегов
        var everyRuns: Int = 3
        /// И не чаще раза в N секунд
        var minSeconds: Double = 150
        /// Не сразу после видео за награду
        var afterRewardedSeconds: Double = 60

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = InterstitialRules.init()
            skipFirstSessions = try c.decodeIfPresent(Int.self, forKey: .skipFirstSessions) ?? d.skipFirstSessions
            everyRuns = try c.decodeIfPresent(Int.self, forKey: .everyRuns) ?? d.everyRuns
            minSeconds = try c.decodeIfPresent(Double.self, forKey: .minSeconds) ?? d.minSeconds
            afterRewardedSeconds = try c.decodeIfPresent(Double.self, forKey: .afterRewardedSeconds) ?? d.afterRewardedSeconds
        }
        private enum CodingKeys: String, CodingKey { case skipFirstSessions, everyRuns, minSeconds, afterRewardedSeconds }
    }

    struct Chest: Decodable, Equatable {
        var cooldownHours: Double = 4
        /// Монеты: base + perWave × лучшая волна
        var coinsBase: Int = 200
        var coinsPerWave: Int = 10
        /// Вещь в рюкзак, если есть место
        var item: Bool = true

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Chest.init()
            cooldownHours = try c.decodeIfPresent(Double.self, forKey: .cooldownHours) ?? d.cooldownHours
            coinsBase = try c.decodeIfPresent(Int.self, forKey: .coinsBase) ?? d.coinsBase
            coinsPerWave = try c.decodeIfPresent(Int.self, forKey: .coinsPerWave) ?? d.coinsPerWave
            item = try c.decodeIfPresent(Bool.self, forKey: .item) ?? d.item
        }
        private enum CodingKeys: String, CodingKey { case cooldownHours, coinsBase, coinsPerWave, item }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        units = try c.decodeIfPresent(Units.self, forKey: .units) ?? Units()
        interstitial = try c.decodeIfPresent(InterstitialRules.self, forKey: .interstitial) ?? InterstitialRules()
        chest = try c.decodeIfPresent(Chest.self, forKey: .chest) ?? Chest()
        reviveHealth = try c.decodeIfPresent(Double.self, forKey: .reviveHealth) ?? 0.5
        reviveShield = try c.decodeIfPresent(Double.self, forKey: .reviveShield) ?? 3
        reviveInDaily = try c.decodeIfPresent(Bool.self, forKey: .reviveInDaily) ?? false
        removeAdsProduct = try c.decodeIfPresent(String.self, forKey: .removeAdsProduct)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, units, interstitial, chest, reviveHealth, reviveShield, reviveInDaily, removeAdsProduct
    }
}

/// Место показа: id — имя в аналитике и в `AdConfig.units`
enum AdPlacement: String, CaseIterable {
    case revive
    case doubleCoins = "double_coins"
    case chest
    case interstitial

    var isRewarded: Bool { self != .interstitial }

    func unit(_ units: AdConfig.Units) -> String? {
        switch self {
        case .revive: return units.revive
        case .doubleCoins: return units.doubleCoins
        case .chest: return units.chest
        case .interstitial: return units.interstitial
        }
    }

    /// Тестовые блоки Google (developers.google.com/admob/ios/test-ads): в отладке — только они,
    /// чтобы не кликнуть свою настоящую рекламу (за это AdMob блокирует аккаунт)
    var testUnit: String {
        isRewarded ? "ca-app-pub-3940256099942544/1712485313" : "ca-app-pub-3940256099942544/4411468910"
    }
}
