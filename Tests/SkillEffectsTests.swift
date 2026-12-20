import SpriteKit
import XCTest
@testable import HordeEngine

/// Изменения классового навыка от специализаций (`SkillMod`) — исполняются, а не только складываются:
/// мина, облако, стена, удар оземь, уязвимость врагов и стойкость героя
final class SkillEffectsTests: XCTestCase {
    private final class Dummy: DamageableTarget {
        let targetPosition: CGPoint
        var hits: [Int] = []
        var statuses: [StatusKind] = []
        var exposed: CGFloat = 0
        init(_ point: CGPoint) { targetPosition = point }
        var bodyRadius: CGFloat { 12 }
        var isDeadTarget: Bool { false }
        func receiveDamage(_ amount: Int, isCrit: Bool) { hits.append(amount) }
        func receiveStatus(_ kind: StatusKind, duration: TimeInterval) { statuses.append(kind) }
        func expose(_ amount: CGFloat, for duration: TimeInterval) { exposed = max(exposed, amount) }
    }

    private let k = EnemyType.worldScale
    private func player() -> PlayerEntity { PlayerEntity(playerClass: nil, weapon: .starting) }

    /// Механик + Минёр + Разгонщик сразу: мина взводится снова, морозит, взрыв даёт ещё три малых
    func testMineRearmFreezeCluster() {
        let parent = SKNode()
        let mine = MineEffect(damage: 1, radius: 1, rearm: 1, freeze: 2, cluster: 3)
        parent.addChild(mine)
        let radius = 180 * k
        let center = Dummy(.zero)
        let ring = (0..<36).map { i -> Dummy in
            let a = CGFloat(i) / 36 * 2 * .pi
            return Dummy(CGPoint(x: cos(a) * radius * 0.7, y: sin(a) * radius * 0.7))
        }
        let hero = player()
        hero.position = CGPoint(x: 5000, y: 0)
        var alive = true
        var ticks = 0
        func run(_ seconds: Double) {
            for _ in 0..<Int(seconds / 0.02) where alive {
                alive = mine.tick(deltaTime: 0.02, targets: [center] + ring, player: hero, fireProjectile: { _, _, _ in })
                ticks += 1
            }
        }
        run(0.02)
        XCTAssertEqual(center.hits, [150], "первый взрыв")
        XCTAssertTrue(center.statuses.contains(.frozen), "Минёр морозит")
        run(1.0)
        let clusterHits = ring.flatMap(\.hits).filter { $0 == 60 }
        XCTAssertGreaterThanOrEqual(clusterHits.count, 3, "три малых взрыва по 40%")
        XCTAssertTrue(alive, "мина взводится снова")
        run(1.0)
        XCTAssertEqual(center.hits.filter { $0 == 150 }.count, 2, "второй взрыв после перезавода")
        run(1.5)
        XCTAssertFalse(alive, "перезаводов больше нет — мина отработала")
    }

    /// Облако со всеми изменениями: идёт за героем, лечит, ярость и стойкость внутри, враги — яд, замедление,
    /// уязвимость
    func testCloudMods() {
        var mod = SkillMod()
        mod.cloudSlow = true
        mod.cloudHeal = 0.02
        mod.cloudFollow = true
        mod.cloudExpose = 0.3
        mod.cloudFrenzy = true
        mod.cloudGuard = true
        let cloud = PoisonCloudEffect(radius: 1, duration: 15, mod: mod)
        let hero = player()
        hero.position = CGPoint(x: 120, y: 0)
        hero.takeDamage(60)
        let hurt = hero.hp
        let enemy = Dummy(CGPoint(x: 60, y: 0))
        for _ in 0..<50 { _ = cloud.tick(deltaTime: 0.02, targets: [enemy], player: hero, fireProjectile: { _, _, _ in }) }
        XCTAssertGreaterThan(cloud.position.x, 100, "облако подтянулось к герою")
        XCTAssertGreaterThanOrEqual(hero.hp - hurt, 2, "лечение ~2% в секунду")
        XCTAssertGreaterThan(hero.adrenalineRemaining, 0)
        XCTAssertGreaterThan(hero.guardRemaining, 0)
        XCTAssertTrue(enemy.statuses.contains(.poison))
        XCTAssertTrue(enemy.statuses.contains(.slow))
        XCTAssertEqual(enemy.exposed, 0.3, accuracy: 0.001)
    }

