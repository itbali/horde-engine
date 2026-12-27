import SpriteKit
import XCTest
@testable import HordeEngine

/// Смерть врага посреди прохода по минам, стенам, облакам и снарядам: облако, наледь и осколки, которые он оставляет,
/// попадают в тот же список, что сейчас перебирают. Раньше это был вылет (`_swift_reportExclusivityConflict`).
/// Враги — все виды пакета, под которым запущены тесты
final class EffectPassTests: XCTestCase {
    private var view: SKView!
    private var scene: GameScene!
    private var time: TimeInterval = 1

    override func setUp() {
        super.setUp()
        ProgressionStore.data.tutorialComplete = true
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        scene.waves.debugHold = true
        scene.godMode = true
        scene.player.stats.critChance = 0
        // Герой сам не стреляет — даже по ящику, который мир поставил рядом
        scene.player.weapon.targetProvider = { [] }
        scene.player.weapon.fallbackTargetProvider = { [] }
        frame()
    }

    override func tearDown() {
        BarricadeEffect.active.forEach { $0.crumble() }
        view.presentScene(nil)
        scene = nil
        view = nil
        super.tearDown()
    }

    /// Кадр мира. Окна и заморозка удара его не останавливают: тест про списки, а не про них
    private func frame() {
        time += 1.0 / 30
        scene.update(time)
    }

    private func clear() {
        BarricadeEffect.active.forEach { $0.crumble() }
        for node in scene.enemies + scene.projectiles + scene.drops as [SKNode] { node.removeFromParent() }
        for effect in scene.worldEffects { effect.removeFromParent() }
        (scene.enemies, scene.projectiles, scene.drops, scene.worldEffects) = ([], [], [], [])
        (scene.iceSlicks, scene.poisonPuddles) = ([], [])
    }

    /// Враг на последнем издыхании; герой далеко
    private let spot = CGPoint(x: 0, y: 0)
    private func dying(_ type: EnemyType, at point: CGPoint? = nil) -> EnemyEntity {
        scene.player.position = CGPoint(x: 1600, y: 0)
        let enemy = EnemyEntity(type: type, wave: 1, target: scene.player)
        enemy.position = point ?? spot
        scene.register(enemy)
        enemy.takeDamage(enemy.hp - 1, fromDoT: true)
        XCTAssertEqual(enemy.hp, 1)
        return enemy
    }

    private func place(_ effect: WorldEffect) {
        effect.position = spot
        scene.worldNode.addChild(effect)
        scene.worldEffects.append(effect)
    }

    private func shot(aoe: CGFloat = 0, pierce: Int = 0, chain: Int = 0) -> ShotSpec {
        ShotSpec(damage: 5000, speed: 900, range: 600, pierce: pierce, aoeRadius: aoe, color: .white, isCrit: false,
                 status: nil, bonusFrozenChance: 0, chain: chain)
    }

    /// Всё, что вид обязан оставить после смерти, лежит в мире
    private func checkRemains(of enemy: EnemyEntity, _ note: String) {
        for effect in enemy.type.def.onDeath {
            switch effect {
            case .toxicCloud:
                XCTAssertTrue(scene.worldEffects.contains { $0 is ToxicCloudHazard && $0.parent != nil }, "\(note): нет облака")
            case .iceSlick:
                XCTAssertTrue(scene.worldEffects.contains { $0 is IceSlickHazard && $0.parent != nil }, "\(note): нет наледи")
            case .split:
                XCTAssertTrue(scene.enemies.contains { $0.type == enemy.type && $0.generation == 1 }, "\(note): не поделился")
            case .spawn(let kind, _, _):
                XCTAssertTrue(scene.enemies.contains { $0.type.rawValue == kind }, "\(note): никто не вылупился")
            case .blast: break
            }
        }
    }

    /// Каждый вид врага гибнет от того, что ставит `make`, и оставляет своё
    private func killEveryKind(_ name: String, frames: Int = 30, _ make: () -> Void) {
        for type in EnemyType.allCases {
            clear()
            let enemy = dying(type)
            make()
            for _ in 0..<frames where !enemy.isDead { frame() }
            XCTAssertTrue(enemy.isDead, "\(name) × \(type.rawValue): жив")
            checkRemains(of: enemy, "\(name) × \(type.rawValue)")
            frame()
        }
    }

