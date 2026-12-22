import XCTest
@testable import HordeEngine

/// Массовый прогон баланса — по просьбе `scripts/balance/sweep.py` (переменные `SWEEP` и `SWEEP_OUT`); в обычном наборе
/// тестов идёт только короткая проверка самого прогона
final class BalanceSweepTests: XCTestCase {
    func testSweep() throws {
        let env = ProcessInfo.processInfo.environment
        guard let json = env["SWEEP"], let out = env["SWEEP_OUT"] else { throw XCTSkip("запускает scripts/balance/sweep.py") }
        let config = try JSONDecoder().decode(BalanceSweep.Config.self, from: Data(json.utf8))
        FileManager.default.createFile(atPath: out, contents: nil)
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: out))
        BalanceSweep.run(config) { result in
            // По строке на забег сразу: прерванный прогон не теряет сделанное
            if let line = try? JSONEncoder().encode(result) { file.write(line + Data("\n".utf8)) }
        }
        try file.close()
    }

    func testShortSweepKeepsSave() throws {
        let coins = ProgressionStore.data.coins
        var config = BalanceSweep.Config()
        config.groups = ["weapons"]
        config.runs = 1
        config.seconds = 6
        config.waves = [1]
        config.only = [WeaponType.starting.rawValue]
        var results: [BalanceSweep.Result] = []
        BalanceSweep.run(config) { results.append($0) }
        let one = try XCTUnwrap(results.first)
        XCTAssertEqual(results.count, 1)
        XCTAssertGreaterThanOrEqual(one.seconds, 6)
        XCTAssertGreaterThan(one.dealt, 0, "герой стреляет")
        XCTAssertEqual(ProgressionStore.data.coins, coins)
        XCTAssertFalse(BalanceSweep.isRunning)
        XCTAssertNil(Bench.pilot)
    }

    /// Забеги недели: эта и одиннадцать следующих — разные; можно назвать свои
    func testWeeklyCases() throws {
        var config = BalanceSweep.Config()
        config.groups = ["weekly"]
        config.runs = 2
        guard GameRules.current.weeklyRun != nil else {
            XCTAssertTrue(BalanceSweep.cases(config).isEmpty)
            return
        }
        let ids = BalanceSweep.cases(config).map(\.id)
        XCTAssertEqual(ids.count, 24)
        XCTAssertEqual(Set(ids).count, 12)
        XCTAssertEqual(ids.first, WeeklyRun.weekKey())
        config.only = ["2026-W52"]
        XCTAssertEqual(BalanceSweep.cases(config).map(\.id), ["2026-W52", "2026-W52"])
    }

    func testShardsCoverEveryCaseOnce() {
        var config = BalanceSweep.Config()
        config.runs = 2
        let all = BalanceSweep.cases(config)
        config.shards = 3
        let parts = (0..<3).flatMap { i -> [BalanceSweep.Case] in config.shard = i; return BalanceSweep.cases(config) }
        XCTAssertEqual(parts.count, all.count)
        XCTAssertTrue(all.allSatisfy(parts.contains))
        XCTAssertTrue(all.contains { $0.group == "perks" && $0.id == "control" }, "усиления сравниваются с забегом без них")
    }
}
