import SpriteKit
import XCTest
@testable import HordeEngine

/// Развитие класса (18.12.2026): прокачка навыка класса и развилки специализации после 30-й и 100-й волны
final class ClassProgressTests: XCTestCase {
    private var savedProgress = ProgressionData()
    private var savedLanguage: Language?

    override func setUp() {
        super.setUp()
        savedProgress = ProgressionStore.data
        savedLanguage = Localization.choice
    }

    override func tearDown() {
        ProgressionStore.data = savedProgress
        Localization.choice = savedLanguage
        super.tearDown()
    }

    /// Сохранение до развития класса читается: уровней и выбора нет
    func testOldSaveDecodes() throws {
        var old = ProgressionData()
        old.coins = 77
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "skillLevels")
        json.removeValue(forKey: "specChoices")
        let decoded = try JSONDecoder().decode(ProgressionData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.coins, 77)
        XCTAssertTrue(decoded.skillLevels.isEmpty)
        XCTAssertTrue(decoded.specChoices.isEmpty)
    }

    func testForksUnlockAfterWave30And100() {
        var data = ProgressionData()
        data.maxWaveReached = 30
        XCTAssertFalse(ClassSpecs.isUnlocked(tier: 30, data))
        XCTAssertTrue(ClassSpecs.isUnlocked(tier: 30, data, completedWave: 30), "сразу после босса 30-й")
        data.maxWaveReached = 31
        XCTAssertTrue(ClassSpecs.isUnlocked(tier: 30, data))
        XCTAssertFalse(ClassSpecs.isUnlocked(tier: 100, data))
        XCTAssertEqual(ClassSpecs.pendingTiers(.slammer, data), [30])
        // Престиж сбросил волны, но сотая уже пройдена — открыты обе; 100-я ждёт выбора 30-й (растёт из неё)
        data.maxWaveReached = 1
        data.prestige = 1
        XCTAssertEqual(ClassSpecs.pendingTiers(.slammer, data), [30])
        XCTAssertTrue(ClassSpecs.choose(PlayerClass.slammer.roots()[0], &data))
        XCTAssertEqual(ClassSpecs.pendingTiers(.slammer, data), [100])
        XCTAssertEqual(ClassSpecs.pendingTiers(nil, data), [])
    }

    /// Дерево: на 100-й — две своих у каждой ветки 30-й; смена 30-й не теряет прежний выбор 100-й;
    /// чужая ветка бонуса не даёт; сохранение до дерева («<класс>_100» без ветки) читается
    func testTreeStorage() {
        var data = ProgressionData()
        data.maxWaveReached = 150
        data.coins = 100_000
        let fighter = PlayerClass.slammer
        let rootA = fighter.roots()[0], rootB = fighter.roots()[1]
        let branchA = fighter.branches(0)[0], branchB = fighter.branches(1)[0]
        XCTAssertEqual(ClassSpecs.options(fighter, tier: 100, data), [], "без 30-й вариантов нет")
        XCTAssertFalse(ClassSpecs.choose(branchA, &data), "100-я без 30-й")
        XCTAssertTrue(ClassSpecs.choose(rootA, &data))
        XCTAssertEqual(ClassSpecs.options(fighter, tier: 100, data), fighter.branches(0))
        XCTAssertFalse(ClassSpecs.choose(branchB, &data), "ветка второй развилки первой недоступна")
        let coins = data.coins
        XCTAssertTrue(ClassSpecs.choose(branchA, &data))
        XCTAssertEqual(data.coins, coins, "первый выбор 100-й — даром")
        XCTAssertEqual(ClassSpecs.bonus(fighter, data), rootA.stats + branchA.stats)
        XCTAssertEqual(ClassSpecs.skillMod(fighter, data), rootA.skill + branchA.skill)
        // Смена 30-й: 100-я — ветки второй развилки, своя первая даром; прежняя 100-я больше не действует
        XCTAssertTrue(ClassSpecs.choose(rootB, &data))
        XCTAssertNil(ClassSpecs.chosen(fighter, tier: 100, data))
        XCTAssertEqual(ClassSpecs.bonus(fighter, data), rootB.stats)
        XCTAssertEqual(ClassSpecs.pendingTiers(fighter, data), [100])
        let before = data.coins
        XCTAssertTrue(ClassSpecs.choose(branchB, &data))
        XCTAssertEqual(data.coins, before)
        // Назад к первой развилке — прежняя 100-я на месте
        XCTAssertTrue(ClassSpecs.choose(rootA, &data))
        XCTAssertEqual(ClassSpecs.chosen(fighter, tier: 100, data), branchA)

        // Сохранение до дерева: «<класс>_100» без ветки годно, только если растёт из выбранной 30-й
        let builder = PlayerClass.builder
        var legacy = ProgressionData()
        legacy.maxWaveReached = 150
        legacy.specChoices = ["\(fighter.rawValue)_30": rootA.id, "\(fighter.rawValue)_100": branchA.id,
                              "\(builder.rawValue)_30": builder.roots()[1].id, "\(builder.rawValue)_100": builder.branches(0)[0].id]
        XCTAssertEqual(ClassSpecs.chosen(fighter, tier: 100, legacy), branchA)
        XCTAssertNil(ClassSpecs.chosen(builder, tier: 100, legacy), "ветка 100-й растёт из первой 30-й, а выбрана вторая")
        XCTAssertEqual(ClassSpecs.bonus(builder, legacy), builder.roots()[1].stats)
        XCTAssertEqual(ClassSpecs.pendingTiers(builder, legacy), [100])
    }

    /// Изменения навыка на всех 12 путях: складываются, а числа на карточке навыка — в разумных пределах
    func testSkillModsOnAllPaths() {
        for parent in ClassSpecs.all where parent.tier == 30 {
            for child in ClassSpecs.children(of: parent) {
                var data = ProgressionData()
                data.maxWaveReached = 150
                XCTAssertTrue(ClassSpecs.choose(parent, &data))
                XCTAssertTrue(ClassSpecs.choose(child, &data))
                let mod = ClassSpecs.skillMod(parent.playerClass, data)
                XCTAssertNotEqual(mod, SkillMod(), "\(parent.id)/\(child.id)")
                XCTAssertNotEqual(mod, parent.skill, "\(child.id) ничего не меняет в навыке")
                for skill in ClassSkillUpgrade.skills(for: parent.playerClass) {
                    for level in [0, ClassSkillUpgrade.maxLevel] {
                        XCTAssertFalse(ClassSkillUpgrade.summary(skill.id, level: level, mod: mod).isEmpty)
                    }
                }
                let slam = ClassSkillUpgrade.slam(ClassSkillUpgrade.maxLevel)
                XCTAssertLessThanOrEqual(CGFloat(slam.damage) * (1 + mod.slamDamage), 130, "удар на 5-м уровне")
                XCTAssertLessThanOrEqual(mod.mineRearm, 2)
            }
        }
        // Путь к мине, которая морозит: мина взводится дважды и морозит
        let trapper = ClassSpec.with("мина морозит") { $0.skill.mineFreeze > 0 }
        let trap = ClassSpecs.named(trapper.parent!)!.skill + trapper.skill
        XCTAssertEqual(trap.mineRearm, 2)
        XCTAssertEqual(trap.mineFreeze, 2)
    }

    func testChooseIsFreeFirstThenCostsCoins() {
        var data = ProgressionData()
        data.maxWaveReached = 40
        data.coins = 2000
        let fighter = PlayerClass.slammer
        let rootB = fighter.roots()[1], rootA = fighter.roots()[0]
        XCTAssertFalse(ClassSpecs.choose(fighter.branches(0)[0], &data), "100-я ещё закрыта")
        XCTAssertTrue(ClassSpecs.choose(rootB, &data))
        XCTAssertEqual(data.coins, 2000)
        XCTAssertEqual(ClassSpecs.chosen(fighter, tier: 30, data), rootB)
        XCTAssertFalse(ClassSpecs.choose(rootB, &data), "та же — ничего")
        XCTAssertTrue(ClassSpecs.choose(rootA, &data))
        XCTAssertEqual(data.coins, 2000 - ClassSpecs.respecCost(tier: 30))
        XCTAssertFalse(ClassSpecs.choose(rootB, &data), "на вторую смену монет нет")
        XCTAssertEqual(ClassSpecs.chosen(fighter, tier: 30, data), rootA)
        // Выбор чужого класса бонуса не даёт
        XCTAssertEqual(ClassSpecs.bonus(.builder, data), .zero)
        XCTAssertEqual(ClassSpecs.bonus(fighter, data), rootA.stats)
    }

    /// По два варианта на 30-й у каждого класса и по два на 100-й у каждой ветки (6 на класс); сила — как у бонусов
    /// сета (30-я) и выше (100-я)
    func testSpecsShapeAndPower() {
        XCTAssertEqual(ClassSpecs.all.count, PlayerClass.allCases.count * 6)
        for playerClass in PlayerClass.allCases {
            let roots = ClassSpecs.options(playerClass, tier: 30)
            XCTAssertEqual(roots.count, 2, "\(playerClass)")
            for spec in roots + roots.flatMap(ClassSpecs.children(of:)) {
                let range: ClosedRange<Double> = spec.tier == 30 ? 24...31 : 37...47
                XCTAssertTrue(range.contains(spec.stats.power), "\(spec.id): \(spec.stats.power)")
                XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "classes", spec.icon), spec.icon)
                XCTAssertEqual(spec.playerClass, playerClass)
            }
            for root in roots { XCTAssertEqual(ClassSpecs.children(of: root).count, 2, root.id) }
        }
        XCTAssertEqual(Set(ClassSpecs.all.map(\.id)).count, ClassSpecs.all.count)
    }

    /// Специализация доходит до героя; на 100-й ветка, укорачивающая рывок, с сетом рывка не ломает нижний предел
    func testSpecReachesPlayerStats() {
        let crit = ClassSpec.with("крит на 30-й") { $0.tier == 30 && $0.stats.critChance > 0 }
        let base = PlayerStatsBuilder.build(playerClass: crit.playerClass, upgrades: [:], equipped: [], prestige: 0,
                                            classKills: [:], specs: .zero)
        let marksman = PlayerStatsBuilder.build(playerClass: crit.playerClass, upgrades: [:], equipped: [], prestige: 0,
                                                classKills: [:], specs: crit.stats)
        XCTAssertEqual(marksman.critChance - base.critChance, CGFloat(crit.stats.critChance), accuracy: 0.001)
        let gear = [ItemType.boots, .helmet].map { ItemGenerator.make(from: EquipmentSetDef.dash.piece($0), modifier: 1.15) }
        let dash = ClassSpec.with("рывок короче") { $0.stats.dashCooldown < 0 }
        let fast = PlayerStatsBuilder.build(playerClass: dash.playerClass, upgrades: ["endurance": 5], equipped: gear,
                                            prestige: 0, classKills: [:], specs: dash.stats)
        XCTAssertGreaterThanOrEqual(fast.dashCooldown, PlayerStats.minDashCooldown)
    }

    /// Урон в секунду с винтовкой (магазин, перезарядка, криты) — специализации против своего класса без неё,
    /// голым и в сборке на криты (прокачка крита, мастерство 3, три вещи берсерка). Линейные веса силы
    /// недооценили криты берсерка (×1,41 против ×1,30 у сета солдата) — здесь считаем по формуле игры
    func testSpecDamagePerSecond() {
        func dps(_ s: PlayerStats) -> Double {
            let w = WeaponType.rifleLike.stats
            let mag = (Double(w.magazine) * Double(s.magazineMult)).rounded()
            let cycle = mag * w.fireInterval / Double(s.fireRateMult) + w.reload / Double(s.reloadMult)
            return mag / cycle * Double(w.damage) * Double(s.damageMult) * (1 + Double(s.critChance * s.critDamage))
        }
        let critSet = PackPick.first("сет на крит", in: EquipmentSets.all) { $0.bonuses.contains { $0.stats.critChance > 0 } }
        let berserker = critSet.pieces.prefix(3).map { ItemGenerator.make(from: $0, modifier: 1) }
        let kills = Dictionary(uniqueKeysWithValues: PlayerClass.allCases.map { ($0.rawValue, 300) })
        let builds: [(String, [String: Int], [GameItem], [String: Int])] = [
            ("plain", [:], [], [:]),
            ("crit", ["crit_chance": 5, "crit_damage": 10], berserker, kills),
        ]
        var report: [String] = []
        for (name, upgrades, gear, kills) in builds {
            for playerClass in PlayerClass.allCases {
                func stats(_ spec: ItemStats) -> PlayerStats {
                    PlayerStatsBuilder.build(playerClass: playerClass, upgrades: upgrades, equipped: gear, prestige: 0,
                                             classKills: kills, specs: spec)
                }
                let base = dps(stats(.zero))
                for spec in ClassSpecs.all where spec.playerClass == playerClass {
                    let ratio = dps(stats(spec.stats)) / base
                    report.append(String(format: "%@ %@ %.3f", name, spec.id, ratio))
                    // Ни одна специализация не умножает урон больше, чем сет-бонус, урезанный у берсерка
                    XCTAssertLessThanOrEqual(ratio, spec.tier == 30 ? 1.33 : 1.4, "\(name) \(spec.id)")
                }
                // Пути 30-я + 100-я: ни один не уходит далеко вперёд остальных
                for parent in ClassSpecs.all where parent.playerClass == playerClass && parent.tier == 30 {
                    for child in ClassSpecs.children(of: parent) {
                        let ratio = dps(stats(parent.stats + child.stats)) / base
                        report.append(String(format: "%@ %@+%@ %.3f", name, parent.id, child.id, ratio))
                        XCTAssertLessThanOrEqual(ratio, 1.6, "\(name) \(parent.id)+\(child.id)")
                    }
                }
            }
        }
        print("SPECDPS\n" + report.joined(separator: "\n"))
    }

    func testSkillUpgradeCostsAndEffects() {
        XCTAssertEqual((0..<ClassSkillUpgrade.maxLevel).map(ClassSkillUpgrade.cost(atLevel:)), [400, 800, 1600, 3200, 6400])
        for playerClass in PlayerClass.allCases {
            let skills = ClassSkillUpgrade.skills(for: playerClass)
            XCTAssertFalse(skills.isEmpty, "\(playerClass)")
            for skill in skills {
                for level in 1...ClassSkillUpgrade.maxLevel {
                    XCTAssertFalse(ClassSkillUpgrade.summary(skill.id, level: level).isEmpty, skill.id)
                }
            }
        }
        XCTAssertEqual(ClassSkillUpgrade.slam(0).damage, 2, "нулевой уровень — как было")
        XCTAssertEqual(ClassSkillUpgrade.cloud(0).duration, 15)
        XCTAssertEqual(ClassSkillUpgrade.mine(5).damage, 2.25, accuracy: 0.001)
        var data = ProgressionData()
        data.skillLevels["ground_slam"] = 9
        XCTAssertEqual(ClassSkillUpgrade.level("ground_slam", data), ClassSkillUpgrade.maxLevel, "не выше пятого")
    }

    /// Вкладка CLASS читается на 5 языках и 3 экранах: текст не мельче 8,5 pt и не выходит за карточку
    func testClassTabFits() {
        var data = ProgressionData()
        data.selectedClass = PlayerClass.builder.rawValue
        data.classSelected = true
        data.maxWaveReached = 120
        data.coins = 3000
        data.skillLevels = ["trap_mine": 2]
        // У класса мины выбрана первая развилка 30-й, у остальных — вторая
        for playerClass in PlayerClass.allCases {
            let spec = playerClass.roots()[playerClass == .builder ? 0 : 1]
            data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id
        }
        for playerClass in PlayerClass.allCases {
            data.selectedClass = playerClass.rawValue
            ProgressionStore.data = data
            for lang in Language.allCases {
                Localization.choice = lang
                for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                    let scene = ArmoryScene(size: size)
                    scene.initialTab = "class"
                    scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
                    var cards: [SKNode] = []
                    scene.enumerateChildNodes(withName: "//*") { node, _ in
                        if node.children.contains(where: { ($0 as? SKSpriteNode)?.size.width == 383.5 }) { cards.append(node) }
                    }
                    XCTAssertGreaterThanOrEqual(cards.count, 5, "\(playerClass) \(lang) \(size)")
                    for card in cards {
                        let back = card.children.first { ($0 as? SKSpriteNode)?.size.width == 383.5 } as! SKSpriteNode
                        let bounds = CGRect(x: card.position.x - back.size.width / 2, y: card.position.y - back.size.height / 2,
                                            width: back.size.width, height: back.size.height)
                        for case let text as SKLabelNode in card.children {
                            let where_ = "\(playerClass) \(lang) \(size) «\(text.text ?? "")»"
                            XCTAssertGreaterThanOrEqual(text.fontSize * text.xScale, 8.5, where_)
                            let frame = text.frame.offsetBy(dx: card.position.x, dy: card.position.y)
                            XCTAssertTrue(frame.minX >= bounds.minX - 1 && frame.maxX <= bounds.maxX + 1, "\(where_) за карточкой")
                            XCTAssertTrue(frame.minY >= bounds.minY + 2 && frame.maxY <= bounds.maxY - 2, "\(where_) выше или ниже карточки")
                        }
                    }
                }
            }
        }
    }

    /// Окно развилки в бою: на 5 языках и 3 экранах карточки на экране, текст не мельче 8,5 pt
    func testSpecChoiceOverlayFits() {
        for lang in Language.allCases {
            Localization.choice = lang
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                for playerClass in PlayerClass.allCases {
                    // 30-я и обе ветки 100-й
                    let roots = ClassSpecs.options(playerClass, tier: 30)
                    for (tier, options) in [(30, roots)] + roots.map({ (100, ClassSpecs.children(of: $0)) }) {
                        let overlay = SpecChoiceOverlay(sceneSize: size, options: options, tier: tier)
                        let half = CGSize(width: overlay.sceneSize.width / 2, height: overlay.sceneSize.height / 2)
                        overlay.enumerateChildNodes(withName: "//*") { node, _ in
                            guard let text = node as? SKLabelNode, let t = text.text, !t.isEmpty else { return }
                            var scale = text.xScale
                            var parent = text.parent
                            while let p = parent, p !== overlay { scale *= p.xScale; parent = p.parent }
                            XCTAssertGreaterThanOrEqual(text.fontSize * scale, 8.5, "\(lang) \(size) «\(t)»")
                            let f = overlay.convert(text.frame, from: text.parent!)
                            XCTAssertTrue(abs(f.midX) <= half.width && abs(f.midY) <= half.height, "\(lang) \(size) «\(t)» за экраном")
                        }
                    }
                }
            }
        }
    }
}

private extension SKNode {
    func convert(_ rect: CGRect, from node: SKNode) -> CGRect {
        let a = convert(rect.origin, from: node)
        let b = convert(CGPoint(x: rect.maxX, y: rect.maxY), from: node)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}