    // MARK: Каждый вид врага × всё, что его убивает

    func testMineKillsEveryKind() {
        killEveryKind("мина") { place(MineEffect()) }
    }

    /// Малые взрывы «Разгонщика» идут отдельной веткой, уже после главного
    func testMineClusterKillsEveryKind() {
        for type in EnemyType.allCases {
            clear()
            scene.player.position = CGPoint(x: 1600, y: 0)
            let bait = dying(type)
            place(MineEffect(cluster: 3))
            for _ in 0..<5 where !bait.isDead { frame() }
            XCTAssertTrue(bait.isDead)
            let ring = (0..<12).map { i -> EnemyEntity in
                let angle = CGFloat(i) / 12 * 2 * .pi, r = 126 * EnemyType.worldScale
                return dying(type, at: CGPoint(x: cos(angle) * r, y: sin(angle) * r))
            }
            for _ in 0..<30 { frame() }
            let dead = ring.filter(\.isDead)
            XCTAssertFalse(dead.isEmpty, "\(type.rawValue): малые взрывы никого не задели")
            if let first = dead.first { checkRemains(of: first, "малый взрыв × \(type.rawValue)") }
        }
    }

    func testWallSpikesKillEveryKind() {
        var mod = SkillMod()
        mod.wallSpikes = true
        killEveryKind("шипы стены") { place(BarricadeEffect(wave: 1, mod: mod)) }
    }

    func testTurretsKillEveryKind() {
        killEveryKind("турель") { place(TurretEffect()) }
        var mod = SkillMod()
        mod.wallTurret = true
        killEveryKind("стена стреляет") { place(BarricadeEffect(wave: 1, mod: mod)) }
    }

    func testPoisonCloudKillsEveryKind() {
        killEveryKind("облако", frames: 120) { place(PoisonCloudEffect()) }
    }

    func testShotsKillEveryKind() {
        for (name, spec) in [("пуля", shot()), ("граната", shot(aoe: 80)), ("насквозь", shot(pierce: 3)), ("молния", shot(chain: 3))] {
            killEveryKind(name) { scene.launchProjectile(from: CGPoint(x: spot.x - 40, y: spot.y), angle: 0, spec: spec) }
        }
    }

    // MARK: Сам проход

    private final class Probe: SKNode, WorldEffect {
        var ticks = 0
        var onTick: () -> Bool = { true }
        func tick(deltaTime dt: TimeInterval, targets: [DamageableTarget], player: PlayerEntity,
                  fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
            ticks += 1
            return onTick()
        }
    }

    /// Добавленное по ходу ждёт следующего кадра, убранное по ходу не обновляется и не возвращается, отработавшее уходит
    func testListChangesDuringThePass() {
        clear()
        let first = Probe(), removed = Probe(), finished = Probe(), last = Probe(), added = Probe()
        [first, removed, finished, last].forEach(place)
        first.onTick = { [unowned self] in
            if first.ticks == 1 {
                scene.worldEffects.removeAll { $0 === removed }
                place(added)
            }
            return true
        }
        finished.onTick = { false }
        frame()
        XCTAssertEqual([first, removed, finished, last, added].map(\.ticks), [1, 0, 1, 1, 0])
        XCTAssertEqual(scene.worldEffects.map { ObjectIdentifier($0) }, [first, last, added].map { ObjectIdentifier($0) })
        frame()
        XCTAssertEqual([first, removed, finished, last, added].map(\.ticks), [2, 0, 1, 2, 1])
    }

    /// Убирает себя сам и тут же отвечает «отработал» — ничего чужого вместе с ним не уходит
    func testEffectThatRemovesItself() {
        clear()
        let selfish = Probe(), other = Probe()
        [selfish, other].forEach(place)
        selfish.onTick = { [unowned self] in
            scene.worldEffects.removeAll { $0 === selfish }
            return false
        }
        frame()
        XCTAssertEqual(scene.worldEffects.map { ObjectIdentifier($0) }, [ObjectIdentifier(other)])
        XCTAssertEqual(other.ticks, 1)
    }

