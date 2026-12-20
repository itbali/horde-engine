import Foundation

/// Когда можно показывать рекламу — правила свода монетизации, без SDK (проверяется тестами).
/// Состояние — отдельный ключ `UserDefaults` (`ads_state`), не в сохранении прогресса.
struct AdPolicy: Equatable {
    struct State: Codable, Equatable {
        var sessions = 0
        var runsSinceInterstitial = 0
        var lastFullscreen: Date?
        var lastRewarded: Date?
        var chestReadyAt: Date?
    }

    var config: AdConfig
    var state = State()
    /// Куплено «Убрать рекламу»
    var adsRemoved = false

    // MARK: Правила

    func canShowInterstitial(now: Date) -> Bool {
        let r = config.interstitial
        guard config.enabled, !adsRemoved, state.sessions > r.skipFirstSessions else { return false }
        guard state.runsSinceInterstitial >= r.everyRuns else { return false }
        if let last = state.lastFullscreen, now.timeIntervalSince(last) < r.minSeconds { return false }
        if let reward = state.lastRewarded, now.timeIntervalSince(reward) < r.afterRewardedSeconds { return false }
        return true
    }

    /// Возрождение: раз за забег, не в задании дня (там своё испытание)
    func canOfferRevive(revivedThisRun: Bool, daily: Bool) -> Bool {
        config.enabled && !revivedThisRun && (!daily || config.reviveInDaily)
    }

    /// ×2 монеты в итогах: были монеты и ещё не удваивали
    func canOfferDoubleCoins(runCoins: Int, doubled: Bool) -> Bool {
        config.enabled && runCoins > 0 && !doubled
    }

    func chestReady(now: Date) -> Bool {
        config.enabled && (state.chestReadyAt.map { now >= $0 } ?? true)
    }

    func chestCoins(bestWave: Int) -> Int { config.chest.coinsBase + config.chest.coinsPerWave * max(1, bestWave) }

    // MARK: События

    mutating func sessionStarted() { state.sessions += 1 }
    mutating func runFinished() { state.runsSinceInterstitial += 1 }

    mutating func interstitialShown(now: Date) {
        state.runsSinceInterstitial = 0
        state.lastFullscreen = now
    }

    mutating func rewardedShown(_ placement: AdPlacement, now: Date) {
        state.lastFullscreen = now
        state.lastRewarded = now
        if placement == .chest { state.chestReadyAt = now.addingTimeInterval(config.chest.cooldownHours * 3600) }
    }
}
