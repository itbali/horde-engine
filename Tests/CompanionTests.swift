import SpriteKit
import XCTest
@testable import HordeEngine

/// Спутники (`companions.json`): ходят за героем, стреляют долей его урона, носят добычу и растут от убийств.
/// Данные — свои, картинки — из пакета; у игры без спутников бои пропускаются
final class CompanionTests: XCTestCase {
    private var view: SKView!
    private var renderer: SKRenderer!
    private var time: TimeInterval = 1000
    private var progress: ProgressionData!
    private var inventory: InventoryData!
    private var language: Language?

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        inventory = InventoryStore.data
        language = Localization.choice
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        InventoryStore.data = InventoryData()
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        renderer?.scene = nil
        view.presentScene(nil)
        ProgressionStore.data = progress
        InventoryStore.data = inventory
        Localization.choice = language
        super.tearDown()
    }

    // MARK: Данные

    private func pack(_ companion: String, levels: String = "[10, 30]") throws -> CompanionsFile {
        let text = #"{"levels": \#(levels), "companions": [\#(companion)]}"#
        let content = try GameContent { $0 == "companions" ? Data(text.utf8) : AssetStore.packData($0) }
        return try XCTUnwrap(content.companions)
    }

    private func def(_ rest: String) throws -> CompanionDef {
        let sprite = GameContent.current.companions?.companions.first?.sprite ?? "none"
        return try XCTUnwrap(try pack(#"{"id": "c", "name": "Pal", "details": "D", "sprite": "\#(sprite)", "price": 100, \#(rest)}"#).companions.first)
    }

    private let shooter = #""shoot": {"share": 0.5, "sharePerLevel": 0.1, "every": 0.2, "range": 500}"#
    private let carrier = #""collect": {"radius": 300, "radiusPerLevel": 50}"#

    func testMistakesAreErrors() {
        for (rest, levels, why) in [
            (#""price": 1"#, "[10]", "ничего не умеет"),
            (#""price": 1, "shoot": {"share": 0, "every": 1, "range": 300}"#, "[10]", "нулевая сила"),
            (#""price": 1, "shoot": {"share": 0.5, "sharePerLevel": 0.3, "every": 1, "range": 300}"#, "[10, 20]", "сильнее героя на последнем уровне"),
            (#""price": 1, "shoot": {"share": 0.1, "every": 0, "range": 300}"#, "[10]", "без паузы"),
            (#""price": 1, "shoot": {"share": 0.1, "every": 1, "range": 300, "sound": "no_such_sound"}"#, "[10]", "нет звука"),
            (#""price": 1, "collect": {"radius": 10}"#, "[10]", "слишком близко"),
            (#""price": 1, "collect": {"radius": 100, "loot": ["gems"]}"#, "[10]", "неизвестная добыча"),
            (#""price": 1, "collect": {"radius": 100}, "speed": 3"#, "[10]", "незнакомое поле"),
            (#""price": 1, "collect": {"radius": 100}"#, "[30, 10]", "уровни не по порядку"),
            (#""price": -1, "collect": {"radius": 100}"#, "[10]", "отрицательная цена"),
        ] {
            XCTAssertThrowsError(try pack(#"{"id": "c", "name": "N", "details": "D", "sprite": "s", \#(rest)}"#, levels: levels), why)
        }
    }

    func testStrengthGrowsWithLevel() throws {
        let d = try def("\(shooter), \(carrier), \"height\": 40, \"growth\": 0.1")
        XCTAssertEqual(d.share(1), 0.5, accuracy: 0.0001)
        XCTAssertEqual(d.share(3), 0.7, accuracy: 0.0001)
        XCTAssertEqual(d.radius(3), 400)
        XCTAssertEqual(d.height(3), 48, accuracy: 0.001)
    }

    func testBuyChooseAndGrow() throws {
        guard let d = Companions.all.first(where: { ($0.unlockWave ?? 1) > 1 }) ?? Companions.all.first else { throw XCTSkip("в пакете нет спутников") }
        var data = ProgressionData()
        data.maxWaveReached = d.unlockWave ?? 1
        data.coins = d.price - 1
        XCTAssertFalse(Companions.buy(d, &data), "не хватает монеты")
        data.coins = d.price + 5
        if let wave = d.unlockWave, wave > 1 {
            data.maxWaveReached = wave - 1
            XCTAssertFalse(Companions.buy(d, &data), "рано")
            data.maxWaveReached = wave
        }
        XCTAssertNil(Companions.grow(kills: 50, &data), "растёт только тот, кто рядом")
        XCTAssertTrue(Companions.buy(d, &data))
        XCTAssertEqual(data.coins, 5)
        XCTAssertEqual(data.companion, d.id, "купленный сразу с героем")
        XCTAssertFalse(Companions.buy(d, &data), "второй раз не продаётся")
        XCTAssertEqual(data.coins, 5)
        XCTAssertEqual(Companions.current(data)?.level, 1)

        let first = Companions.kills(for: 2)
        XCTAssertNil(Companions.grow(kills: first - 1, &data))
        XCTAssertEqual(Companions.grow(kills: 1, &data), 2)
        XCTAssertEqual(Companions.level(kills: Companions.kills(for: Companions.maxLevel)), Companions.maxLevel)

        let copy = try JSONDecoder().decode(ProgressionData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(copy.companion, d.id)
        XCTAssertEqual(copy.companions, [d.id: first])
        Companions.toggle(d, &data)
        XCTAssertNil(Companions.current(data))
        XCTAssertEqual(data.companions[d.id], first, "дома не забывает, чему научился")
    }

    /// Спутника убрали из пакета (или сохранение другой версии) — игра просто идёт без него
    func testUnknownCompanionIsIgnored() throws {
        ProgressionStore.data.companion = "ghost"
        ProgressionStore.data.companions = ["ghost": 999]
        XCTAssertNil(Companions.current(ProgressionStore.data))
        XCTAssertNil(try start().companion)
    }

    // MARK: Бой

    private func start(daily: DailyChallenge? = nil) throws -> GameScene {
        let scene = GameScene(size: view.bounds.size, startWave: 3, daily: daily, run: RunState())
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        renderer = SKRenderer(device: try XCTUnwrap(MTLCreateSystemDefaultDevice()))
        scene.scaleMode = .aspectFit
        renderer.scene = scene
        scene.size = view.bounds.size
        scene.isPaused = false
        scene.godMode = true
        scene.worldNode.removeAllActions()
        scene.waves.debugHold = true
        time = 1000
        return scene
    }

    private func start(with rest: String, level: Int = 1) throws -> (GameScene, CompanionNode) {
        guard !Companions.all.isEmpty else { throw XCTSkip("в пакете нет спутников") }
        let scene = try start()
        scene.setCompanion(try def(rest), level: level)
        return (scene, try XCTUnwrap(scene.companion))
    }

    private func play(_ scene: GameScene, _ seconds: TimeInterval, until done: () -> Bool = { false }, each: () -> Void = {}) {
        for _ in 0..<Int(seconds * 60) where !done() {
            time += 1.0 / 60
            autoreleasepool { renderer.update(atTime: time) }
            each()
        }
    }

    private func distance(_ a: SKNode, _ b: SKNode) -> CGFloat { hypot(a.position.x - b.position.x, a.position.y - b.position.y) }

    func testChosenCompanionComesAlongButNotToTheDaily() throws {
        guard let d = Companions.all.first else { throw XCTSkip("в пакете нет спутников") }
        ProgressionStore.data.companions = [d.id: Companions.kills(for: 2)]
        ProgressionStore.data.companion = d.id
        let scene = try start()
        XCTAssertEqual(scene.companion?.def.id, d.id)
        XCTAssertEqual(scene.companion?.level, Companions.maxLevel > 1 ? 2 : 1)
        XCTAssertNotNil(scene.companionNote)
        XCTAssertNil(try start(daily: DailyChallenge.today).companion, "в задании дня все равны")
    }

    func testFollowsTheHero() throws {
        let (scene, pal) = try start(with: carrier)
        scene.player.position = CGPoint(x: 700, y: 250)
        play(scene, 4)
        XCTAssertLessThan(distance(pal, scene.player), 130)
        scene.player.position = CGPoint(x: 6000, y: 0)
        play(scene, 0.1)
        XCTAssertLessThan(distance(pal, scene.player), 130, "далеко отстал — сразу рядом")
    }

    func testFetchesLootTheHeroWouldMiss() throws {
        let (scene, _) = try start(with: carrier)
        let at = CGPoint(x: scene.player.position.x + 260, y: scene.player.position.y)
        XCTAssertLessThan(scene.player.stats.pickupRadius, 260)
        let coins = scene.runCoins
        scene.addDrop(DropEntity(kind: .coin(7), position: at))
        scene.addDrop(DropEntity(kind: .coin(7), position: CGPoint(x: at.x + 200, y: at.y)))
        play(scene, 4, until: { scene.runCoins > coins })
        XCTAssertGreaterThan(scene.runCoins, coins)
        XCTAssertEqual(scene.drops.count, 1, "дальше своего радиуса не бегает")
    }

    func testLeavesTheMedkitForLater() throws {
        let (scene, pal) = try start(with: carrier)
        scene.addDrop(DropEntity(kind: .medkit, position: CGPoint(x: scene.player.position.x + 200, y: scene.player.position.y)))
        play(scene, 1)
        XCTAssertNil(pal.errand, "герой здоров")
        XCTAssertEqual(scene.drops.count, 1)
        scene.player.debugSetHP(scene.player.maxHP / 2)
        let hp = scene.player.hp
        play(scene, 2.5, until: { scene.drops.isEmpty })
        XCTAssertTrue(scene.drops.isEmpty)
        XCTAssertGreaterThan(scene.player.hp, hp)
    }

    /// Полный магазин — патроны пусть лежат; но если ящик в этой игре даёт усиление, спутник его принесёт
    func testFetchesAmmoOnlyWhenItGivesSomething() throws {
        let (scene, pal) = try start(with: carrier)
        scene.player.weapon.instantReload()
        let at = CGPoint(x: scene.player.position.x + 200, y: scene.player.position.y)
        scene.ammoDrop = nil
        scene.addDrop(DropEntity(kind: .ammoBox, position: at))
        play(scene, 1)
        XCTAssertNil(pal.errand)
        XCTAssertEqual(scene.drops.count, 1)
        scene.ammoDrop = try JSONDecoder().decode(GameRules.Drops.Ammo.self, from: Data(#"{"gives": "buff", "buff": "defence", "seconds": 5}"#.utf8))
        play(scene, 2.5, until: { scene.drops.isEmpty })
        XCTAssertTrue(scene.player.has(.defence))
    }

    /// Рюкзак полон — вещь остаётся лежать, а спутник не топчется над ней
    func testFullBackpackDoesNotTrapHim() throws {
        let (scene, pal) = try start(with: carrier)
        while InventoryStore.add(ItemGenerator.random()) {}
        scene.addDrop(DropEntity(kind: .item(ItemGenerator.random()), position: CGPoint(x: scene.player.position.x + 220, y: scene.player.position.y)))
        play(scene, 1.5)
        XCTAssertEqual(scene.drops.count, 1)
        XCTAssertNil(pal.errand)
    }

    func testShootsAShareOfTheHerosDamage() throws {
        let (scene, pal) = try start(with: shooter)
        scene.player.weapon.targetProvider = { [] }
        scene.player.weapon.fallbackTargetProvider = { [] }
        var dealt = 0
        ProjectileEntity.onDamageDealt = { dealt += $0 }
        let enemy = EnemyEntity(type: try XCTUnwrap(EnemyType.allCases.first), wave: 60, target: scene.player)
        enemy.position = CGPoint(x: scene.player.position.x - 200, y: scene.player.position.y)
        scene.register(enemy)
        let seconds = 8.0, expected = Double(scene.player.weapon.sustainedDPS) * pal.def.share(1) * seconds
        play(scene, seconds, each: {
            enemy.position = CGPoint(x: scene.player.position.x - 200, y: scene.player.position.y)
            if enemy.isDead { return }
        })
        XCTAssertGreaterThan(dealt, 0)
        if !enemy.isDead {
            XCTAssertEqual(Double(dealt), expected, accuracy: expected * 0.6 + 3, "сила — доля урона героя")
        }
    }

    func testGrowsWithTheHeroAndTheSaveRemembers() throws {
        guard let d = Companions.all.first, Companions.maxLevel > 1 else { throw XCTSkip("в пакете нет растущих спутников") }
        ProgressionStore.data.companions = [d.id: Companions.kills(for: 2) - 3]
        ProgressionStore.data.companion = d.id
        let scene = try start()
        XCTAssertEqual(scene.companion?.level, 1)
        scene.pendingKills = 5
        scene.flushMeta()
        XCTAssertEqual(scene.companion?.level, 2)
        XCTAssertEqual(ProgressionStore.data.companions[d.id], Companions.kills(for: 2) + 2)
    }

    func testGoesDownTheDungeonWithTheHero() throws {
        guard let id = GameContent.current.encounters?.dungeons?.first?.id else { throw XCTSkip("в пакете нет мини-карт") }
        let (scene, pal) = try start(with: carrier)
        scene.enterDungeon(id)
        XCTAssertLessThan(distance(pal, scene.player), 130)
        XCTAssertNotNil(pal.parent)
        scene.leaveDungeon()
        XCTAssertLessThan(distance(pal, scene.player), 130)
    }

    // MARK: Экраны

    /// Вкладка Арсенала: 5 языков, 3 экрана — текст не мельче 8,5 pt и в пределах карточки, вкладки не наезжают друг на друга
    func testArmoryTabFits() throws {
        guard !Companions.all.isEmpty else { throw XCTSkip("в пакете нет спутников") }
        var data = ProgressionData()
        data.coins = 5000
        data.maxWaveReached = 8
        data.companions = [Companions.all[0].id: Companions.kills(for: 3)]
        data.companion = Companions.all[0].id
        ProgressionStore.data = data
        for lang in Language.allCases {
            Localization.choice = lang
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                let scene = ArmoryScene(size: size)
                scene.initialTab = "companions"
                scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
                var cards: [SKNode] = [], tabs: [CGRect] = []
                scene.enumerateChildNodes(withName: "//*") { node, _ in
                    if node.children.contains(where: { ($0 as? SKSpriteNode)?.size.width == 383.5 }) { cards.append(node) }
                    if let button = node as? GameButton, button.hitRect.height == 38, button.hitRect.width > 80 {
                        XCTAssertGreaterThanOrEqual((button.label?.fontSize ?? 0) * (button.label?.xScale ?? 0), 8.5, "\(lang) «\(button.label?.text ?? "")»")
                        tabs.append(button.hitRect.offsetBy(dx: button.position.x, dy: button.position.y))
                    }
                }
                XCTAssertEqual(tabs.count, 5, "\(lang) \(size)")
                for (a, b) in zip(tabs, tabs.dropFirst()) { XCTAssertLessThanOrEqual(a.maxX, b.minX) }
                XCTAssertEqual(cards.count, Companions.all.count)
                for card in cards {
                    let back = card.children.first { ($0 as? SKSpriteNode)?.size.width == 383.5 } as! SKSpriteNode
                    let bounds = CGRect(x: -back.size.width / 2, y: -back.size.height / 2, width: back.size.width, height: back.size.height)
                    let labels = card.children.compactMap { $0 as? SKLabelNode }
                    let buttons = card.children.compactMap { $0 as? GameButton }.map { $0.hitRect.offsetBy(dx: $0.position.x, dy: $0.position.y) }
                    for text in labels {
                        let place = "\(lang) \(size) «\(text.text ?? "")»"
                        XCTAssertGreaterThanOrEqual(text.fontSize * text.xScale, 8.5, place)
                        XCTAssertTrue(bounds.insetBy(dx: -1, dy: 2).contains(text.frame), "\(place) за карточкой")
                        for button in buttons { XCTAssertFalse(button.intersects(text.frame), "\(place) под кнопкой") }
                    }
                }
            }
        }
    }
}