    /// Стена со всеми изменениями: чинится, шипы ранят соседей, лечит героя рядом, стреляет
    func testWallMods() {
        var mod = SkillMod()
        mod.wallRepair = 0.02
        mod.wallSpikes = true
        mod.wallHeal = true
        mod.wallTurret = true
        let wall = BarricadeEffect(wave: 10, classMult: PlayerClass.builder.def.barricadeMult, mod: mod)
        wall.receiveHit(wall.maxHP / 2)
        let damaged = wall.hp
        let hero = player()
        hero.position = CGPoint(x: 0, y: 60)
        hero.takeDamage(40)
        let hurt = hero.hp
        let enemy = Dummy(CGPoint(x: 0, y: 0))
        var shots = 0
        for _ in 0..<50 {
            _ = wall.tick(deltaTime: 0.02, targets: [enemy], player: hero, fireProjectile: { _, _, _ in shots += 1 })
        }
        XCTAssertGreaterThan(wall.hp, damaged, "починка")
        XCTAssertGreaterThanOrEqual(enemy.hits.count, 2, "шипы раз в 0,5 с")
        XCTAssertGreaterThanOrEqual(hero.hp - hurt, 2, "лечение рядом ~3 HP/с")
        XCTAssertGreaterThanOrEqual(shots, 2, "стена стреляет")
    }

    /// Удар оземь: урон, оглушение, уязвимость (`slamExpose`); добивание (`slamExecute`) — обычного врага ниже 25%
    func testSlamExposeAndExecute() {
        let hero = player()
        let dummy = Dummy(CGPoint(x: 50, y: 0))
        let weak = EnemyEntity(type: .basic, wave: 30, target: hero)
        weak.position = CGPoint(x: -50, y: 0)
        weak.receiveDamage(weak.maxHP - max(1, weak.maxHP / 5), isCrit: false)
        XCTAssertFalse(weak.isDead)
        var mod = SkillMod()
        mod.slamExpose = 0.4
        mod.slamExecute = 0.25
        GameScene.slam([dummy, weak], at: .zero, radius: 200, damage: 2, stun: 2, mod: mod)
        XCTAssertEqual(dummy.hits, [2])
        XCTAssertTrue(dummy.statuses.contains(.stun))
        XCTAssertEqual(dummy.exposed, 0.4, accuracy: 0.001)
        XCTAssertTrue(weak.isDead, "добит")
    }

    /// Уязвимость: урон по врагу и боссу больше; стойкость: урон по герою вдвое меньше
    func testExposureAndGuard() {
        let hero = player()
        let enemy = EnemyEntity(type: .dying("spawn"), wave: 30, target: hero)
        let before = enemy.hp
        enemy.expose(0.4, for: 5)
        enemy.receiveDamage(10, isCrit: false)
        XCTAssertEqual(before - enemy.hp, 14)
        let boss = BossEntity(type: .mechanic(.cleaver), wave: 25, target: hero)
        let bossBefore = boss.hp
        boss.expose(0.3, for: 5)
        boss.receiveDamage(10, isCrit: false)
        XCTAssertEqual(bossBefore - boss.hp, 13)

        let plain = player(), guarded = player()
        guarded.guardRemaining = 2
        plain.takeDamage(20)
        guarded.takeDamage(20)
        XCTAssertEqual(guarded.maxHP - guarded.hp, (plain.maxHP - plain.hp) / 2)
    }
}
