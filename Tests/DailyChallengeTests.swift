import XCTest
@testable import HordeEngine

/// Деньги: награда испытания дня — только за цель и только раз в день
final class DailyChallengeTests: XCTestCase {

    func testSameDaySameChallenge() {
        XCTAssertEqual(DailyChallenge.forDay("2026-12-10", maxWave: 99), DailyChallenge.forDay("2026-12-10", maxWave: 99))
    }

    func testDaysDiffer() {
        let week = (1...7).map { DailyChallenge.forDay(String(format: "2026-12-%02d", $0), maxWave: 99) }
        XCTAssertGreaterThan(Set(week.map { "\($0.weapon)\($0.rule)\($0.startWave)" }).count, 3)
    }

    func testStartWaveWithinProgress() {
        for day in 1...28 {
            for maxWave in [1, 3, 10, 20, 47, 200] {
                let c = DailyChallenge.forDay(String(format: "2027-02-%02d", day), maxWave: maxWave)
                XCTAssertGreaterThanOrEqual(c.startWave, 1)
                XCTAssertLessThanOrEqual(c.startWave, maxWave)
                XCTAssertGreaterThan(c.goal.target, 0)
            }
        }
    }

    /// За два месяца выпадают все четыре вида задач; на время — только «убей N»
    func testAllGoalKindsAppear() {
        var kinds = Set<String>()
        for month in [1, 2] {
            for day in 1...28 {
                let goal = DailyChallenge.forDay(String(format: "2027-%02d-%02d", month, day), maxWave: 60).goal
                switch goal {
                case .survive: kinds.insert("survive"); XCTAssertNil(goal.timeLimit)
                case .kill: kinds.insert("kill"); XCTAssertEqual(goal.timeLimit, TimeInterval(DailyChallenge.killSeconds))
                case .elites: kinds.insert("elites"); XCTAssertNil(goal.timeLimit)
                case .boss: kinds.insert("boss"); XCTAssertNil(goal.timeLimit)
                }
            }
        }
        XCTAssertEqual(kinds, ["survive", "kill", "elites", "boss"])
    }

    /// «Убей N за 100 с» — не больше половины того, что успеет выйти, растёт с волной, но не выше
    /// того, что успевает самый медленный ствол дня (снайперка ~138 за 100 с на 25-й волне)
    func testKillTargetIsReachable() {
        XCTAssertEqual(DailyChallenge.killTarget(wave: 5, rule: .rush, seconds: 100), 35)
        XCTAssertGreaterThan(DailyChallenge.killTarget(wave: 5, rule: .swarm, seconds: 100),
                             DailyChallenge.killTarget(wave: 5, rule: .rush, seconds: 100))
        XCTAssertEqual(DailyChallenge.killTarget(wave: 25, rule: .rush, seconds: 100), DailyChallenge.maxKillTarget)
        XCTAssertEqual(DailyChallenge.killTarget(wave: 25, rule: .swarm, seconds: 100), DailyChallenge.maxKillTarget)
        XCTAssertEqual(DailyChallenge.killTarget(wave: 1, rule: .rush, seconds: 10), 15)
    }

    /// Босс дня — из той десятки волн, где сложность задания
    func testBossOfTheDayMatchesDifficulty() {
        for day in 1...28 {
            let c = DailyChallenge.forDay(String(format: "2027-03-%02d", day), maxWave: 200)
            if case .boss(let boss) = c.goal {
                XCTAssertEqual(boss, BossType.forWave(max(10, (c.startWave + 9) / 10 * 10)))
            }
        }
    }

    /// Задание: боссовых волн нет, босс дня — после разминки
    func testDailyWavesHaveNoBossUnlessForced() {
        let waves = WaveSystem(startWave: 10)
        XCTAssertTrue(waves.isBossWave)
        waves.bossWaves = false
        XCTAssertFalse(waves.isBossWave)
        waves.forceBoss(.mechanic(.gunner), warmup: DailyChallenge.bossWarmup)
        XCTAssertTrue(waves.isBossWave)
        XCTAssertEqual(waves.total, DailyChallenge.bossWarmup)
    }

