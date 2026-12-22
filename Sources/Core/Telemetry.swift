import Foundation

/// Значение параметра события: число или строка (так их принимают Firebase, GameAnalytics и прочие).
/// Bool уходит числом 0/1 — в отчётах его удобнее суммировать.
protocol TelemetryValue {
    var telemetryValue: Any { get }
}
extension Int: TelemetryValue { var telemetryValue: Any { self } }
extension Double: TelemetryValue { var telemetryValue: Any { self } }
extension String: TelemetryValue { var telemetryValue: Any { self } }
extension Bool: TelemetryValue { var telemetryValue: Any { self ? 1 : 0 } }

/// Событие аналитики. Имена и параметры — в правилах Firebase (их же понимают остальные сервисы):
/// латиница, цифры и «_», с буквы, имя ≤ 40, ≤ 25 параметров, строка ≤ 100 (`TelemetryTests`)
struct TelemetryEvent {
    let name: String
    let params: [String: Any]
}

/// Куда уходят события: сервис аналитики (`FirebaseTelemetrySink`) или запись для тестов
protocol TelemetrySink: AnyObject {
    func log(_ event: TelemetryEvent)
    func setUserProperty(_ value: String?, name: String)
}

/// Аналитика движка: какие события бывают (`Telemetry.runStart` и т.д.) и куда они уходят.
///
/// Включает её игра: `"analytics": {"enabled": true}` в `skin.json` (базовая — `AnalyticsEnabled` в Info.plist)
/// и SDK сервиса в `project.yml` игры
/// (`skins/README.md`, раздел «Аналитика»). Без этого вызовы ничего не делают — базовая игра (первая игра на движке
/// в App Store) ничего не отправляет. Отладочные сборки не шлют без `-analytics` (тесты, `-demo…`, полигон
/// не портят статистику); `-analyticsLog` печатает события в консоль.
enum Telemetry {
    private(set) static var sinks: [TelemetrySink] = []
    private static var started = false

    /// Подключить приёмники. Зовёт `AppDelegate` при запуске; повторный вызов ничего не делает
    static func start(skin: Skin = .current) {
        guard !started else { return }
        started = true
        guard isEnabled(skin: skin), mayCollect else { return }
        #if canImport(FirebaseAnalytics)
        if let sink = FirebaseTelemetrySink.make() { sinks.append(sink) }
        #endif
        setUserProperty(skin.id, name: "game_pack")
    }

    /// Включила ли игра аналитику: игра-пакет — `skin.json` → `analytics.enabled`; базовая игра (у неё нет
    /// skin.json) — ключ `AnalyticsEnabled: true` в Info.plist (`project.yml` → info). По умолчанию — нет
    static func isEnabled(skin: Skin, info: [String: Any]? = Bundle.main.infoDictionary) -> Bool {
        skin.analyticsEnabled || info?["AnalyticsEnabled"] as? Bool == true
    }

    /// Можно ли собирать в этом запуске: в Release — да, в отладке — только по `-analytics` и не в тестах
    static let mayCollect: Bool = {
        #if DEBUG
        let process = ProcessInfo.processInfo
        if process.environment["XCTestConfigurationFilePath"] != nil { return false }
        return process.arguments.contains("-analytics")
        #else
        return true
        #endif
    }()

    #if DEBUG
    /// Тесты: свои приёмники вместо сервиса
    static func replaceSinks(_ new: [TelemetrySink]) { sinks = new }
    private static let printsEvents = ProcessInfo.processInfo.arguments.contains("-analyticsLog")
    #endif

    static func log(_ name: String, _ params: [String: TelemetryValue] = [:]) {
        let event = TelemetryEvent(name: name, params: params.mapValues(\.telemetryValue))
        #if DEBUG
        if printsEvents { NSLog("[analytics] %@ %@", name, "\(event.params.sorted { $0.key < $1.key })") }
        #endif
        for sink in sinks { sink.log(event) }
    }

    static func setUserProperty(_ value: String?, name: String) {
        for sink in sinks { sink.setUserProperty(value, name: name) }
    }
}

