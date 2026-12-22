import SpriteKit
import XCTest
@testable import HordeEngine

/// Слой забега: выбор усилений между волнами, редкости и условия, сочетания, эволюция оружия, события (`perks.json`,
/// `rules.json` → `perkChoice`/`perkCaps`, `weapons.json` → `evolvesInto`, `events.json`). Тесты — на своих данных: пакет
/// игры может ничего из этого не включать. Проверка самого пакета — `testCurrentPack…`
final class RunLayerTests: XCTestCase {
    // MARK: Помощники

    private func perk(_ id: String, _ extra: String = "", effect: String = "{}", stacks: Int = 3) throws -> RunPerk {
        let json = #"{"id": "\#(id)", "icon": "medal", "title": "\#(id)", "details": "d", "maxStacks": \#(stacks), "effect": \#(effect)\#(extra)}"#
        return RunPerk(def: try JSONDecoder().decode(PerkDef.self, from: Data(json.utf8)))
    }

    private func effect(_ json: String) throws -> StatEffect { try JSONDecoder().decode(StatEffect.self, from: Data(json.utf8)) }
    private func synergy(_ json: String) throws -> SynergyDef { try JSONDecoder().decode(SynergyDef.self, from: Data(json.utf8)) }
    private func caps(_ values: [String: Double]) -> PerkCaps { PerkCaps(values: values) }
    private func extras(_ json: String...) throws -> CombatExtras { CombatExtras(run: try json.map(effect)) }