    func testRewardOncePerDay() {
        let c = DailyChallenge.forDay("2026-12-10", maxWave: 40)
        var data = ProgressionData()
        data.coins = 100
        XCTAssertEqual(DailyChallenge.claim(c, data: &data), c.reward)
        XCTAssertEqual(data.coins, 100 + c.reward)
        XCTAssertEqual(data.dailyClaimed, "2026-12-10")
        // Тот же день, ещё раз — ничего
        XCTAssertEqual(DailyChallenge.claim(c, data: &data), 0)
        XCTAssertEqual(data.coins, 100 + c.reward)
        // Новый день подряд — снова можно, с бонусом серии +10% (`DailyStreak`)
        let tomorrow = DailyChallenge.forDay("2026-12-11", maxWave: 40)
        let streakReward = Int((Double(tomorrow.reward) * 1.1).rounded(.down))
        XCTAssertEqual(DailyChallenge.claim(tomorrow, data: &data), streakReward)
        XCTAssertEqual(data.coins, 100 + c.reward + streakReward)
        XCTAssertEqual(data.dailyStreak, 2)
    }

    func testRewardGrowsWithWave() {
        let a = DailyChallenge(day: "d", weapon: .other, rule: .rush, startWave: 5, goal: .survive(waves: 3))
        let b = DailyChallenge(day: "d", weapon: .other, rule: .rush, startWave: 25, goal: .elites(count: 5))
        XCTAssertEqual(a.reward, 1250)
        XCTAssertEqual(b.reward, 2250)
    }

    func testClaimedFieldSurvivesSaveFormat() throws {
        var data = ProgressionData()
        data.dailyClaimed = "2026-12-10"
        let decoded = try JSONDecoder().decode(ProgressionData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(decoded.dailyClaimed, "2026-12-10")
        // Старое сохранение без поля читается
        let old = try JSONDecoder().decode(ProgressionData.self, from: Data("{\"coins\": 5}".utf8))
        XCTAssertEqual(old.coins, 5)
        XCTAssertNil(old.dailyClaimed)
    }
}

/// Логика рекордов: лимит истории и рекорды за всё время
final class RunHistoryTests: XCTestCase {
    private func run(wave: Int, kills: Int, coins: Int = 0, seconds: Int = 60, bosses: Int = 0) -> RunRecord {
        RunRecord(date: Date(), startWave: 1, endWave: wave, kills: kills, coins: coins, seconds: seconds,
                  bosses: bosses, playerClass: nil, weapons: [WeaponType.starting.rawValue], died: true)
    }

    func testLimitKeepsNewestFirst() {
        var s = RunHistory.Stored()
        for i in 1...(RunHistory.limit + 7) { s = RunHistory.adding(run(wave: i, kills: i), to: s) }
        XCTAssertEqual(s.runs.count, RunHistory.limit)
        XCTAssertEqual(s.runs.first?.endWave, RunHistory.limit + 7)
        XCTAssertEqual(s.runsTotal, RunHistory.limit + 7)
    }

    func testRecordsSurviveEviction() {
        var s = RunHistory.adding(run(wave: 90, kills: 999, coins: 5000, seconds: 3000, bosses: 4), to: RunHistory.Stored())
        for _ in 0..<(RunHistory.limit + 5) { s = RunHistory.adding(run(wave: 2, kills: 1), to: s) }
        XCTAssertFalse(s.runs.contains { $0.endWave == 90 })
        XCTAssertEqual(s.bestWave, 90)
        XCTAssertEqual(s.mostKills, 999)
        XCTAssertEqual(s.mostCoins, 5000)
        XCTAssertEqual(s.longestSeconds, 3000)
        XCTAssertEqual(s.bosses, 4)
    }

    /// Волну задания дня выбирает игра — она не рекорд
    func testDailyRunNotBestWave() {
        var daily = run(wave: 80, kills: 5)
        daily.daily = true
        let s = RunHistory.adding(daily, to: RunHistory.adding(run(wave: 12, kills: 5), to: RunHistory.Stored()))
        XCTAssertEqual(s.bestWave, 12)
    }

    func testDailyWinsCounted() {
        var s = RunHistory.adding(run(wave: 10, kills: 5), to: RunHistory.Stored(), dailyWin: true)
        s = RunHistory.adding(run(wave: 10, kills: 5), to: s)
        XCTAssertEqual(s.dailyWins, 1)
    }
}
