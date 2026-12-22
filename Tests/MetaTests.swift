import XCTest
@testable import HordeEngine

/// Деньги и логика долгого прогресса (`Meta.swift`, `RunState.swift`)
final class MetaTests: XCTestCase {

    // MARK: Монеты

    func testCoinMultiplierCapped() {
        XCTAssertEqual(CoinMath.coins(100, greedLevel: 0), 100)
        XCTAssertEqual(CoinMath.coins(10, greedLevel: 5), 15)
        // Всё сразу: Greed 10 (×2), серия ×2, лихорадка ×1.56, престиж 10 (×2) — потолок ×5
        XCTAssertEqual(CoinMath.coins(100, greedLevel: 10, combo: 2, perk: 1.5625, prestige: 10), 500)
    }

    func testComboMultiplier() {
        XCTAssertEqual(CoinMath.comboMultiplier(0), 1)
        XCTAssertEqual(CoinMath.comboMultiplier(9), 1)
        XCTAssertEqual(CoinMath.comboMultiplier(10), 1.1, accuracy: 1e-9)
        XCTAssertEqual(CoinMath.comboMultiplier(55), 1.5, accuracy: 1e-9)
        XCTAssertEqual(CoinMath.comboMultiplier(500), 2)
    }

    // MARK: Серия дней

    func testStreakConsecutiveAndGaps() {
        XCTAssertEqual(DailyStreak.next(streak: 0, lastDay: nil, today: "2026-12-10"), 1)
        XCTAssertEqual(DailyStreak.next(streak: 3, lastDay: "2026-12-09", today: "2026-12-10"), 4)
        // Через месяц и год
        XCTAssertEqual(DailyStreak.next(streak: 3, lastDay: "2026-12-31", today: "2027-01-01"), 4)
        XCTAssertEqual(DailyStreak.next(streak: 3, lastDay: "2027-02-28", today: "2027-03-01"), 4)
        // Пропуск одного дня — шаг назад, многих — не ниже 1
        XCTAssertEqual(DailyStreak.next(streak: 5, lastDay: "2026-12-08", today: "2026-12-10"), 4)
        XCTAssertEqual(DailyStreak.next(streak: 5, lastDay: "2026-11-01", today: "2026-12-10"), 1)
        XCTAssertEqual(DailyStreak.bonus(streak: 1), 0)
        XCTAssertEqual(DailyStreak.bonus(streak: 3), 0.2, accuracy: 1e-9)
        XCTAssertEqual(DailyStreak.bonus(streak: 40), 0.5)
    }

    // MARK: Недельные задания