    /// Пакет игры с подменёнными файлами; `edit` правит разобранный JSON
    private func pack(_ edits: [String: (inout [String: Any]) -> Void] = [:], events: String? = nil) throws -> GameContent {
        try GameContent { name in
            if name == "events" { return events.map { Data($0.utf8) } }
            guard let data = AssetStore.packData(name) else { return nil }
            guard let edit = edits[name], var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return data }
            edit(&root)
            return try? JSONSerialization.data(withJSONObject: root)
        }
    }

    private final class Dummy: DamageableTarget {
        var targetPosition: CGPoint
        var bodyRadius: CGFloat = 10
        var isDeadTarget = false
        var isBossTarget = false
        var damage: [Int] = []
        var statuses: Set<StatusKind> = []
        var aimHP: Int { 100 }
        init(_ point: CGPoint = CGPoint(x: 40, y: 0), statuses: Set<StatusKind> = []) { targetPosition = point; self.statuses = statuses }
        func receiveDamage(_ amount: Int, isCrit: Bool) { damage.append(amount) }
        func receiveStatus(_ kind: StatusKind, duration: TimeInterval) { statuses.insert(kind) }
        func hasStatus(_ kind: StatusKind) -> Bool { statuses.contains(kind) }
    }

    private func hero(_ weapon: WeaponType = .starting) -> PlayerEntity {
        let player = PlayerEntity(playerClass: nil, weapon: weapon)
        player.stats.critChance = 0
        player.stats.dodgeChance = 0
        player.stats.armor = 0
        return player
    }

    // MARK: Когда выбор

    func testPerkChoiceSchedule() {
        let rule = GameRules.PerkChoice(first: 2, every: 3, afterBoss: true)
        XCTAssertEqual((1...12).filter { rule.isDue(after: $0, boss: $0 == 10) }, [2, 5, 8, 10, 11])
        let quiet = GameRules.PerkChoice(first: 2, every: 3, afterBoss: false)
        XCTAssertEqual((1...12).filter { quiet.isDue(after: $0, boss: $0 == 10) }, [2, 5, 8, 11])
        XCTAssertTrue(quiet.isDue(after: 20, boss: true), "волна босса сама по расписанию — выбор есть")
    }

    // MARK: Предложение

    func testOfferFollowsRequiresWeaponsAndStacks() throws {
        let a = try perk("a"), b = try perk("b", #", "requires": ["a"]"#), c = try perk("c", stacks: 1)
        let melee = try perk("m", #", "weapons": "melee""#), ranged = try perk("r", #", "weapons": "ranged""#)
        let pool = [a, b, c, melee, ranged]
        let gun = try XCTUnwrap(WeaponType.allCases.first { $0.def.melee == nil } ?? WeaponType.allCases.first)
        let isMelee = gun.def.melee != nil
        XCTAssertEqual(RunPerk.eligible(taken: [], loadout: [gun], from: pool), [a, c, isMelee ? melee : ranged])
        XCTAssertEqual(RunPerk.eligible(taken: [a, c], loadout: nil, from: pool), [a, b, melee, ranged])
    }

    func testOfferWeightsByRarity() throws {
        let pool = [try perk("common", #", "rarity": "common""#), try perk("rare", #", "rarity": "rare""#),
                    try perk("epic", #", "rarity": "epic""#), try perk("never", #", "weight": 0"#)]
        var rng = Golden.RNG(7)
        var first: [String: Int] = [:]
        for _ in 0..<2000 {
            let offer = RunPerk.offer(taken: [], loadout: nil, count: 1, from: pool, using: &rng)
            first[offer[0].rawValue, default: 0] += 1
        }
        // 100 : 40 : 12
        XCTAssertEqual(Double(first["common"] ?? 0) / 2000, 0.66, accuracy: 0.05)
        XCTAssertEqual(Double(first["rare"] ?? 0) / 2000, 0.26, accuracy: 0.05)
        XCTAssertEqual(Double(first["epic"] ?? 0) / 2000, 0.08, accuracy: 0.03)
        XCTAssertNil(first["never"])
        let three = RunPerk.offer(taken: [], loadout: nil, from: pool, using: &rng)
        XCTAssertEqual(Set(three).count, 3, "все разные")
    }

    /// Пакет без весов и редкостей тасуется ровно как раньше
    func testOfferWithoutWeightsKeepsOldShuffle() throws {
        let pool = try (0..<8).map { try perk("p\($0)") }
        var a = Golden.RNG(5), b = Golden.RNG(5)
        XCTAssertEqual(RunPerk.offer(taken: [], loadout: nil, from: pool, using: &a), Array(pool.shuffled(using: &b).prefix(3)))
    }

    // MARK: Эффекты

    /// Все поля эффекта разбираются — и у усиления, и у сочетания
    func testAllEffectFieldsDecode() throws {
        let json = """
        {"critChance": 0.1, "lastStand": true, "extraPierce": 1, "fireRateMult": 1.1, "pickupMult": 1.3, "armor": 5,
         "statusDurationMult": 1.3, "regenMult": 1.5, "maxHpMult": 0.8, "damageMult": 1.2, "critDamage": 0.3, "extraChain": 1,
         "coinMult": 1.1, "dashCooldownMult": 0.7, "bloodlust": true, "dashMine": true, "dodge": 0.05, "moveSpeedMult": 1.08,
         "reloadMult": 0.85, "rangeMult": 1.15, "arcMult": 1.3, "abilityCooldownMult": 0.9,
         "onHit": [{"kind": "burn", "chance": 0.1, "duration": 3}], "onKillBlast": {"chance": 0.1, "radius": 90, "damageShare": 0.5},
         "lifeOnKillEvery": 3, "versusStatus": {"burn": 1.25}, "lowHpDamageMult": 1.3, "fullHpDamageMult": 1.25,
         "bossDamageMult": 1.2, "thorns": 5, "shieldEvery": 20,
         "dashStrike": {"damageShare": 1.5, "radius": 80}, "crushMult": 3}
        """
        let own = try perk("x", effect: json).def.effect
        let paired = try XCTUnwrap(synergy(#"{"id": "s", "icon": "i", "title": "t", "details": "d", "needs": ["a", "b"], "effect": \#(json)}"#).effect)
        for e in [own, paired] {
            var s = PlayerStats()
            s.maxHP = 100
            s.hpRegenPerSecond = 2
            let before = s
            e.apply(to: &s)
            XCTAssertEqual(s.maxHP, 80)
            XCTAssertEqual(s.statusDurationMult, before.statusDurationMult * 1.3, accuracy: 1e-6)
            XCTAssertEqual(s.hpRegenPerSecond, before.hpRegenPerSecond * 1.5, accuracy: 1e-6)
            XCTAssertEqual(s.pickupRadius, before.pickupRadius * 1.3, accuracy: 1e-6)
            XCTAssertEqual(s.extraPierce, before.extraPierce + 1)
            XCTAssertEqual(s.extraChain, before.extraChain + 1)
            XCTAssertTrue(s.lastStand && s.bloodlust && s.dashMine)
            XCTAssertEqual(s.reloadMult, before.reloadMult / 0.85, accuracy: 1e-6, "время ×0.85 — скорость ÷0.85")
            XCTAssertEqual(s.moveSpeed, before.moveSpeed * 1.08, accuracy: 1e-4)
            XCTAssertEqual(s.dodgeChance, before.dodgeChance + 0.05, accuracy: 1e-6)
            XCTAssertEqual(s.cooldownReduction, 0.1, accuracy: 1e-6)
        }
        XCTAssertThrowsError(try effect(#"{"dodgee": 1}"#))
        XCTAssertThrowsError(try effect(#"{"versusStatus": {"wet": 2}}"#))
        XCTAssertThrowsError(try effect(#"{"reloadMult": 0}"#))
    }

    func testCapsLimitTheSum() throws {
        let boosts = [try effect(#"{"damageMult": 1.5}"#), try effect(#"{"damageMult": 1.5, "dodge": 0.3}"#), try effect(#"{"dodge": 0.3, "reloadMult": 0.5}"#),
                      try effect(#"{"reloadMult": 0.5}"#)]
        func stats(_ caps: PerkCaps?) -> PlayerStats {
            var s = PlayerStats()
            s.dodgeChance = 0.1
            RunEffects.apply(boosts, caps: caps, to: &s)
            return s
        }
        let base = PlayerStats()
        let free = stats(nil), capped = stats(caps(["damageMult": 2, "dodge": 0.45, "reloadMult": 0.4]))
        XCTAssertEqual(free.damageMult, base.damageMult * 2.25, accuracy: 1e-5)
        XCTAssertEqual(free.dodgeChance, 0.7, accuracy: 1e-5)
        XCTAssertEqual(capped.damageMult, base.damageMult * 2, accuracy: 1e-5)
        XCTAssertEqual(capped.dodgeChance, 0.55, accuracy: 1e-5, "потолок — на усиления, свой уворот сверх")
        XCTAssertEqual(capped.reloadMult, base.reloadMult / 0.4, accuracy: 1e-5, "время — не меньше предела")
        XCTAssertThrowsError(try JSONDecoder().decode(PerkCaps.self, from: Data(#"{"damage": 2}"#.utf8)))
        let x = CombatExtras(run: [try effect(#"{"onKillBlast": {"chance": 0.3, "radius": 90, "damageShare": 0.5}, "shieldEvery": 10}"#),
                                   try effect(#"{"onKillBlast": {"chance": 0.3, "radius": 60, "damageShare": 0.5}, "shieldEvery": 10}"#)],
                             caps: caps(["onKillBlastChance": 0.4, "shieldEvery": 8]))
        XCTAssertEqual(x.blastChance, 0.4, accuracy: 1e-9)
        XCTAssertEqual(x.blastRadius, 90)
        XCTAssertEqual(x.blastShare, 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(x.shieldEvery), 8, accuracy: 1e-9)
    }

    // MARK: Попадания: снаряд, цепь, удар вблизи

    private func spec(_ x: CombatExtras?, chain: Int = 0, aoe: CGFloat = 0) throws -> ShotSpec {
        let player = hero(try XCTUnwrap(WeaponType.allCases.first { $0.def.melee == nil } ?? WeaponType.allCases.first))
        player.weapon.targetProvider = { [Dummy()] }
        var made: ShotSpec?
        player.weapon.fireProjectile = { _, _, s in made = s }
        if let x { player.extras = x }
        player.weapon.update(deltaTime: 0.01)
        guard let made else { throw XCTSkip("в пакете только ближний бой") }
        return ShotSpec(damage: 10, speed: made.speed, range: made.range, pierce: 0, aoeRadius: aoe, color: .white, isCrit: false,
                        status: nil, bonusFrozenChance: 0, chain: chain, extras: made.extras)
    }

    private func shoot(_ spec: ShotSpec, at targets: [Dummy]) {
        let world = SKNode()
        let shot = ProjectileEntity()
        shot.configure(position: .zero, angle: 0, spec: spec)
        world.addChild(shot)
        for _ in 0..<60 { if !shot.update(deltaTime: 1.0 / 60, targets: targets) { break } }
    }

    func testProjectileExtras() throws {
        let plain = try spec(nil)  // отдельно: `XCTSkip` внутри `XCTAssertNil` — провал, а не пропуск
        XCTAssertNil(plain.extras, "без усилений попадание не меняется")
        let x = try extras(#"{"versusStatus": {"burn": 1.5}, "bossDamageMult": 2, "onHit": [{"kind": "poison", "chance": 1, "duration": 2}]}"#)
        let burning = Dummy(statuses: [.burn]), clean = Dummy(), boss = Dummy()
        boss.isBossTarget = true
        for target in [burning, clean, boss] { shoot(try spec(x), at: [target]) }
        XCTAssertEqual(burning.damage, [15])
        XCTAssertEqual(clean.damage, [10])
        XCTAssertEqual(boss.damage, [20])
        XCTAssertEqual(clean.statuses, [.poison])
        // Оружие по площади: каждый задетый взрывом — со своим множителем
        let near = Dummy(), burningNear = Dummy(CGPoint(x: 60, y: 10), statuses: [.burn])
        shoot(try spec(x, aoe: 80), at: [near, burningNear])
        XCTAssertEqual(near.damage, [10])
        XCTAssertEqual(burningNear.damage, [15])
        XCTAssertTrue(near.statuses.contains(.poison))
    }

    func testChainExtras() throws {
        let x = try extras(#"{"versusStatus": {"slow": 2}, "onHit": [{"kind": "burn", "chance": 1, "duration": 2}]}"#)
        let first = Dummy(), second = Dummy(CGPoint(x: 70, y: 30), statuses: [.slow])
        shoot(try spec(x, chain: 1), at: [first, second])
        XCTAssertEqual(first.damage, [10])
        XCTAssertEqual(second.damage, [14], "прыжок ×0.7 и ×2 по замедленному")
        XCTAssertTrue(second.statuses.contains(.burn))
    }

    func testMeleeExtrasAndArc() throws {
        let player = hero()
        let melee = try JSONDecoder().decode(WeaponDef.Melee.self, from: Data(#"{"arc": 120}"#.utf8))
        let front = Dummy(CGPoint(x: 40, y: 0), statuses: [.burn]), side = Dummy(CGPoint(x: 0, y: 40))
        player.weapon.targetProvider = { [front, side] }
        player.weapon.fallbackTargetProvider = { [] }
        let stats = player.weapon.type.stats
        XCTAssertEqual(player.weapon.strike(from: .zero, angle: 0, melee: melee, stats: stats), 1, "дуга 120° — сбоку не достаёт")
        let plain = front.damage[0]
        player.extras = try extras(#"{"arcMult": 1.6, "versusStatus": {"burn": 3}, "onHit": [{"kind": "slow", "chance": 1, "duration": 1}]}"#)
        XCTAssertEqual(player.weapon.strike(from: .zero, angle: 0, melee: melee, stats: stats), 2)
        XCTAssertEqual(front.damage[1], plain * 3)
        XCTAssertTrue(side.statuses.contains(.slow))
    }

    /// Цепь в ближнем бою: от ближайшего задетого к врагу вне дуги, каждого один раз, ×0,7 за прыжок
    func testMeleeChain() throws {
        let player = hero()
        let melee = try JSONDecoder().decode(WeaponDef.Melee.self, from: Data(#"{"arc": 60}"#.utf8))
        let stats = player.weapon.type.stats
        let front = Dummy(CGPoint(x: 30, y: 0)), side = Dummy(CGPoint(x: 0, y: 40)), back = Dummy(CGPoint(x: -40, y: 40))
        player.weapon.targetProvider = { [front, side, back] }
        player.weapon.fallbackTargetProvider = { [] }
        let own = player.weapon.type.chain
        guard own == 0 else { throw XCTSkip("у оружия своя цепь") }
        player.weapon.strike(from: .zero, angle: 0, melee: melee, stats: stats)
        XCTAssertTrue(side.damage.isEmpty && back.damage.isEmpty, "без усиления цепи нет")
        player.stats.extraChain = 1
        player.weapon.strike(from: .zero, angle: 0, melee: melee, stats: stats)
        XCTAssertEqual([front.damage.count, side.damage.count, back.damage.count], [2, 1, 0])
        XCTAssertEqual(side.damage[0], max(1, Int((CGFloat(front.damage[1]) * 0.7).rounded())))
        player.stats.extraChain = 5
        player.weapon.strike(from: .zero, angle: 0, melee: melee, stats: stats)
        XCTAssertEqual([front.damage.count, side.damage.count, back.damage.count], [3, 2, 1], "каждого один раз")
        player.weapon.strike(from: .zero, angle: -.pi / 2, melee: melee, stats: stats)
        XCTAssertEqual(front.damage.count, 3, "взмах мимо цепи не даёт")
    }

    /// У эволюции без своих кадров замаха играет замах исходного оружия
    func testEvolvedMeleeUsesBaseAttack() throws {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let pairs = WeaponType.allCases.filter { $0.def.melee != nil && $0.baseID != $0.rawValue }
        var checked = 0
        for evolved in pairs {
            guard let base = WeaponType(rawValue: evolved.baseID), player.playAttack(weapon: base, angle: 0, duration: 0.3) else { continue }
            XCTAssertTrue(player.playAttack(weapon: evolved, angle: 0, duration: 0.3), evolved.rawValue)
            checked += 1
        }
        if checked == 0 { throw XCTSkip("в пакете нет эволюций ближнего боя с нарисованным замахом") }
    }

    // MARK: Герой

    func testShieldBlocksOneHitAndRecharges() throws {
        let player = hero()
        player.apply(stats: player.stats)
        player.extras = try extras(#"{"shieldEvery": 5}"#)
        var blocked = 0
        player.onShield = { blocked += 1 }
        let hp = player.hp
        XCTAssertFalse(player.takeDamage(10, source: .explosion))
        XCTAssertEqual(player.hp, hp)
        XCTAssertTrue(player.takeDamage(1, source: .explosion))
        XCTAssertLessThan(player.hp, hp)
        for _ in 0..<51 { player.tick(deltaTime: 0.1) }
        XCTAssertFalse(player.takeDamage(1, source: .explosion))
        XCTAssertEqual(blocked, 2)
    }

    func testHealthDamageMultipliers() throws {
        let player = hero()
        player.extras = try extras(#"{"lowHpDamageMult": 1.5, "fullHpDamageMult": 1.25}"#)
        let full = player.effectiveDamageMult
        player.debugSetHP(player.maxHP / 2)
        let half = player.effectiveDamageMult
        player.debugSetHP(max(1, player.maxHP / 5))
        XCTAssertEqual(full / half, 1.25, accuracy: 1e-5)
        XCTAssertEqual(player.effectiveDamageMult / half, 1.5, accuracy: 1e-5)
    }

    func testLifeOnKillAddsUp() throws {
        let player = hero()
        player.extras = try extras(#"{"lifeOnKillEvery": 3}"#)
        player.debugSetHP(1)
        for _ in 0..<7 { player.didKill() }
        XCTAssertEqual(player.hp, 3, "7 убийств по одному HP за три")
    }

    func testThornsHitTheAttacker() throws {
        let player = hero()
        let type = try XCTUnwrap(EnemyType.allCases.first { $0.def.aimWeight == 1 })
        let enemy = EnemyEntity(type: type, wave: 30, target: player)
        let attack = MeleeAttackComponent(target: player, damage: 1, range: 500, cooldown: 1, explodesOnAttack: false)
        attack.entity = enemy
        enemy.position = CGPoint(x: 20, y: 0)
        let hp = enemy.aimHP
        attack.update(deltaTime: 0.1)
        XCTAssertEqual(enemy.aimHP, hp)
        player.extras = try extras(#"{"thorns": 1}"#)
        player.invulnerableRemaining = 5
        attack.update(deltaTime: 2)
        XCTAssertEqual(enemy.aimHP, hp, "удар не прошёл — шипы молчат")
        player.invulnerableRemaining = 0
        attack.update(deltaTime: 2)
        XCTAssertLessThan(enemy.aimHP, hp)
    }

    // MARK: Сочетания

    func testSynergyNeedsAndHint() throws {
        let a = try perk("a"), b = try perk("b")
        let pair = try synergy(#"{"id": "s", "icon": "i", "title": "Pair", "details": "d", "needs": ["a", "b"], "effect": {"armor": 1}}"#)
        let double = try synergy(#"{"id": "d", "icon": "i", "title": "Double", "details": "d", "needs": ["a", "a"], "effect": {"armor": 1}}"#)
        XCTAssertEqual(SynergyDef.active([a], all: [pair, double]).map(\.id), [])
        XCTAssertEqual(SynergyDef.active([a, b, a], all: [pair, double]).map(\.id), ["s", "d"])
        XCTAssertNil(SynergyDef.completed(by: a, taken: [], all: [pair, double]))
        XCTAssertEqual(SynergyDef.completed(by: a, taken: [b], all: [pair, double])?.others, ["b"])
        XCTAssertEqual(SynergyDef.completed(by: a, taken: [a], all: [pair, double])?.synergy.id, "d")
        XCTAssertNil(SynergyDef.completed(by: a, taken: [a, b], all: [pair]), "уже собрано")
    }

    // MARK: Проклятия

    func testCurseEndsAfterItsWaves() throws {
        let run = RunState()
        let curse = try effect(#"{"maxHpMult": 0.7, "moveSpeedMult": 0.9}"#)
        run.curses = [.init(effect: curse, wavesLeft: 2, title: "t", details: "d", icon: "skull")]
        var s = PlayerStats()
        s.maxHP = 100
        let speed = s.moveSpeed
        RunEffects.apply(run.effects, caps: caps(["maxHpMult": 2, "moveSpeedMult": 1.35]), to: &s)
        XCTAssertEqual(s.maxHP, 70, "потолки ослабления не трогают")
        XCTAssertEqual(s.moveSpeed, speed * 0.9, accuracy: 1e-4)
        let player = hero()
        s.maxHP = 70
        player.debugSetHP(player.maxHP)
        player.apply(stats: s)
        XCTAssertLessThanOrEqual(player.hp, 70, "здоровье не больше нового предела")
        XCTAssertFalse(run.waveCleared())
        XCTAssertTrue(run.waveCleared())
        XCTAssertTrue(run.effects.isEmpty)
    }

    // MARK: Эволюция оружия

    private func evolving(_ id: String, _ extra: String) -> [String: Any] {
        let json = #"{"id": "\#(id)", "name": "Sling", "sound": "shot", "damage": 2, "fireMs": 450, "magazine": 8, "reload": 1, "range": 85, "color": [1, 1, 1]\#(extra)}"#
        return try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    private func packWithWeapons(_ weapons: [[String: Any]]) throws -> GameContent {
        try pack(["weapons": { $0["weapons"] = ($0["weapons"] as! [[String: Any]]) + weapons }])
    }

    func testEvolutionChainInPack() throws {
        let game = try packWithWeapons([
            evolving("t_a", #", "evolvesInto": "t_b", "evolveNeeds": {"wave": 5}"#),
            evolving("t_b", #", "evolvedOnly": true, "evolvesInto": "t_c", "evolveNeeds": {"wave": 9}, "status": {"kind": "burn", "chance": 0.4, "duration": 3}, "pierce": 2, "chain": 1, "frozenChance": 0.3"#),
            evolving("t_c", #", "evolvedOnly": true"#),
        ])
        XCTAssertEqual(game.evolutionRoot["t_c"], "t_a", "мастерство — первому оружию цепочки")
        let b = try XCTUnwrap(game.weapons.first { $0.id == "t_b" })
        XCTAssertEqual(b.status?.kind, .burn)
        XCTAssertEqual(b.pierce, 2)
        XCTAssertFalse(game.dailyWeapons.contains("t_b"))
        XCTAssertFalse(game.armoryOrder.contains("t_b"))
    }

    func testEvolutionMistakesAreCaught() {
        XCTAssertThrowsError(try packWithWeapons([evolving("t_a", #", "evolvesInto": "nope", "evolveNeeds": {"wave": 5}"#)]))
        XCTAssertThrowsError(try packWithWeapons([evolving("t_a", #", "evolvesInto": "t_b", "evolveNeeds": {"wave": 5}"#), evolving("t_b", "")]),
                             "результат без evolvedOnly")
        XCTAssertThrowsError(try packWithWeapons([evolving("t_b", #", "evolvedOnly": true"#)]), "никто не эволюционирует")
        XCTAssertThrowsError(try pack(["weapons": {
            $0["weapons"] = ($0["weapons"] as! [[String: Any]]) + [self.evolving("t_a", #", "evolvesInto": "t_b", "evolveNeeds": {"wave": 5}"#),
                                                                   self.evolving("t_b", #", "evolvedOnly": true"#)]
            $0["dailyPool"] = ["t_b"]
        }]), "в задание дня нельзя")
    }

    /// После «Продолжить» сцена новая — лоадаут собирается заново по `RunState.evolved`, сохранение не меняется
    func testEvolutionSurvivesNewScene() throws {
        let all = Array(WeaponType.allCases.prefix(3))
        guard all.count == 3 else { throw XCTSkip("мало оружия в пакете") }
        let map = [all[0].rawValue: all[1].rawValue, all[1].rawValue: all[2].rawValue]
        XCTAssertEqual(WeaponEvolution.apply(map, to: [all[0]]), [all[2]])
        XCTAssertEqual(WeaponEvolution.apply([:], to: all), all)
    }

    // MARK: События

    private let event = """
    {"every": 5, "first": 4, "chance": 1, "events": [
      {"id": "shop", "title": "T", "details": "D", "icon": "chest", "minWave": 6, "choices": [
        {"title": "Buy", "cost": {"coins": 100, "hpShare": 0.3}, "outcomes": [{"weight": 1, "reward": {"coins": 5}}, {"weight": 0, "reward": {"heal": 1}}]},
        {"title": "Leave", "details": "Nothing", "outcomes": [{"weight": 1, "reward": {}}]}]},
      {"id": "well", "title": "T", "details": "D", "icon": "chest", "choices": [
        {"title": "Drink", "outcomes": [{"reward": {"heal": 0.5}, "curse": {"effect": {"maxHpMult": 0.7}, "waves": 3}}]}]}]}
    """

    func testEventSchedule() throws {
        let file = try XCTUnwrap(pack(events: event).events)
        let waves = GameRules.current.waves
        let choice = GameRules.PerkChoice(first: 2, every: 3, afterBoss: true)
        for wave in 1...60 {
            let due = RunEvents.isDue(after: wave, file: file, waves: waves, choice: choice)
            XCTAssertEqual(due, wave >= 4 && (wave - 4) % 5 == 0 && !waves.isBossWave(wave) && !waves.isMiniBossWave(wave)
                           && (wave - 2) % 3 != 0, "волна \(wave)")
        }
        XCTAssertFalse(RunEvents.isDue(after: 4, file: nil, waves: waves, choice: choice))
    }

    func testEventPickCostAndDecline() throws {
        let file = try XCTUnwrap(pack(events: event).events)
        var rng = Golden.RNG(1)
        XCTAssertEqual(RunEvents.pick(file.events, wave: 5, last: "well", using: &rng)?.id, "well", "minWave, другого нет")
        for _ in 0..<20 { XCTAssertEqual(RunEvents.pick(file.events, wave: 9, last: "well", using: &rng)?.id, "shop", "не подряд") }
        let buy = file.events[0].choices[0], leave = file.events[0].choices[1]
        XCTAssertTrue(leave.isDecline, "пустая награда без цены — отказ")
        XCTAssertFalse(buy.isDecline)
        XCTAssertEqual(RunEvents.hpCost(buy.cost, maxHP: 101), 31)
        XCTAssertTrue(RunEvents.canPay(buy.cost, coins: 100, hp: 32, maxHP: 101))
        XCTAssertFalse(RunEvents.canPay(buy.cost, coins: 100, hp: 31, maxHP: 101), "цена не убивает")
        XCTAssertFalse(RunEvents.canPay(buy.cost, coins: 99, hp: 101, maxHP: 101))
        for _ in 0..<20 { XCTAssertEqual(RunEvents.outcome(buy, using: &rng)?.reward?.coins, 5) }
    }

    func testEventMistakesAreCaught() {
        func bad(_ from: String, _ to: String, _ why: String) {
            XCTAssertTrue(event.contains(from))
            XCTAssertThrowsError(try pack(events: event.replacingOccurrences(of: from, with: to)), why)
        }
        bad(#"{"coins": 5}"#, #"{"perk": "nope"}"#, "усиление")
        bad(#"{"coins": 5}"#, #"{"buff": "nope"}"#, "бафф")
        bad(#"{"coins": 5}"#, #"{"ability": {"id": "nope", "count": 1}}"#, "навык")
        bad(#""chance": 1,"#, #""chance": 2,"#, "шанс")
        bad(#""waves": 3"#, #""waves": 0"#, "волны проклятия")
        XCTAssertNil(try pack().events, "нет файла — нет событий")
    }

    // MARK: Окна

    private let screens = [CGSize(width: 956, height: 440), CGSize(width: 667, height: 375),
                           CGSize(width: 744, height: 1133), CGSize(width: 834, height: 1210)]

    private func assertInside(_ overlay: DialogOverlay, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let half = CGSize(width: overlay.sceneSize.width / 2 + 0.5, height: overlay.sceneSize.height / 2 + 0.5)
        overlay.enumerateChildNodes(withName: "//*") { node, _ in
            guard let label = node as? SKLabelNode, label.text?.isEmpty == false else { return }
            let box = label.parent!.convert(label.frame.origin, to: overlay)
            let size = label.frame.size
            XCTAssertTrue(box.x >= -half.width && box.x + size.width <= half.width && box.y >= -half.height && box.y + size.height <= half.height,
                          "\(context): «\(label.text!)» за экраном", file: file, line: line)
            XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 7.5, "\(context): «\(label.text!)» мелко", file: file, line: line)
        }
    }

    /// Все события пакета на всех языках: текст в экране, строки не налезают; без событий в пакете — свои
    func testEventWindowFits() throws {
        let saved = Localization.choice
        defer { Localization.choice = saved }
        let events = try GameContent.current.events?.events ?? XCTUnwrap(pack(events: event).events).events
        for language in Language.allCases {
            Localization.choice = language
            for screen in screens {
                for event in events {
                    let window = EventOverlay(sceneSize: screen, event: event, maxHP: 250) { _ in true }
                    assertInside(window, "\(language) \(screen) \(event.id)")
                    XCTAssertEqual(window.rows.count, event.choices.filter { !$0.isDecline }.count)
                    XCTAssertGreaterThan(window.declineButton.position.y - 21, -window.sceneSize.height / 2, "отказ виден: \(screen) \(event.id)")
                    let long = EventOverlay.Line(text: String(repeating: "word ", count: 18), icon: UIIcon.texture("skull"))
                    window.showResult([long, long, long]) {}
                    assertInside(window, "итог \(language) \(screen) \(event.id)")
                }
            }
        }
    }

    func testUnaffordableRowIsClosed() throws {
        let event = try XCTUnwrap(pack(events: event).events).events[0]
        let window = EventOverlay(sceneSize: screens[0], event: event, maxHP: 100) { _ in false }
        XCTAssertFalse(window.rows[0].isEnabled)
        XCTAssertTrue(window.declineButton.isEnabled)
    }

    /// Карточки с редкостью, подсказкой сочетания и эволюцией не вылезают из рамки
    func testPerkCardsWithHintAndEvolutionFit() throws {
        let saved = Localization.choice
        defer { Localization.choice = saved }
        let perks = RunPerk.allCases
        let weapons = Array(WeaponType.allCases.prefix(2))
        for language in Language.allCases {
            Localization.choice = language
            for screen in screens {
                for synergy in GameContent.current.synergies {
                    let needs = synergy.needs.compactMap(RunPerk.init(rawValue:))
                    let row = [needs[0]] + perks.filter { $0 != needs[0] }.prefix(1)
                    let overlay = PerkChoiceOverlay(sceneSize: screen, perks: Array(row), taken: Array(needs.dropFirst()),
                                                    evolution: weapons.count == 2 ? .init(from: weapons[0], to: weapons[1]) : nil)
                    assertCards(overlay, count: weapons.count == 2 ? 3 : 2, "\(language) \(screen) \(synergy.id)")
                }
            }
        }
        for count in 1...min(3, perks.count) {
            assertCards(PerkChoiceOverlay(sceneSize: screens[0], perks: Array(perks.prefix(count)), taken: []), count: count, "\(count) карточки")
        }
    }

    private func assertCards(_ overlay: DialogOverlay, count: Int, _ context: String) {
        let cards = overlay.children.filter { $0.children.contains { ($0 as? SKSpriteNode)?.size.width ?? 0 > 150 } }
        XCTAssertEqual(cards.count, count, context)
        XCTAssertEqual(cards.map(\.position.x).reduce(0, +), 0, accuracy: 0.5, "\(context): ряд по центру")
        for card in cards {
            guard let frame = card.children.first as? SKSpriteNode else { continue }
            let area = ChoiceCard.contentRect(frame.size).insetBy(dx: -0.5, dy: -0.5)
            let boxes = card.children.dropFirst().map { $0.calculateAccumulatedFrame() }.sorted { $0.minY < $1.minY }
            for box in boxes { XCTAssertTrue(area.contains(box), "\(context): \(box) вне \(area)") }
            for (low, up) in zip(boxes, boxes.dropFirst()) { XCTAssertLessThanOrEqual(low.maxY, up.minY + 0.5, "\(context): ряды налезают") }
            for case let label as SKLabelNode in card.children { XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 6.5, context) }
        }
    }

    // MARK: Пакет игры

    /// Всё, что пакет включил, показывается: значки усилений, сочетаний и событий есть на диске
    func testCurrentPackIconsExist() {
        let pack = GameContent.current
        let icons = pack.perks.map(\.icon) + pack.synergies.map(\.icon) + (pack.events?.events.map(\.icon) ?? [])
        for icon in Set(icons) { XCTAssertNotNil(UIIcon.texture(icon), icon) }
    }

    // MARK: Бот замера и аналитика

    func testBotIsRepeatable() throws {
        let pool = try (0..<6).map { try perk("p\($0)") }
        func run(_ seed: UInt64) -> [String] {
            var bot = BenchBot(style: .random, seed: seed)
            return (0..<10).map { _ in
                if case .perk(let p)? = bot.pick(RunPerk.offer(taken: [], loadout: nil, from: pool, using: &bot.rng), evolution: nil, taken: []) { return p.rawValue }
                return "-"
            }
        }
        XCTAssertEqual(run(3), run(3))
        XCTAssertNotEqual(run(3), run(4))
        var idle = BenchBot(style: .none, seed: 1)
        XCTAssertNil(idle.pick(pool, evolution: nil, taken: []))
        let events = try XCTUnwrap(pack(events: event).events).events
        var best = BenchBot(style: .best, seed: 1)
        XCTAssertEqual(best.answer(events[0]) { _ in true }, 0)
        XCTAssertNil(best.answer(events[1]) { _ in true }, "проклятие — отказ")
        XCTAssertNil(best.answer(events[0]) { _ in false }, "нечем платить")
    }

    private final class Recorder: TelemetrySink {
        var events: [TelemetryEvent] = []
        func log(_ event: TelemetryEvent) { events.append(event) }
        func setUserProperty(_ value: String?, name: String) {}
    }

    func testRunTelemetryNames() {
        let saved = Telemetry.sinks, recorder = Recorder()
        Telemetry.replaceSinks([recorder])
        defer { Telemetry.replaceSinks(saved) }
        Telemetry.perkTaken("a", rarity: "rare", source: "wave", wave: 2)
        Telemetry.synergy("s", wave: 2)
        Telemetry.weaponEvolved(from: "a", to: "b", wave: 8)
        Telemetry.eventShown("e", wave: 4)
        Telemetry.eventAnswered("e", choice: 1, wave: 4)
        Telemetry.perkTool("ban", perk: "p", wave: 4)
        Telemetry.runSuspended(wave: 4)
        Telemetry.runResumed(wave: 4, hours: 2)
        XCTAssertEqual(recorder.events.map(\.name), ["perk_taken", "synergy_ready", "weapon_evolved", "run_event", "run_event_choice",
                                                    "perk_tool", "run_suspend", "run_resume"])
        XCTAssertEqual(recorder.events[4].params["choice"] as? Int, 1)
    }
}

/// То же в живой сцене: сочетания, взрывы, эволюция, проклятие, события
final class RunLayerSceneTests: XCTestCase {
    private var view: SKView!
    private var scene: GameScene!

    override func setUp() {
        super.setUp()
        ProgressionStore.data.tutorialComplete = true
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        scene.waves.debugHold = true
    }

    override func tearDown() {
        view.presentScene(nil)
        scene = nil
        view = nil
        super.tearDown()
    }

    private func enemy(at x: CGFloat) -> EnemyEntity {
        // Поздняя волна — чтобы удар не убил: проверяется урон, а не смерть
        let enemy = EnemyEntity(type: EnemyType.allCases[0], wave: 3000, target: scene.player)
        enemy.position = CGPoint(x: x, y: 0)
        scene.register(enemy)
        return enemy
    }

    private func reaction(_ json: String) throws -> SynergyDef {
        try JSONDecoder().decode(SynergyDef.self, from: Data(#"{"id": "s", "icon": "medal", "title": "T", "details": "D", "needs": ["a", "b"], "reaction": \#(json)}"#.utf8))
    }

    func testExplosionConsumesStatusesAndCoolsDown() throws {
        let a = enemy(at: 100), b = enemy(at: 130), far = enemy(at: 600)
        scene.runCombat.synergies = [try reaction(#"{"when": ["burn", "slow"], "kind": "explosion", "radius": 90, "damageShare": 1, "cooldown": 1}"#)]
        scene.run.announced = ["s"]
        a.receiveStatus(.burn, duration: 5)
        scene.updateRunCombat(0.2)
        XCTAssertEqual(b.aimHP, b.maxHP, "одного статуса мало")
        a.receiveStatus(.slow, duration: 5)
        scene.updateRunCombat(0.2)
        XCTAssertLessThan(a.aimHP, a.maxHP)
        XCTAssertLessThan(b.aimHP, b.maxHP)
        XCTAssertEqual(far.aimHP, far.maxHP)
        XCTAssertFalse(a.hasStatus(.burn) || a.hasStatus(.slow), "статусы сгорели")
        let hp = b.aimHP
        a.receiveStatus(.burn, duration: 5); a.receiveStatus(.slow, duration: 5)
        scene.updateRunCombat(0.2)
        XCTAssertEqual(b.aimHP, hp, "ещё остывает")
        for _ in 0..<6 { scene.updateRunCombat(0.2) }
        XCTAssertLessThan(b.aimHP, hp)
    }

    func testSpreadJumpsToNeighbours() throws {
        let a = enemy(at: 100), b = enemy(at: 150), far = enemy(at: 600)
        scene.runCombat.synergies = [try reaction(#"{"when": ["poison"], "kind": "spread", "radius": 120, "damageShare": 0}"#)]
        scene.run.announced = ["s"]
        a.receiveStatus(.poison, duration: 5)
        scene.updateRunCombat(0.2)
        XCTAssertTrue(a.hasStatus(.poison) && b.hasStatus(.poison))
        XCTAssertFalse(far.hasStatus(.poison))
    }

    func testKillBlastHitsNextFrame() throws {
        let b = enemy(at: 130)
        scene.player.extras = CombatExtras(run: [try JSONDecoder().decode(StatEffect.self, from: Data(#"{"onKillBlast": {"chance": 1, "radius": 90, "damageShare": 1}}"#.utf8))])
        scene.rollKillBlast(at: CGPoint(x: 100, y: 0))
        XCTAssertEqual(b.aimHP, b.maxHP)
        scene.updateRunCombat(0.016)
        XCTAssertLessThan(b.aimHP, b.maxHP)
        XCTAssertTrue(scene.runCombat.blasts.isEmpty)
    }

    /// Рывок бьёт тех, кто у пути, а не только в конце
    func testDashStrikeHitsAlongTheWay() throws {
        let near = enemy(at: 100), far = enemy(at: 100)
        near.position.y = 40
        far.position.y = 400
        scene.dashStrike(from: .zero, to: CGPoint(x: 200, y: 0))
        XCTAssertEqual(near.aimHP, near.maxHP, "без усиления рывок не бьёт")
        scene.player.extras = CombatExtras(run: [try JSONDecoder().decode(StatEffect.self, from: Data(#"{"dashStrike": {"damageShare": 1.5, "radius": 80}}"#.utf8))])
        scene.dashStrike(from: .zero, to: CGPoint(x: 200, y: 0))
        XCTAssertLessThan(near.aimHP, near.maxHP)
        XCTAssertEqual(far.aimHP, far.maxHP)
    }

    func testEvolveSwapsWeaponAndKeepsSave() throws {
        guard let from = scene.weaponLoadout.first, let to = WeaponType.allCases.first(where: { $0 != from }) else { throw XCTSkip("одно оружие") }
        let saved = ProgressionStore.data.weaponLoadout
        scene.evolve(.init(from: from, to: to))
        XCTAssertEqual(scene.weaponLoadout[0], to)
        XCTAssertEqual(scene.player.weapon.type, to)
        XCTAssertEqual(scene.run.evolved, [from.rawValue: to.rawValue])
        XCTAssertEqual(ProgressionStore.data.weaponLoadout, saved)
        XCTAssertTrue(scene.runNotes.contains { $0.title == to.title })
    }

    /// Проклятие режет здоровье на свои волны; после них предел возвращается, а лечения нет
    func testCurseInScene() throws {
        let hp = scene.player.maxHP
        scene.player.heal(hp)
        let effect = try JSONDecoder().decode(StatEffect.self, from: Data(#"{"maxHpMult": 0.5}"#.utf8))
        scene.run.curses = [.init(effect: effect, wavesLeft: 1, title: "Curse", details: "d", icon: "skull")]
        scene.runChanged(healing: false)
        XCTAssertLessThan(scene.player.maxHP, hp)
        XCTAssertLessThanOrEqual(scene.player.hp, scene.player.maxHP)
        XCTAssertTrue(scene.runNotes[0].harmful)
        let left = scene.player.hp
        XCTAssertTrue(scene.run.waveCleared())
        scene.runChanged(healing: false)
        XCTAssertEqual(scene.player.maxHP, hp)
        XCTAssertEqual(scene.player.hp, left)
    }

    func testEffectsWithoutRunLayerAreNeutral() {
        XCTAssertTrue(scene.run.effects.isEmpty)
        XCTAssertNil(scene.player.extras.shieldEvery)
        XCTAssertTrue(scene.runNotes.isEmpty)
    }
}
