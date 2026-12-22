import XCTest
@testable import HordeEngine

/// Аналитика движка (`Telemetry`): события проходят правила Firebase (иначе сервис молча их выбросит),
/// базовая игра ничего не отправляет, тесты и отладка — тоже
final class TelemetryTests: XCTestCase {
    private final class Recorder: TelemetrySink {
        var events: [TelemetryEvent] = []
        var properties: [String: String?] = [:]
        func log(_ event: TelemetryEvent) { events.append(event) }
        func setUserProperty(_ value: String?, name: String) { properties[name] = value }
    }

    private var recorder: Recorder!

    override func setUp() {
        recorder = Recorder()
        Telemetry.replaceSinks([recorder])
    }

    override func tearDown() {
        Telemetry.replaceSinks([])
    }

    /// Каждое событие движка — по разу, с самыми длинными значениями, какие бывают
    private func fireEveryEvent() {
        Telemetry.screen("collection")
        Telemetry.runStart(wave: 31, classID: "herbalist", daily: false, weapons: 4, runsBefore: 120)
        Telemetry.waveStart(wave: 32, classID: nil, daily: true)
        Telemetry.bossDefeated(boss: "bramble_knight", wave: 40)
        Telemetry.runEnd(result: .died, startWave: 31, endWave: 44, seconds: 900, kills: 1500, coins: 4200,
                         bosses: 1, classID: "herbalist", daily: false)
        Telemetry.spend(coins: 1500, item: "herbalist_100_sporebearer", category: "skill_level")
        Telemetry.classSelected("tinker", wave: 10)
        Telemetry.specSelected("herbalist_100_sporebearer", classID: "herbalist", tier: 100)
        Telemetry.updatePlayer(bestWave: 999, runs: 75)
        for p in AdPlacement.allCases {
            Telemetry.adOffer(p)
            Telemetry.adShow(p)
            Telemetry.adReward(p)
            Telemetry.adPaid(p, value: 0.0123, currency: "EUR")
        }
        Telemetry.adPaid(nil, value: 0.01, currency: "USD")
        Telemetry.removeAdsPurchased(price: "4,99 €")
        Telemetry.reviewRequested(version: "2.1.10")
        Telemetry.shareOpened(wave: 120)
        Telemetry.shareDone(wave: 120, method: String(repeating: "com.example.share.", count: 10))
        Telemetry.achievementUnlocked(String(repeating: "com.example.achievement.", count: 6))
        Telemetry.leaderboardsOpened()
        Telemetry.reminderAnswered("not_now")
        Telemetry.reminderOpened()
        Telemetry.cloudAnswered("device")
        Telemetry.cloudRestored(wave: 57)
    }

    // MARK: Правила Firebase (firebase.google.com/docs/reference/cpp/group/event-names и limits)

    private static let reservedEvents: Set<String> = [
        "ad_activeview", "ad_click", "ad_exposure", "ad_query", "ad_reward", "adunit_exposure", "app_background",
        "app_clear_data", "app_exception", "app_remove", "app_store_refund", "app_store_subscription_cancel",
        "app_store_subscription_convert", "app_store_subscription_renew", "app_update", "app_upgrade",
        "dynamic_link_app_open", "dynamic_link_app_update", "dynamic_link_first_open", "error", "first_open",
        "first_visit", "in_app_purchase", "notification_dismiss", "notification_foreground", "notification_open",
        "notification_receive", "os_update", "session_start", "session_start_with_rollout", "user_engagement",
    ]
    private static let reservedPrefixes = ["firebase_", "google_", "ga_"]
    private static let reservedProperties: Set<String> = [
        "first_open_after_install", "first_open_time", "first_visit_time", "last_deep_link_referrer", "user_id",
    ]

    private func isIdentifier(_ s: String, max: Int) -> Bool {
        guard let first = s.unicodeScalars.first, CharacterSet.letters.contains(first), s.count <= max else { return false }
        return s.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" }
            && !Self.reservedPrefixes.contains { s.hasPrefix($0) }
    }