// MARK: - События движка
//
// Все события — здесь, одним списком: по нему строятся отчёты (удержание, длина забегов, где бросают игру,
// на что тратят монеты). Новое событие — новая функция тут и строка в `TelemetryTests`.
// Параметры — id из пакета игры (класс, босс, ствол), без слов конкретной игры: имена событий общие для всех игр.

extension Telemetry {
    /// Экран меню открылся: menu, armory, collection, records, settings, tasks, game
    static func screen(_ name: String) {
        log("screen_view", ["screen_name": name, "screen_class": name])
    }

    /// Новый забег (не «Продолжить» после босса — это тот же забег)
    static func runStart(wave: Int, classID: String?, daily: Bool, weapons: Int, runsBefore: Int, companion: String? = nil,
                         weekly: Bool = false) {
        var params: [String: TelemetryValue] = ["wave": wave, "class": classID ?? "none", "daily": daily,
                                     "weapons": weapons, "run_number": runsBefore + 1]
        params["companion"] = companion
        if weekly { params["weekly"] = true }
        log("run_start", params)
    }

    /// Забег отложен (пауза → меню) и продолжен из записи (`RunSave`); `hours` — сколько он ждал
    static func runSuspended(wave: Int) { log("run_suspend", ["wave": wave]) }
    static func runResumed(wave: Int, hours: Int) { log("run_resume", ["wave": wave, "hours": hours]) }

    /// Волна началась. Последняя `wave_start` забега без `run_end` — игру закрыли посреди боя
    static func waveStart(wave: Int, classID: String?, daily: Bool, weekly: Bool = false) {
        var params: [String: TelemetryValue] = ["wave": wave, "class": classID ?? "none", "daily": daily]
        if weekly { params["weekly"] = true }
        log("wave_start", params)
    }

    static func bossDefeated(boss: String, wave: Int) {
        log("boss_defeated", ["boss": boss, "wave": wave])
    }

    /// Чем кончился забег
    enum RunResult: String {
        /// Герой погиб
        case died
        /// Вышел сам: из паузы в меню или оружейную, после победы над боссом
        case quit
        /// «Начать волну заново» из паузы
        case restart
        /// Задание дня выполнено
        case dailyWon = "daily_won"
    }

    /// Забег закончился. Числа — за весь забег, со всеми «Продолжить» после боссов
    static func runEnd(result: RunResult, startWave: Int, endWave: Int, seconds: Int, kills: Int, coins: Int,
                       bosses: Int, classID: String?, daily: Bool, weekly: Bool = false) {
        var params: [String: TelemetryValue] = ["result": result.rawValue, "start_wave": startWave, "end_wave": endWave,
                        "waves": max(0, endWave - startWave + 1), "seconds": seconds, "kills": kills,
                        "coins": coins, "bosses": bosses, "class": classID ?? "none", "daily": daily]
        if weekly { params["weekly"] = true }
        log("run_end", params)
        if coins > 0 { log("earn_virtual_currency", ["virtual_currency_name": "coins", "value": coins]) }
    }

    /// Что покупают за монеты: weapon, upgrade, skill, skill_level, respec, companion
    static func spend(coins: Int, item: String, category: String) {
        log("spend_virtual_currency", ["virtual_currency_name": "coins", "value": coins,
                                       "item_name": item, "item_category": category])
    }

    /// Класс выбран после первого босса
    static func classSelected(_ classID: String, wave: Int) {
        log("select_class", ["class": classID, "wave": wave])
        setUserProperty(classID, name: "player_class")
    }

    /// Ветка класса выбрана (`cost` > 0 — смена за монеты)
    static func specSelected(_ specID: String, classID: String, tier: Int) {
        log("select_spec", ["spec": specID, "class": classID, "tier": tier])
    }

    // MARK: Забег: усиления, сочетания, эволюции, события

