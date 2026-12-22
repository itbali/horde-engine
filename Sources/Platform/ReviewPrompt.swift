import StoreKit
import UIKit

/// Просьба об оценке (`skin.json` → `review.enabled`): системное окно после победы над боссом, не раньше третьего
/// забега, раз на версию игры, через `delay` секунд после окна победы и никогда по кнопке. Показывать ли его на
/// самом деле, решает система (не чаще трёх раз в год)
enum ReviewPrompt {
    static let delay: TimeInterval = 1.5
    static let minRuns = 3
    private static let versionKey = "review_asked_version"
    private static let runsKey = "review_runs_started"

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    static func shouldAsk(enabled: Bool, runs: Int, askedVersion: String?, version: String) -> Bool {
        enabled && runs >= minRuns && askedVersion != version
    }

    /// Новый забег начат. `finished` — забеги из истории: у игрока, который обновился, счёт идёт не с нуля
    static func runStarted(finished: Int, _ defaults: UserDefaults = .standard) {
        let before = defaults.object(forKey: runsKey) as? Int ?? finished
        defaults.set(before + 1, forKey: runsKey)
    }

    static func isDue(_ defaults: UserDefaults = .standard) -> Bool {
        if PlatformConfig.hasArgument("-demoReview") { return PlatformConfig.current.review }
        guard !PlatformConfig.isScripted else { return false }
        return shouldAsk(enabled: PlatformConfig.current.review, runs: defaults.integer(forKey: runsKey),
                         askedVersion: defaults.string(forKey: versionKey), version: version)
    }

    /// Окно победы всё ещё открыто — спросить. Отметка о версии ставится до показа: ответа система не сообщает
    static func ask(in scene: UIWindowScene, _ defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: versionKey)
        Telemetry.reviewRequested(version: version)
        Task { @MainActor in AppStore.requestReview(in: scene) }
    }
}