    func testEveryEventFollowsFirebaseRules() {
        fireEveryEvent()
        XCTAssertFalse(recorder.events.isEmpty)
        for event in recorder.events {
            XCTAssertTrue(isIdentifier(event.name, max: 40), "имя события «\(event.name)»")
            XCTAssertFalse(Self.reservedEvents.contains(event.name), "«\(event.name)» — имя Firebase, его не отправить")
            XCTAssertLessThanOrEqual(event.params.count, 25, event.name)
            for (key, value) in event.params {
                XCTAssertTrue(isIdentifier(key, max: 40), "\(event.name): параметр «\(key)»")
                switch value {
                case let s as String: XCTAssertLessThanOrEqual(s.count, 100, "\(event.name).\(key)")
                case is Int, is Double: break
                default: XCTFail("\(event.name).\(key): \(type(of: value)) — только число или строка")
                }
            }
        }
        for (name, value) in recorder.properties {
            XCTAssertTrue(isIdentifier(name, max: 24), "свойство игрока «\(name)»")
            XCTAssertFalse(Self.reservedProperties.contains(name), name)
            XCTAssertLessThanOrEqual(value?.count ?? 0, 36, name)
        }
    }

    // MARK: Содержимое

    func testRunEndCountsWholeRunAndEarnedCoins() {
        Telemetry.runEnd(result: .quit, startWave: 1, endWave: 10, seconds: 300, kills: 200, coins: 500,
                         bosses: 1, classID: nil, daily: false)
        XCTAssertEqual(recorder.events.map(\.name), ["run_end", "earn_virtual_currency"])
        let end = recorder.events[0].params
        XCTAssertEqual(end["waves"] as? Int, 10, "волны 1…10 — десять волн")
        XCTAssertEqual(end["result"] as? String, "quit")
        XCTAssertEqual(end["class"] as? String, "none")
        XCTAssertEqual(end["daily"] as? Int, 0, "Bool уходит числом")
        XCTAssertEqual(recorder.events[1].params["value"] as? Int, 500)

        recorder.events.removeAll()
        Telemetry.runEnd(result: .died, startWave: 5, endWave: 5, seconds: 20, kills: 0, coins: 0,
                         bosses: 0, classID: "knight", daily: false)
        XCTAssertEqual(recorder.events.map(\.name), ["run_end"], "без монет — без earn_virtual_currency")
    }

    func testPlayerBuckets() {
        Telemetry.updatePlayer(bestWave: 37, runs: 9)
        XCTAssertEqual(recorder.properties["best_wave"], "30-39")
        XCTAssertEqual(recorder.properties["runs"], "9")
        Telemetry.updatePlayer(bestWave: 0, runs: 10)
        XCTAssertEqual(recorder.properties["best_wave"], "0-9")
        XCTAssertEqual(recorder.properties["runs"], "10-49")
    }

    // MARK: Кто отправляет

    /// Базовый скин (демо-игра движка) ничего не отправляет: аналитика выключена, её включает игра своим Info.plist
    func testBaseGameSendsNothing() {
        XCTAssertFalse(Skin.base.analyticsEnabled)
        XCTAssertFalse(Telemetry.isEnabled(skin: .base), "базовый скин аналитику не включает")
        XCTAssertTrue(Telemetry.isEnabled(skin: .base, info: ["AnalyticsEnabled": true]), "включить можно и без skin.json")
    }

    func testSkinJsonEnablesAnalytics() throws {
        let on = try JSONDecoder().decode(SkinConfig.self, from: Data(#"{"analytics": {"enabled": true}}"#.utf8))
        XCTAssertEqual(on.analytics?.enabled, true)
        let none = try JSONDecoder().decode(SkinConfig.self, from: Data("{}".utf8))
        XCTAssertNil(none.analytics, "без поля — как у базового скина, выключено")
    }

    /// Тесты и отладочные запуски без `-analytics` статистику не портят
    func testTestsDoNotCollect() {
        XCTAssertFalse(Telemetry.mayCollect)
    }
}
