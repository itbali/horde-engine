import SpriteKit
import XCTest
@testable import HordeEngine

/// Механика `brood_kite` (матка, которая не подпускает) и дальность укуса `reach` — на любом пакете
final class BroodKiteTests: XCTestCase {

    private func makeBoss(wave: Int = 20, hero: PlayerEntity) throws -> BossEntity {
        let minion = try XCTUnwrap(EnemyType.allCases.first).rawValue
        let art = try XCTUnwrap(BossType.allCases.first).art
        let json = """
        {"id": "kite", "sprite": "\(art)", "mechanic": "brood_kite", "name": "KITE", "hp": 500, "speed": 130, "height": 120,
         "damage": 20, "summons": {"enemy": "\(minion)", "count": 2, "interval": 3}, "keepDistance": {"stop": 320, "retreat": 240}}
        """
        let def = try JSONDecoder().decode(BossDef.self, from: Data(json.utf8))
        try def.resolve { GameContent.current.enemy($0) }
        return BossEntity(type: BossType(def: def), wave: wave, target: hero)
    }

    private func hero(at point: CGPoint) -> PlayerEntity {
        let hero = PlayerEntity(playerClass: nil)
        hero.position = point
        return hero
    }

    /// Издалека: рожает по своему интервалу и стреляет очередями по три, раненая — по пять
    func testBroodsAndShootsVolleys() throws {
        let hero = hero(at: CGPoint(x: 300, y: 0))
        let boss = try makeBoss(hero: hero)
        var shots = 0, summoned = 0
        boss.onShoot = { _, damage, _ in shots += 1; XCTAssertGreaterThan(damage, 0) }
        boss.onSummon = { _, count in summoned += count }
        for _ in 0..<120 { boss.updateComponents(deltaTime: 1.0 / 30) }
        XCTAssertEqual(shots, 3)
        XCTAssertGreaterThan(summoned, 0)
        boss.takeDamage(boss.maxHP / 2 + 1)
        boss.specialTimer = 0
        shots = 0
        for _ in 0..<90 { boss.updateComponents(deltaTime: 1.0 / 30) }
        XCTAssertEqual(shots, 5, "раненая — очередь длиннее")
    }

    /// Герой рядом: отскок от него, потом откат — второй раз сразу не отскочит; скорость ниже геройской
    func testDodgesAwayThenCanBeCaught() throws {
        let hero = hero(at: CGPoint(x: 120, y: 0))
        let boss = try makeBoss(hero: hero)
        boss.specialTimer = 100
        boss.summonTimer = 100
        boss.blinkCooldown = 0
        boss.updateComponents(deltaTime: 1.0 / 30)
        boss.updateComponents(deltaTime: 1.0 / 30)
        let dash = try XCTUnwrap(boss.physicsBody).velocity
        XCTAssertLessThan(dash.dx, 0, "от героя")
        XCTAssertGreaterThan(hypot(dash.dx, dash.dy), 500)
        for _ in 0..<30 { boss.updateComponents(deltaTime: 1.0 / 30) }
        let after = try XCTUnwrap(boss.physicsBody).velocity
        XCTAssertLessThan(hypot(after.dx, after.dy), GameConfig.playerMoveSpeed, "догнать можно")
        XCTAssertGreaterThan(boss.blinkCooldown, 3)
    }

    /// `reach` в пакете заменяет 0,55 роста
    func testReachOverridesHeight() throws {
        func range(_ extra: String) throws -> CGFloat {
            let json = #"{"id": "a", "name": "A", "hp": 1, "speed": 1, "height": 40, "damage": 1, "weight": 1\#(extra)}"#
            return try JSONDecoder().decode(EnemyDef.self, from: Data(json.utf8)).stats.attackRange
        }
        XCTAssertEqual(try range(""), 40 * EnemyType.worldScale * 0.55, accuracy: 0.01)
        XCTAssertEqual(try range(#", "reach": 41"#), 41)
    }
}