    /// Пятая лужа ведьмы вытесняет первую, даже если появилась посреди прохода
    func testPuddleAddedDuringThePassPushesOutTheOldest() throws {
        clear()
        let probe = Probe()
        place(probe)
        for i in 0..<4 { scene.poisonPuddle(at: CGPoint(x: CGFloat(i) * 300, y: 900), tickDamage: 1) }
        let oldest = try XCTUnwrap(scene.poisonPuddles.first)
        probe.onTick = { [unowned self] in
            if probe.ticks == 1 { scene.poisonPuddle(at: CGPoint(x: 1500, y: 900), tickDamage: 1) }
            return true
        }
        frame()
        XCTAssertEqual(scene.worldEffects.filter { $0 is ToxicCloudHazard }.count, 4)
        XCTAssertFalse(scene.worldEffects.contains { $0 === oldest })
    }

    /// Снаряды, выпущенные посреди попадания, летят; ни один не числится дважды
    func testShotsLaunchedDuringAHit() {
        clear()
        let enemy = dying(EnemyType.allCases[0])
        let old = enemy.onDeath
        enemy.onDeath = { [unowned self] dead, byPlayer in
            old?(dead, byPlayer)
            for i in 0..<3 { scene.launchProjectile(from: CGPoint(x: 0, y: 700), angle: CGFloat(i), spec: shot()) }
        }
        // Один попадает, другой к этому кадру уже на излёте — оба уйдут в запас, но не раньше конца прохода
        scene.launchProjectile(from: CGPoint(x: 0, y: -700), angle: -.pi / 2,
                               spec: ShotSpec(damage: 1, speed: 900, range: 1, pierce: 0, aoeRadius: 0, color: .white,
                                              isCrit: false, status: nil, bonusFrozenChance: 0))
        scene.launchProjectile(from: CGPoint(x: spot.x - 10, y: spot.y), angle: 0, spec: shot())
        frame()
        XCTAssertTrue(enemy.isDead)
        XCTAssertEqual(scene.projectiles.count, 3)
        XCTAssertEqual(Set(scene.projectiles.map { ObjectIdentifier($0) }).count, 3)
        XCTAssertTrue(scene.projectiles.allSatisfy { $0.parent != nil })
        // С запасом: последний враг кадра замедляет время
        for _ in 0..<200 where !scene.projectiles.isEmpty { frame() }
        XCTAssertTrue(scene.projectiles.isEmpty, "долетели и ушли")
        for _ in 0..<8 { scene.launchProjectile(from: CGPoint(x: 0, y: 700), angle: 0, spec: shot()) }
        XCTAssertEqual(Set(scene.projectiles.map { ObjectIdentifier($0) }).count, 8, "в запасе нет одного снаряда дважды")
    }

    /// Плевок, появившийся от попадания по герою, не теряется
    func testEnemyShotAddedDuringAHit() {
        clear()
        scene.godMode = false
        scene.player.invulnerableRemaining = 0
        scene.player.stats.dodgeChance = 0
        let old = scene.player.onHurt
        let fresh = SKNode()
        scene.player.onHurt = { [unowned self] amount in
            old?(amount)
            scene.enemyShots.append((fresh, .zero, 5, 1, nil, 0, nil))
        }
        let spit = SKNode()
        spit.position = scene.player.position
        fresh.position = CGPoint(x: scene.player.position.x + 900, y: 0)
        scene.worldNode.addChild(spit)
        scene.worldNode.addChild(fresh)
        scene.enemyShots = [(spit, .zero, 5, 1, nil, 0, nil)]
        scene.updateEnemyShots(1.0 / 30)
        XCTAssertEqual(scene.enemyShots.map { ObjectIdentifier($0.node) }, [ObjectIdentifier(fresh)])
        XCTAssertNil(spit.parent)
    }
}
