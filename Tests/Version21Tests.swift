import SpriteKit
import XCTest
@testable import HordeEngine

/// Блоки версии 2.1 (19.12.2026): мини-боссы со щитом и с огоньками, делящийся враг, подъём тел, ледяной след;
/// окно для старых игроков
final class Version21Tests: XCTestCase {
    private func player(at point: CGPoint = .zero) -> PlayerEntity {
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)
        hero.position = point
        return hero
    }

    // MARK: Мини-боссы

    func testFourMinisAndOwnHP() {
        XCTAssertEqual(BossType.miniRotation.count, 4)
        for type in BossType.miniRotation { XCTAssertTrue(type.isMini, type.rawValue) }
        XCTAssertFalse(BossType.rotation[0].isMini)
        // У каждого своя формула здоровья (`miniHP`): mul × (base + perWave × волна)
        for type in BossType.miniRotation {
            let f = type.def.miniHP
            XCTAssertEqual(BossType.miniBaseHP(type, wave: 25), Int((f.mul * (f.base + f.perWave * 25)).rounded()), type.rawValue)
        }
        // Без поля — по умолчанию 3 × (15 + волна)
        let plain = PackPick.first("мини-босс со здоровьем по умолчанию", in: BossType.miniRotation) { $0.def.miniHP.mul == 3 }
        XCTAssertEqual(BossType.miniBaseHP(plain, wave: 25), 120)
    }

    /// Мини-босс со щитом: в лоб — 80% в щит, в спину — полностью; пока кричит — щит опущен
    func testCaptainShieldAndShout() throws {
        let hero = player(at: CGPoint(x: 400, y: 0))
        let captain = BossEntity(type: .mechanic(.shield_shout), wave: 25, target: hero)
        captain.summonTimer = 5  // мегафон не сразу
        captain.updateComponents(deltaTime: 0.016)
        XCTAssertTrue(captain.shieldCovers(hero.position))
        var blocks = 0
        captain.onShieldBlock = { _, _ in blocks += 1 }
        var hp = captain.hp
        // Урон малыми порциями: на 66% здоровья капитан кричит сам — тест не должен в это упереться
        captain.receiveShot(5, isCrit: false, from: hero.position)
        XCTAssertEqual(hp - captain.hp, 1, "80% в щит")
        XCTAssertEqual(blocks, 1)
        hp = captain.hp
        captain.receiveShot(5, isCrit: false, from: CGPoint(x: -400, y: 0))
        XCTAssertEqual(hp - captain.hp, 5, "в спину — полностью")
        hp = captain.hp
        captain.receiveDamage(5, isCrit: false)
        XCTAssertEqual(hp - captain.hp, 5, "взрыв мимо щита")

        // Крик: замах 1 с со щитом опущенным, потом подмога из `summons`
        var summoned: [(EnemyType, Int)] = []
        captain.onSummon = { summoned.append(($0, $1)) }
        captain.summonTimer = 0
        captain.updateComponents(deltaTime: 0.016)
        XCTAssertFalse(captain.shieldCovers(hero.position), "кричит — щит опущен")
        hp = captain.hp
        captain.receiveShot(5, isCrit: false, from: hero.position)
        XCTAssertEqual(hp - captain.hp, 5)
        for _ in 0..<12 { captain.updateComponents(deltaTime: 0.1) }
        let summons = try XCTUnwrap(captain.type.stats.summons)
        XCTAssertEqual(summoned.first?.0, summons.type)
        XCTAssertEqual(summoned.first?.1, summons.count)
        for _ in 0..<8 { captain.updateComponents(deltaTime: 0.1) }
        XCTAssertTrue(captain.shieldCovers(hero.position), "после крика щит снова поднят")
    }

    /// Щит мини-босса поворачивается медленнее, чем у врага со щитом: зайти за спину можно
    func testCaptainShieldTurnsSlowly() {
        let hero = player(at: CGPoint(x: 400, y: 0))
        let captain = BossEntity(type: .mechanic(.shield_shout), wave: 25, target: hero)
        captain.summonTimer = 100
        captain.updateComponents(deltaTime: 0.016)
        hero.position = CGPoint(x: -400, y: 0)
        for _ in 0..<10 { captain.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(abs(captain.shield?.angle ?? 0), BossEntity.shieldTurnRate, accuracy: 0.05)
        XCTAssertFalse(captain.shieldCovers(hero.position))
    }

    /// Мини-босс с огоньками: герой рядом — переносится в точку от сцены, оставляя лужу; в переносе неуязвима и не цель
    func testWitchBlinksAwayAndLeavesPuddle() {
        let hero = player(at: CGPoint(x: 100, y: 0))
        let witch = BossEntity(type: .mechanic(.wisp_caster), wave: 35, target: hero)
        witch.blinkCooldown = 0
        var puddles: [CGPoint] = []
        witch.onPuddle = { point, _ in puddles.append(point) }
        witch.onTeleport = { _ in CGPoint(x: 500, y: 300) }
        witch.updateComponents(deltaTime: 0.016)
        XCTAssertTrue(witch.isBlinking)
        XCTAssertTrue(witch.isDeadTarget, "в переносе не цель")
        XCTAssertEqual(puddles.first, .zero, "лужа на месте, откуда ушла")
        let hp = witch.hp
        witch.receiveDamage(50, isCrit: false)
        XCTAssertEqual(witch.hp, hp, "в переносе неуязвима")
        // Перенос — действием узла; без сцены докручиваем его вручную
        witch.isBlinking = false
        witch.position = CGPoint(x: 500, y: 300)
        XCTAssertFalse(witch.isDeadTarget)
        XCTAssertGreaterThan(witch.blinkCooldown, 4, "откат телепорта")
    }

    /// Мини-босс с огоньками издалека: огоньки по таймеру и лужа под героем после замаха
    func testWitchWispsAndPuddle() {
        let hero = player(at: CGPoint(x: 400, y: 0))
        let witch = BossEntity(type: .mechanic(.wisp_caster), wave: 35, target: hero)
        var wisps = 0
        var puddles: [CGPoint] = []
        witch.onWisps = { _, count, damage in
            wisps += count
            XCTAssertGreaterThan(damage, 0)
        }
        witch.onPuddle = { point, _ in puddles.append(point) }
        witch.summonTimer = 0
        witch.specialTimer = 0
        for _ in 0..<12 { witch.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(wisps, 2)
        XCTAssertEqual(puddles.count, 1)
        XCTAssertEqual(puddles.first?.x ?? 0, 400, accuracy: 1, "лужа там, где стоял герой при замахе")
    }

    // MARK: Враги

    func testUnlockWaves() {
        for type in [EnemyType.dying("split"), .special(.raise), .dying("iceSlick")] {
            XCTAssertFalse(type.isSummonOnly)
            XCTAssertGreaterThan(type.unlockWave, 1, "\(type) — не с первой волны")
        }
    }

    /// Делящийся: целый → две половинки → по две четвертинки, каждая меньше и слабее
    func testSplitterGenerations() {
        XCTAssertEqual(EnemyEntity.Split.children(of: 0), 2)
        XCTAssertEqual(EnemyEntity.Split.children(of: 1), 2)
        XCTAssertEqual(EnemyEntity.Split.children(of: 2), 0)
        let hero = player()
        let splitter = EnemyType.dying("split")
        let whole = EnemyEntity(type: splitter, wave: 30, target: hero)
        let half = EnemyEntity(type: splitter, wave: 30, target: hero, generation: 1)
        let quarter = EnemyEntity(type: splitter, wave: 30, target: hero, generation: 2)
        XCTAssertLessThan(half.maxHP, whole.maxHP)
        XCTAssertLessThan(quarter.maxHP, half.maxHP)
        XCTAssertLessThan(quarter.sprite.size.height, half.sprite.size.height)
        XCTAssertLessThan(half.sprite.size.height, whole.sprite.size.height)
    }

    /// Враг с подъёмом тел просит поднять их, пока есть запас; поднял — ждёт отката; запас конечен
    func testNecromancerRaisesFinitely() {
        let hero = player(at: CGPoint(x: 600, y: 0))
        let necro = EnemyEntity(type: .special(.raise), wave: 50, target: hero)
        let raise = necro.type.def.special!
        XCTAssertGreaterThan(raise.charges, 2)
        XCTAssertLessThan(Double(raise.charges / 2) * raise.cooldown, 100, "запас кончается за 100 с")
        var requests = 0
        necro.onRaiseRequest = { _ in requests += 1; return 2 }
        for _ in 0..<1000 { necro.updateComponents(deltaTime: 0.1) }
        XCTAssertEqual(requests, raise.charges / 2, "подъёмы по 2 до конца запаса")
        XCTAssertEqual(necro.raisesLeft, 0)
        XCTAssertLessThan(necro.aimWeight, 1, "для прицела важнее обычного врага")
    }

    /// Враг с ледяным следом: удар замедляет, сам к холоду неуязвим
    func testFrostEnemy() {
        let type = EnemyType.dying("iceSlick")
        XCTAssertEqual(type.contactStatus?.kind, .slow)
        XCTAssertEqual(type.contactStatus?.chance, 1)
        let frost = EnemyEntity(type: type, wave: 60, target: player())
        frost.receiveStatus(.slow, duration: 3)
        frost.receiveStatus(.frozen, duration: 3)
        XCTAssertTrue(frost.statuses.active.isEmpty)
        frost.receiveStatus(.burn, duration: 3)
        XCTAssertNotNil(frost.statuses.active[.burn])
    }

    /// На наледи скорость героя догоняет джойстик плавно — он скользит
    func testIceSlickGrip() {
        let hero = player()
        let ice = IceSlickHazard()
        XCTAssertTrue(ice.holds(.zero))
        XCTAssertFalse(ice.holds(CGPoint(x: IceSlickHazard.radius * 1.2, y: 0)))
        let body = SKPhysicsBody(circleOfRadius: 10)
        hero.physicsBody = body
        hero.movement.speed = 300
        hero.movement.input = CGVector(dx: 1, dy: 0)
        hero.movement.grip = IceSlickHazard.grip
        hero.movement.update(deltaTime: 0.1)
        XCTAssertLessThan(body.velocity.dx, 300 * 0.5, "на льду разгон не мгновенный")
        XCTAssertGreaterThan(body.velocity.dx, 0)
        hero.movement.grip = .infinity
        hero.movement.update(deltaTime: 0.016)
        XCTAssertEqual(body.velocity.dx, 300, accuracy: 0.01)
    }

    // MARK: Арт

    func testArtInPlace() {
        for type in [BossType.mechanic(.shield_shout), .mechanic(.wisp_caster)] {
            XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", "boss_\(type.rawValue)"))
            let frames = EnemyAnimatorComponent.frameSet(boss: "\(type.rawValue)")
            XCTAssertEqual(frames?.frames("walk").count, 8, type.rawValue)
            XCTAssertEqual(frames?.frames("attack").count, 4, type.rawValue)
            XCTAssertEqual(EnemyAnimatorComponent.frameSet(boss: "\(type.rawValue)_death")?.frames("death").count,
                           BossDeathScript.script(for: type).timings.count, type.rawValue)
        }
        for type in [EnemyType.dying("split"), .special(.raise), .dying("iceSlick")] {
            XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "enemies", type.art), type.rawValue)
            let frames = EnemyAnimatorComponent.frameSet(enemy: type.art)
            XCTAssertEqual(frames?.frames("walk").count, 8, type.rawValue)
            XCTAssertEqual(frames?.frames("attack").count, 4, type.rawValue)
            XCTAssertEqual(EnemyAnimatorComponent.frameSet(enemy: type.art + "_death")?.frames("death").count, 6,
                           type.rawValue)
            // Статусные кадры — только под статусы, которые на него действуют (ледяному не нужен лёд)
            if type.def.immune.contains(.slow) {
                XCTAssertNil(EnemyAnimatorComponent.frameSet(enemy: type.art + "_ice"), type.rawValue)
            }
        }
    }

    // MARK: Окно для старых игроков

    private func defaults() -> UserDefaults {
        let name = "Version21Tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    /// Свежая установка окна не видит; старое сохранение — окно и копия в запасные ключи
    func testLegacyNoticeOnlyForOldPlayers() {
        let fresh = defaults()
        LegacyNotice.checkAtLaunch(fresh)
        XCTAssertFalse(LegacyNotice.pending)
        XCTAssertNotNil(fresh.object(forKey: LegacyNotice.seenKey))
        fresh.set(Data("{}".utf8), forKey: "zs_ios_progression")
        LegacyNotice.checkAtLaunch(fresh)
        XCTAssertFalse(LegacyNotice.pending, "своё сохранение 2.1 — не старое")

        let old = defaults()
        let blob = Data(#"{"coins":777,"maxWaveReached":40}"#.utf8)
        old.set(blob, forKey: "zs_ios_progression")
        LegacyNotice.checkAtLaunch(old)
        XCTAssertTrue(LegacyNotice.pending)
        XCTAssertEqual(old.data(forKey: LegacyNotice.backupPrefix + "zs_ios_progression"), blob)
        // Не выбрал — окно снова при следующем запуске
        LegacyNotice.checkAtLaunch(old)
        XCTAssertTrue(LegacyNotice.pending)
    }

    /// «Продолжить» — сохранение не трогается, окно больше не показывается
    func testLegacyNoticeKeepPlaying() {
        let old = defaults()
        old.set(Data(#"{"coins":777}"#.utf8), forKey: "zs_ios_progression")
        LegacyNotice.checkAtLaunch(old)
        let coins = ProgressionStore.data.coins
        LegacyNotice.resolve(reset: false, old)
        XCTAssertFalse(LegacyNotice.pending)
        XCTAssertEqual(ProgressionStore.data.coins, coins)
        LegacyNotice.checkAtLaunch(old)
        XCTAssertFalse(LegacyNotice.pending)
    }

    /// Сохранение в духе 2.0.1 (поля из строк бинарника) читается: неизвестные поля не ломают остальное
    func testOld201SaveDecodes() throws {
        let json = #"{"coins":1234,"maxWaveReached":37,"upgradeLevels":{"ballistics":3},"selectedClass":"some_class","#
            + #""classSelected":true,"tutorialComplete":true,"weaponLoadout":["starter_weapon","second_weapon"],"unknownField":[1,2]}"#
        let data = try JSONDecoder().decode(ProgressionData.self, from: Data(json.utf8))
        XCTAssertEqual(data.coins, 1234)
        XCTAssertEqual(data.maxWaveReached, 37)
        XCTAssertEqual(data.upgradeLevels["ballistics"], 3)
        XCTAssertEqual(data.selectedClass, "some_class")
        XCTAssertEqual(data.weaponLoadout, ["starter_weapon", "second_weapon"])
    }

    /// Прогресс 2.0.1 — словарь в UserDefaults, а не JSON (разбор бинарника): переносится в формат 2.1 поле за полем
    func testMigratesDictionarySave() throws {
        let d = defaults()
        let old: [String: Any] = ["coins": 1234, "maxWaveReached": 37, "upgradeLevels": ["ballistics": 3],
                                  "selectedClass": "some_class", "classSelected": true,
                                  "unlockedWeapons": ["starter_weapon", "second_weapon"], "someDate": Date()]
        d.set(old, forKey: "zs_ios_progression")
        LegacyNotice.checkAtLaunch(d)
        XCTAssertTrue(LegacyNotice.pending)
        let raw = try XCTUnwrap(d.data(forKey: "zs_ios_progression"))
        let data = try JSONDecoder().decode(ProgressionData.self, from: raw)
        XCTAssertEqual(data.coins, 1234)
        XCTAssertEqual(data.maxWaveReached, 37)
        XCTAssertEqual(data.upgradeLevels["ballistics"], 3)
        XCTAssertEqual(data.selectedClass, "some_class")
        XCTAssertEqual(data.unlockedWeapons, ["starter_weapon", "second_weapon"])
        XCTAssertNotNil(d.dictionary(forKey: LegacyNotice.backupPrefix + "zs_ios_progression"), "сырой словарь — в запасе")
    }

    /// Сохранения по слотам (номер слота в ключе): берётся текущий слот, рюкзак — тоже его
    func testMigratesCurrentSlot() throws {
        let d = defaults()
        d.set(2, forKey: "zs_ios_current_slot")
        d.set(["coins": 10], forKey: "zs_ios_progression_1")
        d.set(["coins": 999, "maxWaveReached": 55], forKey: "zs_ios_progression_2")
        var inventory = InventoryData()
        inventory.backpack = [ItemGenerator.random(allowed: [.rare])]
        let invRaw = try JSONEncoder().encode(inventory)
        d.set(invRaw, forKey: "zs_ios_inventory_2")
        LegacyNotice.checkAtLaunch(d)
        XCTAssertTrue(LegacyNotice.pending)
        let data = try JSONDecoder().decode(ProgressionData.self, from: try XCTUnwrap(d.data(forKey: "zs_ios_progression")))
        XCTAssertEqual(data.coins, 999)
        XCTAssertEqual(data.maxWaveReached, 55)
        XCTAssertEqual(d.data(forKey: "zs_ios_inventory"), invRaw)
    }

    /// Нечитаемая вещь выпадает одна, а не стирает весь рюкзак
    func testInventoryDecodesLossily() throws {
        var inventory = InventoryData()
        let item = ItemGenerator.random(allowed: [.legendary])
        inventory.backpack = [item]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(inventory)) as? [String: Any])
        var backpack = try XCTUnwrap(json["backpack"] as? [Any])
        backpack.append(["foo": 1])
        json["backpack"] = backpack
        json["equipment"] = ["helmet": ["bar": 2]]
        let decoded = try JSONDecoder().decode(InventoryData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.backpack.map(\.id), [item.id])
        XCTAssertTrue(decoded.equipment.isEmpty)
    }

    /// Окно влезает на малый iPhone, Pro Max и iPad на всех языках: текст не мельче 14 pt, переносится по строкам,
    /// кнопки в кадре и не наезжают на текст
    func testLegacyNoticeFits() {
        let saved = Localization.choice
        defer { Localization.choice = saved }
        for language in Language.allCases {
            Localization.choice = language
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 834, height: 1210)] {
                let overlay = LegacyNoticeOverlay(sceneSize: size)
                let virtual = overlay.sceneSize
                let message = overlay.message.frame
                XCTAssertGreaterThanOrEqual(overlay.message.fontSize, 14)
                XCTAssertLessThanOrEqual(message.width, virtual.width - 40, "\(language) \(size)")
                for button in overlay.children.compactMap({ $0 as? GameButton }) {
                    let frame = button.calculateAccumulatedFrame()
                    XCTAssertGreaterThan(frame.minX, -virtual.width / 2, "\(language) \(size)")
                    XCTAssertLessThan(frame.maxX, virtual.width / 2, "\(language) \(size)")
                    XCTAssertLessThan(frame.maxY, message.minY, "кнопка наезжает на текст: \(language) \(size)")
                    XCTAssertGreaterThan(frame.minY, -virtual.height / 2, "\(language) \(size)")
                }
            }
        }
    }
}