    func testWeekKeyCrossesYear() {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        }
        XCTAssertEqual(WeeklyTasks.weekKey(date(2026, 12, 31), calendar: calendar),
                       WeeklyTasks.weekKey(date(2027, 1, 1), calendar: calendar))
        XCTAssertNotEqual(WeeklyTasks.weekKey(date(2026, 12, 20), calendar: calendar),
                          WeeklyTasks.weekKey(date(2026, 12, 31), calendar: calendar))
    }

    func testFourDistinctTasksPerWeek() {
        let tasks = WeeklyTasks.tasks(week: "2026-W50")
        XCTAssertEqual(tasks.count, 4)
        XCTAssertEqual(Set(tasks.map(\.kind)).count, 4)
        XCTAssertEqual(tasks, WeeklyTasks.tasks(week: "2026-W50"))
    }

    func testWeeklyClaimOnlyWhenDoneAndOnce() {
        let week = "2026-W50"
        let task = WeeklyTasks.tasks(week: week)[0]
        var data = ProgressionData()
        XCTAssertEqual(WeeklyTasks.claim(task, data: &data, week: week), 0)
        WeeklyTasks.record(task.kind, amount: task.goal, state: &data.weekly, week: week)
        XCTAssertEqual(WeeklyTasks.claim(task, data: &data, week: week), task.reward)
        XCTAssertEqual(data.coins, task.reward)
        XCTAssertEqual(WeeklyTasks.claim(task, data: &data, week: week), 0)
        XCTAssertEqual(data.coins, task.reward)
    }

    func testWeeklyResetsOnNewWeekAndReachWaveIsMax() {
        var state = WeeklyState()
        WeeklyTasks.record(.reachWave, amount: 12, state: &state, week: "2026-W50")
        WeeklyTasks.record(.reachWave, amount: 7, state: &state, week: "2026-W50")
        XCTAssertEqual(state.progress["reachWave"], 12)
        WeeklyTasks.record(.killEnemies, amount: 5, state: &state, week: "2026-W51")
        XCTAssertNil(state.progress["reachWave"])
        XCTAssertEqual(state.progress["killZombies"], 5)
    }

    // MARK: Коллекция

    func testSetRewardOnce() {
        var data = ProgressionData()
        let pieces = Collection.pieces(of: EquipmentSets.all[0].id)
        XCTAssertEqual(pieces.count, 4)
        for id in pieces.dropLast() { XCTAssertEqual(Collection.find(id, data: &data), 0) }
        XCTAssertEqual(Collection.find(pieces.last!, data: &data), Collection.setReward)
        XCTAssertEqual(data.coins, Collection.setReward)
        // Повторная находка — ничего
        XCTAssertEqual(Collection.find(pieces.last!, data: &data), 0)
        XCTAssertEqual(data.coins, Collection.setReward)
    }

    // MARK: Престиж и мастерство

    /// Проценты в подписи и в окне подтверждения — те же, что действуют в бою
    func testPrestigeTextsUseRules() {
        let language = Localization.choice
        defer { Localization.choice = language }
        Localization.choice = .en
        let rules = GameRules.current.prestige
        for level in [1, 3, rules.maxLevel] {
            let bonus = Prestige.bonus(level)
            XCTAssertEqual(Double(bonus.damage), rules.damagePerLevel * Double(level) * 100, accuracy: 0.5)
            XCTAssertEqual(Double(bonus.coins), rules.coinsPerLevel * Double(level) * 100, accuracy: 0.5)
            XCTAssertTrue(Prestige.offer(level).contains("+\(bonus.damage)% damage, +\(bonus.coins)% coins"))
        }
        XCTAssertTrue(Prestige.about.contains("wave \(rules.requiredWave) ") && Prestige.about.contains("+\(Prestige.bonus(1).damage)% damage"))
    }

    func testPrestigeNeedsWave100AndResetsWaves() {
        var data = ProgressionData()
        data.maxWaveReached = 99
        XCTAssertFalse(Prestige.apply(&data))
        data.maxWaveReached = 100
        data.coins = 777
        XCTAssertTrue(Prestige.apply(&data))
        XCTAssertEqual(data.prestige, 1)
        XCTAssertEqual(data.maxWaveReached, 1)
        XCTAssertEqual(data.coins, 777)
        XCTAssertEqual(Prestige.damageMultiplier(3), 1.15, accuracy: 1e-9)
        data.prestige = Prestige.maxLevel
        data.maxWaveReached = 200
        XCTAssertFalse(Prestige.apply(&data))
    }

    func testMasteryLevels() {
        XCTAssertEqual(WeaponMastery.level(kills: 49), 0)
        XCTAssertEqual(WeaponMastery.level(kills: 50), 1)
        XCTAssertEqual(WeaponMastery.level(kills: 1_000_000), WeaponMastery.maxLevel)
        XCTAssertEqual(WeaponMastery.damageBonus(level: 10), 0.2, accuracy: 1e-9)
        XCTAssertEqual(ClassMastery.level(kills: 600), 3)
    }

    // MARK: Усиления забега

    func testUniquePerksNotOfferedTwice() {
        let bloodlust = RunPerk.with("лечение за убийства") { $0.def.effect.bloodlust }
        let dashMine = RunPerk.with("мина от рывка") { $0.def.effect.dashMine }
        let stacking = RunPerk.with("складывается до трёх раз") { $0.maxStacks == 3 }
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let offer = RunPerk.offer(taken: [bloodlust, dashMine], using: &rng)
            XCTAssertEqual(offer.count, 3)
            XCTAssertEqual(Set(offer).count, 3)
            XCTAssertFalse(offer.contains(bloodlust) || offer.contains(dashMine))
        }
        // Складывающиеся — не больше предела
        let full = Array(repeating: stacking, count: stacking.maxStacks)
        for _ in 0..<100 { XCTAssertFalse(RunPerk.offer(taken: full, using: &rng).contains(stacking)) }
    }

    // MARK: Сохранение

    func testNewFieldsSurviveSave() throws {
        var data = ProgressionData()
        data.dailyStreak = 4
        data.weaponKills = ["lmg": 321]
        data.classKills = ["soldier": 77]
        data.foundItems = ["helmet_01"]
        data.claimedSets = [EquipmentSets.all[0].id.rawValue]
        data.prestige = 2
        data.weekly = WeeklyState(week: "2026-W50", progress: ["runs": 3], claimed: ["runs"])
        let d = try JSONDecoder().decode(ProgressionData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(d.dailyStreak, 4)
        XCTAssertEqual(d.weaponKills, ["lmg": 321])
        XCTAssertEqual(d.classKills, ["soldier": 77])
        XCTAssertEqual(d.foundItems, ["helmet_01"])
        XCTAssertEqual(d.claimedSets, [EquipmentSets.all[0].id.rawValue])
        XCTAssertEqual(d.prestige, 2)
        XCTAssertEqual(d.weekly, data.weekly)
    }
}
