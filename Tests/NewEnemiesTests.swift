import SpriteKit
import XCTest
@testable import HordeEngine

/// Враги с прыжком, щитом и подкопом (блоки 18.12.2026)
final class NewEnemiesTests: XCTestCase {
    private func make(_ type: EnemyType, at point: CGPoint, target: PlayerEntity) -> EnemyEntity {
        let enemy = EnemyEntity(type: type, wave: 40, target: target)
        enemy.position = point
        return enemy
    }

    func testUnlockWavesAndArt() {
        for type in [EnemyType.special(.leap), .shielded, .special(.burrow)] {
            XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", type.art), type.rawValue)
            let frames = EnemyAnimatorComponent.frameSet(enemy: type.art)
            XCTAssertEqual(frames?.frames("walk").count, 8, type.rawValue)
            XCTAssertEqual(frames?.frames("attack").count, 4, type.rawValue)
            XCTAssertEqual(EnemyAnimatorComponent.frameSet(enemy: type.art + "_death")?.frames("death").count, 6, type.rawValue)
            XCTAssertFalse(type.isSummonOnly)
            XCTAssertGreaterThan(type.unlockWave, 1, "\(type) — не с первой волны")
        }
    }

    /// Щит спереди: пуля в лоб теряет 80%, сзади и взрыв — полный урон
    func testRiotShieldBlocksFrontOnly() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.position = CGPoint(x: 300, y: 0)
        let riot = make(.shielded, at: .zero, target: player)
        // Щит разворачивается к герою на первом кадре (позиция ставится после init)
        riot.updateComponents(deltaTime: 0.016)
        XCTAssertTrue(riot.shieldCovers(CGPoint(x: 300, y: 0)))
        XCTAssertTrue(riot.shieldCovers(CGPoint(x: 300, y: 150)), "чуть сбоку — ещё щит")
        XCTAssertFalse(riot.shieldCovers(CGPoint(x: -300, y: 0)), "сзади щита нет")
        XCTAssertFalse(riot.shieldCovers(CGPoint(x: 0, y: 300)), "сбоку под прямым углом — мимо щита")