    /// Усиление взято; `source` — boss, wave, event
    static func perkTaken(_ id: String, rarity: String, source: String, wave: Int) {
        log("perk_taken", ["perk": id, "rarity": rarity, "source": source, "wave": wave])
    }
    /// Инструмент окна выбора: reroll, ban, hold; `perk` — какую карточку убрали или отложили
    static func perkTool(_ tool: String, perk: String?, wave: Int) {
        log("perk_tool", ["tool": tool, "perk": perk ?? "none", "wave": wave])
    }
    /// Сочетание усилений собрано
    static func synergy(_ id: String, wave: Int) { log("synergy_ready", ["synergy": id, "wave": wave]) }
    /// Оружие эволюционировало
    static func weaponEvolved(from: String, to: String, wave: Int) {
        log("weapon_evolved", ["from": from, "to": to, "wave": wave])
    }
    /// Событие между волнами показано
    static func eventShown(_ id: String, wave: Int) { log("run_event", ["event": id, "wave": wave]) }
    /// Ответ на событие: номер варианта с 1, 0 — отказ
    static func eventAnswered(_ id: String, choice: Int, wave: Int) {
        log("run_event_choice", ["event": id, "choice": choice, "wave": wave])
    }

    /// Встреча волны (`encounters.json`): started, won, lost
    /// `floor` — этаж мини-карты, у остальных встреч его нет
    static func encounter(_ id: String, result: String, wave: Int, floor: Int? = nil) {
        var params: [String: TelemetryValue] = ["encounter": id, "result": result, "wave": wave]
        if let floor { params["floor"] = floor }
        log("run_encounter", params)
    }

    // MARK: Реклама и покупки (места — `AdPlacement`: revive, double_coins, chest, interstitial)

    /// Кнопка видео за награду показана игроку (воронка «предложили → посмотрели»)
    static func adOffer(_ p: AdPlacement) { log("ad_offer", ["placement": p.rawValue]) }
    /// Реклама открылась
    static func adShow(_ p: AdPlacement) { log("ad_show", ["placement": p.rawValue, "rewarded": p.isRewarded]) }
    /// Видео досмотрено, награда выдана
    static func adReward(_ p: AdPlacement) { log("ad_reward_earned", ["placement": p.rawValue]) }
    /// Доход с показа (AdMob сообщает после показа): сумма — для ARPDAU и LTV
    static func adPaid(_ p: AdPlacement?, value: Double, currency: String) {
        log("ad_paid", ["placement": p?.rawValue ?? "unknown", "value": value, "currency": currency])
    }
    /// Куплено «Убрать рекламу»
    static func removeAdsPurchased(price: String) { log("remove_ads_purchase", ["price": price]) }

    // MARK: Службы платформы

    static func reviewRequested(version: String) { log("review_request", ["version": version]) }
    static func shareOpened(wave: Int) { log("share_open", ["wave": wave]) }
    /// `method` — куда отправили (id приложения или службы)
    static func shareDone(wave: Int, method: String) { log("share", ["wave": wave, "method": String(method.prefix(100))]) }
    static func achievementUnlocked(_ id: String) { log("unlock_achievement", ["achievement_id": String(id.prefix(100))]) }
    static func leaderboardsOpened() { log("leaderboards_open") }
    /// Ответ на предложение напоминать: allowed, denied (отказ в системном окне), not_now
    static func reminderAnswered(_ answer: String) { log("reminder_answer", ["answer": answer]) }
    /// Игру открыли из напоминания
    static func reminderOpened() { log("reminder_open") }
    /// Выбор из двух сохранений: device, cloud, later
    static func cloudAnswered(_ choice: String) { log("cloud_choice", ["choice": choice]) }
    /// Прогресс восстановлен из iCloud на чистом устройстве
    static func cloudRestored(wave: Int) { log("cloud_restore", ["wave": wave]) }

    /// Свойства игрока для разбивки отчётов: лучшая волна десятками («0-9», «10-19», …)
    static func updatePlayer(bestWave: Int, runs: Int) {
        let low = bestWave / 10 * 10
        setUserProperty("\(low)-\(low + 9)", name: "best_wave")
        setUserProperty(runs >= 50 ? "50+" : runs >= 10 ? "10-49" : "\(runs)", name: "runs")
    }
}
