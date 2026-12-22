import SpriteKit
import XCTest
@testable import HordeEngine

/// Службы платформы (`Sources/Platform`): что включает `skin.json`, оценка, карточка, Game Center, напоминание
final class PlatformTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "platform_tests")
        defaults.removePersistentDomain(forName: "platform_tests")
    }

    override func tearDown() { Localization.choice = nil }

    private func config(_ json: String) throws -> PlatformConfig { try JSONDecoder().decode(PlatformConfig.self, from: Data(json.utf8)) }

    // MARK: skin.json

    func testNothingIsOnWithoutFields() throws {
        for c in [PlatformConfig(), try config("{}"), Skin.base.platform] {
            XCTAssertFalse(c.review)
            XCTAssertNil(c.share)
            XCTAssertNil(c.gameCenter)
            XCTAssertNil(c.dailyReminder)
            XCTAssertFalse(c.cloudSave)
        }
        XCTAssertNil(try config(#"{"dailyReminder": {"hour": 20}}"#).dailyReminder, "без enabled — выключено")
        XCTAssertFalse(try config(#"{"review": {}}"#).review)
    }

    /// Другая игра на движке не получает служб демо-игры
    func testSkinDoesNotInheritServices() {
        var base = Skin.current
        base.platform.gameCenter = .init()
        base.platform.cloudSave = true
        let skin = SkinConfig().apply(to: base, id: "other", roots: ["other"], bundle: .main)
        XCTAssertNil(skin.platform.gameCenter)
        XCTAssertFalse(skin.platform.cloudSave)
    }

    func testFieldsAreRead() throws {
        let c = try config(#"""
        {"review": {"enabled": true}, "share": {"title": "Hi"}, "cloudSave": true,
         "gameCenter": {"leaderboards": {"bestWave": "w"}, "achievements": [
            {"id": "a", "when": {"kind": "wave", "value": 10}}, {"id": "b", "when": {"kind": "boss", "value": "ogre"}}]},
         "dailyReminder": {"enabled": true, "hour": 30, "texts": ["x"]}}
        """#)
        XCTAssertTrue(c.review && c.cloudSave)
        XCTAssertEqual(c.share?.title, "Hi")
        XCTAssertNil(c.share?.url, "ссылка необязательна")
        XCTAssertEqual(c.gameCenter?.leaderboards.bestWave, "w")
        XCTAssertNil(c.gameCenter?.leaderboards.daily)
        XCTAssertEqual(c.gameCenter?.achievements.map(\.value), [.count(10), .id("ogre")])
        XCTAssertEqual(c.dailyReminder?.hour, 23)
        XCTAssertNotNil(try config(#"{"share": {"url": "https://example.com/a"}}"#).share?.url)
    }

    /// Достижения игры ссылаются на то, что в её пакете есть, id не повторяются
    func testCurrentPackAchievements() {
        guard let center = Skin.current.platform.gameCenter else { return }
        let ids = center.achievements.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for a in center.achievements {
            switch (a.kind, a.value) {
            case (.boss, .id(let id)): XCTAssertNotNil(BossType(rawValue: id), "\(a.id): нет босса \(id)")
            case (.evolution, .id(let id)): XCTAssertNotNil(WeaponType(rawValue: id), "\(a.id): нет оружия \(id)")
            case (.synergy, .id(let id)): XCTAssertTrue(GameContent.current.synergies.contains { $0.id == id }, "\(a.id): нет сочетания \(id)")
            case (_, .id(let id)): XCTFail("\(a.id): \(a.kind) — нужно число, а не «\(id)»")
            case (.bestiary, .count(let n)): XCTAssertLessThanOrEqual(n, Bestiary.all.count, a.id)
            case (.synergy, .count(let n)): XCTAssertLessThanOrEqual(n, GameContent.current.synergies.count, a.id)
            case (_, .count(let n)): XCTAssertGreaterThan(n, 0, a.id)
            }
        }
    }

    // MARK: Оценка

    func testReviewRules() {
        XCTAssertFalse(ReviewPrompt.shouldAsk(enabled: false, runs: 9, askedVersion: nil, version: "1.0"))
        XCTAssertFalse(ReviewPrompt.shouldAsk(enabled: true, runs: 2, askedVersion: nil, version: "1.0"), "не раньше 3-го забега")
        XCTAssertTrue(ReviewPrompt.shouldAsk(enabled: true, runs: 3, askedVersion: nil, version: "1.0"))
        XCTAssertFalse(ReviewPrompt.shouldAsk(enabled: true, runs: 9, askedVersion: "1.0", version: "1.0"), "раз на версию")
        XCTAssertTrue(ReviewPrompt.shouldAsk(enabled: true, runs: 9, askedVersion: "1.0", version: "1.1"))
        XCTAssertTrue((1...2).contains(ReviewPrompt.delay))
        // Тесты и сценарии отладки окна не вызывают
        XCTAssertFalse(ReviewPrompt.isDue(defaults))
    }

    // MARK: Поделиться

    func testCardAndItems() throws {
        let info = ShareCard.Info(game: "Slime Siege", wave: 123, kills: 4567, className: "Очень длинное название класса",
                                  weapons: WeaponType.allCases.prefix(4).map { ($0.title, $0.iconName) },
                                  perks: RunPerk.allCases.map { ($0.icon, 3) })
        for language in Language.allCases {
            Localization.choice = language
            let image = ShareCard.render(info)
            XCTAssertEqual(image.size, ShareCard.size)
        }
        let plain = ShareCard.items(info, share: .init(title: "Hi", url: nil))
        XCTAssertEqual(plain.count, 2, "без ссылки — картинка и текст")
        XCTAssertTrue(try XCTUnwrap(plain[1] as? String).contains("Slime Siege"))
        XCTAssertEqual(ShareCard.items(info, share: .init(title: nil, url: URL(string: "https://example.com"))).count, 3)
        // Пустой забег: ни оружия, ни усилений
        XCTAssertEqual(ShareCard.render(.init(game: "", wave: 1, kills: 0, className: nil, weapons: [], perks: [])).size, ShareCard.size)
    }

    private static let sizes = [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133),
                                CGSize(width: 834, height: 1210)]

    /// Кнопка в углу не наезжает на заголовок, итоги и остальные кнопки, в том числе с рекламой
    func testShareButtonFitsGameOver() {
        for language in Language.allCases {
            Localization.choice = language
            for size in Self.sizes {
                let dead = GameOverOverlay(sceneSize: size, wave: 120, coins: 99_999, kills: 9_999)
                dead.setAdOffers(revive: true, doubleCoins: true)
                let daily = DailyResultOverlay(sceneSize: size, won: true, goal: "x", reward: 0, coins: 9_999, kills: 999)
                for overlay in [dead, daily] as [DialogOverlay] {
                    let share = overlay.addShareButton { _ in }
                    assertNoOverlap(overlay, "\(language) \(size)")
                    let frame = share.calculateAccumulatedFrame()
                    XCTAssertLessThan(frame.maxX, overlay.sceneSize.width / 2, "\(size)")
                    XCTAssertLessThan(frame.maxY, overlay.top, "\(size)")
                }
            }
        }
    }

    func testWindowsFit() {
        for language in Language.allCases {
            Localization.choice = language
            for size in Self.sizes {
                var save = CloudSave.Save(progress: Data(), inventory: Data(), history: Data())
                save.wave = 157; save.coins = 1_234_567; save.prestige = 12; save.playedAt = Date()
                let snapshot = CloudSave.Snapshot(rev: "r", ancestors: [], owners: [], device: "iPhone", savedAt: Date(), wave: 98, coins: 765_432,
                                                  kills: 0, prestige: 3, progress: Data(), inventory: Data(), history: Data(), comics: [])
                for overlay in [CloudConflictOverlay(sceneSize: size, device: save, cloud: snapshot), ReminderOverlay(sceneSize: size)] as [DialogOverlay] {
                    assertNoOverlap(overlay, "\(language) \(size) \(type(of: overlay))")
                    for label in overlay.children.compactMap({ $0 as? SKLabelNode }) {
                        XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 9, "\(language) \(size) «\(label.text ?? "")»")
                    }
                    for node in overlay.children.dropFirst() {
                        let frame = node.calculateAccumulatedFrame()
                        XCTAssertGreaterThan(frame.minY, -overlay.sceneSize.height / 2, "\(language) \(size) \(node)")
                        XCTAssertLessThan(frame.maxX, overlay.sceneSize.width / 2, "\(language) \(size) \(node)")
                    }
                }
            }
        }
    }

    private func assertNoOverlap(_ overlay: DialogOverlay, _ note: String, line: UInt = #line) {
        let nodes = overlay.children.filter { $0 is SKLabelNode || $0 is GameButton }
        for (i, a) in nodes.enumerated() {
            for b in nodes.dropFirst(i + 1) {
                let cross = a.calculateAccumulatedFrame().intersection(b.calculateAccumulatedFrame())
                XCTAssertFalse(!cross.isNull && cross.width > 1 && cross.height > 1, "\(note): \(a) × \(b)", line: line)
            }
        }
    }

    // MARK: Game Center

    private final class Client: GameCenterClient {
        var isAuthenticated = true
        var playerKey: String? = "p1"
        var accepts = true
        var refused: Set<String> = []
        var log: [String] = []
        func submit(score: Int, leaderboard: String, done: @escaping (Bool) -> Void) {
            let ok = accepts && !refused.contains(leaderboard)
            if ok { log.append("\(leaderboard)=\(score)") }
            done(ok)
        }
        func unlock(achievement: String, done: @escaping (Bool) -> Void) {
            let ok = accepts && !refused.contains(achievement)
            if ok { log.append(achievement) }
            done(ok)
        }
    }

    private func center(_ client: Client) throws -> GameCenter {
        let c = try XCTUnwrap(config(#"""
        {"gameCenter": {"leaderboards": {"bestWave": "wave", "daily": "daily", "kills": "kills"}, "achievements": [
            {"id": "w10", "when": {"kind": "wave", "value": 10}}, {"id": "ogre", "when": {"kind": "boss", "value": "ogre"}},
            {"id": "syn2", "when": {"kind": "synergy", "value": 2}}]}}
        """#).gameCenter)
        return GameCenter(config: c, client: client, defaults: defaults)
    }

    /// Без входа результаты копятся (лучшие), переживают перезапуск и уходят при входе; повторно — только лучше прежнего
    func testScoresWaitForLogin() throws {
        let client = Client()
        client.isAuthenticated = false
        let first = try center(client)
        first.runFinished(wave: 12, kills: 300)
        first.runFinished(wave: 9, kills: 410)
        first.evaluate(.init(wave: 12))
        XCTAssertEqual(client.log, [])
        let second = try center(client)
        client.isAuthenticated = true
        second.flush()
        XCTAssertEqual(Set(client.log), ["wave=12", "kills=410", "w10"])
        client.log = []
        second.runFinished(wave: 12, kills: 100)
        second.evaluate(.init(wave: 40))
        XCTAssertEqual(client.log, [])
        second.runFinished(wave: 13, kills: 100)
        XCTAssertEqual(client.log, ["wave=13"])
    }

    /// Неизвестный id: остальное уходит, запись ждёт своей таблицы
    func testRefusedIdDoesNotBlockOthers() throws {
        let client = Client()
        client.refused = ["wave", "w10"]
        let c = try center(client)
        c.runFinished(wave: 12, kills: 5)
        c.evaluate(.init(wave: 12, bosses: ["ogre"]))
        XCTAssertEqual(Set(client.log), ["kills=5", "ogre"])
        client.refused = []
        c.flush()
        XCTAssertEqual(Set(client.log), ["kills=5", "ogre", "wave=12", "w10"])
    }

    /// Вчерашний результат задания дня в сегодняшнюю таблицу не попадает
    func testDailyScoreExpires() throws {
        let client = Client()
        client.accepts = false
        let c = try center(client)
        let today = DailyChallenge.todayKey
        c.dailyFinished(day: today, points: 700)
        c.dailyFinished(day: today, points: 500)
        client.accepts = true
        c.flush(today: today)
        XCTAssertEqual(client.log, ["daily=700"])
        c.dailyFinished(day: today, points: 600)
        XCTAssertEqual(client.log, ["daily=700"], "хуже отправленного")
        c.dailyFinished(day: "2020-01-01", points: 9_000)
        XCTAssertEqual(client.log, ["daily=700"])
    }

    /// Другой аккаунт Game Center на том же устройстве получает рекорды заново
    func testAnotherPlayerGetsEverythingAgain() throws {
        let client = Client()
        let c = try center(client)
        c.runFinished(wave: 12, kills: 5)
        c.evaluate(.init(wave: 12))
        client.log = []
        client.playerKey = "p2"
        c.flush()
        XCTAssertEqual(Set(client.log), ["wave=12", "kills=5", "w10"])
    }

    func testAchievementConditions() {
        typealias A = PlatformConfig.Achievement
        var p = GameCenter.Progress(wave: 10, bosses: ["ogre"], bossCount: 2, kills: 1000, prestige: 1, bestiary: 12)
        p.synergies = ["a", "b"]; p.evolutions = ["blade"]
        for (kind, value, met) in [(.wave, .count(10), true), (.wave, .count(11), false), (.boss, .id("ogre"), true), (.boss, .id("king"), false),
                                   (.boss, .count(2), true), (.kills, .count(1001), false), (.evolution, .count(1), true),
                                   (.evolution, .id("blade"), true), (.synergy, .count(3), false), (.synergy, .id("a"), true),
                                   (.prestige, .count(1), true), (.bestiary, .count(12), true)] as [(A.Kind, A.Value, Bool)] {
            XCTAssertEqual(GameCenter.isMet(A(id: "x", kind: kind, value: value), p), met, "\(kind) \(value)")
        }
    }

    /// Отладочная сборка сама ничего не отправляет
    func testDebugBuildHasNoGameCenterOrCloud() {
        XCTAssertNil(GameCenter.shared)
        XCTAssertNil(CloudSave.shared)
    }

    // MARK: Задание дня: общее для всех

    func testDayIsUTCForSharedLeaderboard() throws {
        let iso = ISO8601DateFormatter()
        let late = try XCTUnwrap(iso.date(from: "2026-12-22T23:30:00Z")), next = try XCTUnwrap(iso.date(from: "2026-12-23T00:30:00Z"))
        XCTAssertEqual(DailyChallenge.dayKey(late, shared: true), "2026-12-22")
        XCTAssertEqual(DailyChallenge.dayKey(next, shared: true), "2026-12-23")
        XCTAssertEqual(DailyChallenge.dayKey(late, shared: false), DailyChallenge.dayString(late), "без таблицы — как прежде")
    }

    /// Одинаково у всех, кто дошёл до волны дня; кому волну урезали — вне таблицы
    func testEveryoneOnTheLeaderboardPlaysTheSame() {
        for day in 1...28 {
            let key = String(format: "2026-12-%02d", day)
            let far = DailyChallenge.forDay(key, maxWave: 500), near = DailyChallenge.forDay(key, maxWave: 1)
            XCTAssertTrue(far.isRanked)
            XCTAssertEqual(far, DailyChallenge.forDay(key, maxWave: 90))
            XCTAssertEqual(near.isRanked, near.startWave == far.startWave)
            XCTAssertEqual(near.rule, far.rule)
            XCTAssertEqual(near.weapon, far.weapon)
        }
    }

    /// Награда взята по местному «завтра» до перехода на UTC — второй раз за тот же день не даётся
    func testRewardIsNotRepeatedAfterSwitchToUTC() {
        let c = DailyChallenge.forDay("2026-12-22", maxWave: 40)
        XCTAssertFalse(c.isUnclaimed(lastClaimed: "2026-12-23", shared: true))
        XCTAssertTrue(c.isUnclaimed(lastClaimed: "2026-12-23", shared: false))
        XCTAssertTrue(c.isUnclaimed(lastClaimed: "2026-12-21", shared: true))
        XCTAssertFalse(c.isUnclaimed(lastClaimed: "2026-12-22", shared: true))
    }

    func testDailyScoreOrder() {
        let won = DailyScore.points(won: true, progress: 1, target: 1, kills: 0, seconds: 9_999)
        let lost = DailyScore.points(won: false, progress: 59, target: 60, kills: 99_999, seconds: 5)
        XCTAssertGreaterThan(won, lost)
        XCTAssertGreaterThan(DailyScore.points(won: true, progress: 1, target: 1, kills: 0, seconds: 60), won, "быстрее — выше")
        XCTAssertGreaterThan(DailyScore.points(won: false, progress: 2, target: 3, kills: 0, seconds: 0),
                             DailyScore.points(won: false, progress: 1, target: 3, kills: 0, seconds: 0))
    }

    // MARK: Напоминание

    func testReminderPlan() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        let config = PlatformConfig.Reminder(hour: 19, texts: ["a", "b"])
        func at(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }
        func plan(_ now: Date, _ claimed: String?) -> [DailyReminder.Planned] {
            DailyReminder.plan(now: now, config: config, claimed: claimed, calendar: calendar) { DailyChallenge.dayString($0, calendar: calendar) }
        }
        let noon = try at("2026-12-22T11:00:00Z")
        let all = plan(noon, "2026-12-21")
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(all.first?.date, try at("2026-12-22T18:00:00Z"), "19:00 местного")
        XCTAssertEqual(Set(all.map(\.id)).count, 7)
        XCTAssertNotEqual(all[0].text, all[1].text, "тексты по кругу")
        XCTAssertEqual(plan(noon, "2026-12-22").first?.date, try at("2026-12-23T18:00:00Z"), "пройдено — сегодня не напоминать")
        XCTAssertEqual(plan(try at("2026-12-22T20:00:00Z"), nil).count, 6, "сегодняшний час прошёл")
        XCTAssertEqual(DailyReminder.plan(now: noon, config: .init(hour: 9, texts: []), claimed: nil, calendar: calendar) { _ in "x" }.first?.text,
                       DailyReminder.defaultText)
    }
}