        var blocked = 0
        riot.onShieldBlock = { _, _ in blocked += 1 }
        let full = riot.hp
        riot.receiveShot(10, isCrit: false, from: CGPoint(x: 300, y: 0))
        XCTAssertEqual(full - riot.hp, 2, "80% в щит")
        // Слабые пули (по 1–3 урона): проходит пятая доля, а не всё
        for amount in [1, 2, 3] {
            let probe = make(.shielded, at: .zero, target: player)
            probe.updateComponents(deltaTime: 0.016)
            let before = probe.hp
            for _ in 0..<10 { probe.receiveShot(amount, isCrit: false, from: CGPoint(x: 300, y: 0)) }
            XCTAssertEqual(before - probe.hp, amount * 2, "урон \(amount) × 10 пуль в щит")
        }
        XCTAssertEqual(blocked, 1)
        let afterFront = riot.hp
        riot.receiveShot(5, isCrit: false, from: CGPoint(x: -300, y: 0))
        XCTAssertEqual(afterFront - riot.hp, 5, "в спину — полностью")
        let afterBack = riot.hp
        riot.receiveDamage(4, isCrit: false)
        XCTAssertEqual(afterBack - riot.hp, 4, "взрыв мимо щита")
        XCTAssertEqual(blocked, 1)
    }

    /// Щит поворачивается не быстрее 1 рад/с: за 0,5 с не успевает за героем, зашедшим за спину
    func testRiotShieldTurnsSlowly() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.position = CGPoint(x: 300, y: 0)
        let riot = make(.shielded, at: .zero, target: player)
        riot.updateComponents(deltaTime: 0.016)
        player.position = CGPoint(x: -300, y: 0)
        for _ in 0..<5 { riot.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(abs(riot.shieldAngle), 0.5, accuracy: 0.05)
        XCTAssertFalse(riot.shieldCovers(player.position))
    }

    /// Землерой уходит под землю на средней дистанции: не цель для оружия и не кусается
    func testBurrowerHidesUnderground() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let burrow = EnemyType.special(.burrow).def.special!
        player.position = CGPoint(x: (burrow.min + burrow.max) / 2, y: 0)
        let digger = make(.special(.burrow), at: .zero, target: player)
        var phases: [EnemyEntity.BurrowPhase] = []
        digger.onBurrowEvent = { _, phase in phases.append(phase) }
        for _ in 0..<40 where !digger.isBurrowed { digger.updateComponents(deltaTime: 0.1) }
        XCTAssertTrue(digger.isBurrowed)
        XCTAssertTrue(digger.isDeadTarget, "под землёй в него не целятся")
        XCTAssertFalse(digger.isDead)
        XCTAssertEqual(phases.first, .down)
        // Вплотную к герою — метка выхода (сам выход — действием сцены)
        player.position = CGPoint(x: digger.position.x + 30, y: digger.position.y)
        let hpBefore = player.hp
        digger.updateComponents(deltaTime: 0.1)
        XCTAssertEqual(phases.last, .warning)
        XCTAssertEqual(player.hp, hpBefore, "под землёй не кусается")
    }

    /// Прыгун просит прыжок только на средней дистанции
    func testLeaperAsksToLeapInRange() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let leap = EnemyType.special(.leap).def.special!
        XCTAssertGreaterThan(leap.cooldown, 3, "откат длиннее трёх секунд")
        player.position = CGPoint(x: (leap.min + leap.max) / 2, y: 0)
        let leaper = make(.special(.leap), at: .zero, target: player)
        var leaps = 0
        leaper.onLeapRequest = { _ in leaps += 1 }
        for _ in 0..<30 { leaper.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(leaps, 1, "один прыжок за 3 с")

        let far = PlayerEntity(playerClass: nil, weapon: .starting)
        far.position = CGPoint(x: leap.max * 1.7, y: 0)
        let calm = make(.special(.leap), at: .zero, target: far)
        var calmLeaps = 0
        calm.onLeapRequest = { _ in calmLeaps += 1 }
        for _ in 0..<30 { calm.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(calmLeaps, 0, "издалека не прыгает")
    }

    /// Для автоприцела «сначала мини-боссы» мини-босс важнее обычного врага; большой босс — как раньше
    func testBossAimWeight() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let mini = PackPick.first("мини-босс без своего веса прицела", in: BossType.miniRotation) { $0.def.aimWeight == nil }
        let big = PackPick.first("большой босс без своего веса прицела", in: BossType.rotation) { $0.def.aimWeight == nil }
        XCTAssertEqual(BossEntity(type: mini, wave: 5, target: player).aimWeight, 0.5)
        XCTAssertEqual(BossEntity(type: big, wave: 10, target: player).aimWeight, 1)
        XCTAssertEqual(make(.basic, at: .zero, target: player).aimWeight, 1)
    }

    /// Статусные кадры (горение, лёд, яд) там, где они есть, — полные и подогнаны к обычному телу; у кого их нет —
    /// подкраска движка
    func testStatusFrames() {
        var withFrames = 0
        for type in EnemyType.allCases {
            for state in ["_fire", "_ice", "_poison"] {
                guard let set = EnemyAnimatorComponent.frameSet(enemy: type.art + state) else { continue }
                withFrames += 1
                XCTAssertEqual(set.frames("walk").count, 8, type.art + state)
                XCTAssertEqual(set.frames("attack").count, 4, type.art + state)
                XCTAssertNotNil(set.baseMatch, "\(type.art + state): тело подогнано к обычному (align_status.py)")
            }
        }
        XCTAssertGreaterThan(withFrames, 0, "в пакете нет ни одного врага со статусными кадрами")
    }

    /// Стихийные варианты (`elements`): у каждого — своя картинка `enemies/<art>_<стихия>`, у огня, льда и яда —
    /// ещё и статусные кадры, подогнанные к обычному телу
    func testElementVariantsHaveArt() {
        var variants = 0
        for type in EnemyType.allCases {
            for element in type.def.elements {
                variants += 1
                XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", type.art + "_" + element.rawValue),
                                "\(type.art): стихийный вариант \(element)")
                guard element != .frozen else { continue }
                let set = EnemyAnimatorComponent.frameSet(enemy: type.art + "_" + element.rawValue)
                XCTAssertEqual(set?.frames("walk").count, 8, "\(type.art)_\(element)")
                XCTAssertNotNil(set?.baseMatch, "\(type.art)_\(element)")
            }
        }
        XCTAssertGreaterThan(variants, 0, "в пакете нет стихийных вариантов")
    }

    /// Кадры навыка у всех двенадцати боссов: подготовка и применение по четыре
    func testBossSkillFrames() {
        for type in BossType.allCases {
            let set = EnemyAnimatorComponent.frameSet(boss: "\(type.rawValue)_skill")
            XCTAssertEqual(set?.frames("prepare").count, 4, type.rawValue)
            XCTAssertEqual(set?.frames("skill").count, 4, type.rawValue)
        }
    }
}
