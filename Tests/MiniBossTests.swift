import SpriteKit
import XCTest
@testable import HordeEngine

/// Мини-боссы (18.12.2026): посередине десятки, после трети волны; волна ждёт их смерти
final class MiniBossTests: XCTestCase {
    func testMiniBossWaves() {
        XCTAssertTrue(WaveSystem(startWave: 5).isMiniBossWave)
        XCTAssertTrue(WaveSystem(startWave: 15).isMiniBossWave)
        XCTAssertTrue(WaveSystem(startWave: 105).isMiniBossWave)
        XCTAssertFalse(WaveSystem(startWave: 10).isMiniBossWave)
        XCTAssertFalse(WaveSystem(startWave: 4).isMiniBossWave)
        // Задание дня: ни боссов, ни мини-боссов, а в волне босса дня — только он
        let daily = WaveSystem(startWave: 25)
        daily.bossWaves = false
        XCTAssertFalse(daily.isMiniBossWave)
        let forced = WaveSystem(startWave: 25)
        forced.forceBoss(BossType.rotation[0], warmup: 5)
        XCTAssertFalse(forced.isMiniBossWave)
    }

    func testRotation() {
        // По кругу `miniRotation`: волны 5, 15, 25… берут мини-боссов по порядку
        let minis = BossType.miniRotation
        XCTAssertEqual(minis.count, 4)
        for wave in [5, 15, 25, 35, 45, 55, 115] {
            XCTAssertEqual(BossType.miniForWave(wave), minis[(wave - 5) / 10 % minis.count], "волна \(wave)")
        }
        XCTAssertTrue(BossType.miniRotation.allSatisfy(\.isMini))
        XCTAssertFalse(BossType.rotation.contains(where: \.isMini), "мини-боссы не выходят большими боссами")
    }

    /// Выходит один раз, когда выпущена треть волны; волна не закрывается, пока он жив
    func testReleasedAfterThirdOfWaveAndHoldsTheWave() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let waves = WaveSystem(startWave: 5)
        var released: [BossType] = []
        var completed = false
        waves.onSpawnMiniBoss = { released.append($0) }
        waves.onWaveCompleted = { _, _ in completed = true }
        let view = CGRect(x: -400, y: -200, width: 800, height: 400)
        var alive = 0
        for _ in 0..<2000 {
            alive += waves.update(deltaTime: 0.1, aliveEnemies: 0, bossAlive: false, visibleRect: view, target: player).count
            if !released.isEmpty { break }
        }
        XCTAssertEqual(released, [BossType.miniForWave(5)])
        XCTAssertGreaterThanOrEqual(Double(waves.spawned), Double(waves.total) * WaveSystem.miniBossAt)
        XCTAssertLessThan(waves.spawned, waves.total)
        // Вся волна выпущена и перебита, мини-босс ещё жив (сцена считает его среди живых)
        for _ in 0..<2000 where waves.spawned < waves.total {
            _ = waves.update(deltaTime: 0.1, aliveEnemies: 1, bossAlive: false, visibleRect: view, target: player)
        }
        _ = waves.update(deltaTime: 0.1, aliveEnemies: 1, bossAlive: false, visibleRect: view, target: player)
        XCTAssertFalse(completed)
        _ = waves.update(deltaTime: 0.1, aliveEnemies: 0, bossAlive: false, visibleRect: view, target: player)
        XCTAssertTrue(completed)
        XCTAssertEqual(released.count, 1, "один мини-босс на волну")
        _ = alive
    }

    /// Враг «только по призыву» — только из стаи мини-босса: в пул волны не попадает ни на какой волне,
    /// а в бестиарии знаком с волны того, кто его зовёт
    func testSummonOnlyEnemy() {
        let pup = EnemyType.summonOnly
        XCTAssertTrue(pup.isSummonOnly)
        XCTAssertFalse(EnemyType.allCases.filter { $0.unlockWave <= 10_000 }.contains(pup))
        let caller = PackPick.first("мини-босс, зовущий \(pup)", in: BossType.miniRotation) { $0.stats.summons?.type == pup }
        XCTAssertEqual(Bestiary.Entry.enemy(pup).firstWave, Bestiary.Entry.boss(caller).firstWave)
        for (index, mini) in BossType.miniRotation.enumerated() {
            XCTAssertEqual(Bestiary.Entry.boss(mini).firstWave, 5 + 10 * index, mini.rawValue)
        }
    }

    /// У мини-боссов и врага «только по призыву» есть всё для боя: спрайт, ходьба, удар; у мини-боссов — смерть
    func testArtIsInPlace() {
        for type in BossType.miniRotation {
            XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", "boss_\(type.rawValue)"))
            let frames = EnemyAnimatorComponent.frameSet(boss: "\(type.rawValue)")
            XCTAssertEqual(frames?.frames("walk").count, 8)
            XCTAssertEqual(frames?.frames("attack").count, 4)
            XCTAssertEqual(EnemyAnimatorComponent.frameSet(boss: "\(type.rawValue)_death")?.frames("death").count,
                           BossDeathScript.script(for: type).timings.count)
        }
        let pup = EnemyType.summonOnly
        XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", pup.art))
        XCTAssertEqual(EnemyAnimatorComponent.frameSet(enemy: pup.art)?.frames("walk").count, 8)
    }

    /// Полоса здоровья над мини-боссом убывает с уроном; у большого босса её нет
    func testHealthBar() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let mini = BossEntity(type: BossType.miniRotation[0], wave: 5, target: player)
        XCTAssertNotNil(mini.childNode(withName: "miniBar"))
        mini.takeDamage(mini.maxHP / 2)
        let fill = mini.childNode(withName: "miniBar")?.children.compactMap { $0 as? SKSpriteNode }.first { $0.anchorPoint.x == 0 }
        XCTAssertEqual(fill?.xScale ?? 1, CGFloat(mini.hp) / CGFloat(mini.maxHP), accuracy: 0.01)
        XCTAssertNil(BossEntity(type: BossType.rotation[0], wave: 10, target: player).childNode(withName: "miniBar"))
    }
}
