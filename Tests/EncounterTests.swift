import SpriteKit
import XCTest
@testable import HordeEngine

/// Задачи посреди волны, гости и тайники (`encounters.json`). Данные — свои; картинки — первой встречи пакета, поэтому у игры без
/// этого файла проверки на сцене пропускаются
class EncounterTests: XCTestCase {
    // MARK: Файл

    private func pack(_ encounters: String?) throws -> GameContent {
        try GameContent { name in name == "encounters" ? encounters.map { Data($0.utf8) } : AssetStore.packData(name) }
    }

    private func file(_ kinds: String, first: Int = 1, chance: Double = 1) -> String {
        #"{"first": \#(first), "chance": \#(chance), "kinds": [\#(kinds)]}"#
    }

    private func kind(_ kind: String, _ rest: String, id: String = "a") -> String {
        #"{"id": "\#(id)", "kind": "\#(kind)", "title": "T", "details": "D", "icon": "coins", "sprite": "s", \#(rest)}"#
    }

    private let trial = #""seconds": 10, "count": 2, "reward": {"coins": 5}"#

    func testNoFileMeansNoEncounters() throws {
        let none = try pack(nil)
        XCTAssertNil(none.encounters)
        XCTAssertNil(Encounters.pick(wave: 10, map: "x", seed: 1, file: nil))
        XCTAssertEqual(none.windows.map(\.id), none.events?.events.map(\.id) ?? [])
    }

    func testMistakesAreErrors() {
        let raiders = #""raiders": {"every": 1, "cap": 3}"#, choice = #"{"title": "Buy", "cost": {"coins": 5}, "outcomes": [{"reward": {"heal": 1}}]}"#
        let bad: [(String, String)] = [
            ("опечатка в поле", kind("trial", trial + #", "secconds": 3"#)),
            ("опечатка в награде", kind("trial", #""seconds": 10, "count": 2, "reward": {"coin": 5}"#)),
            ("нет такого вида", kind("dance", trial)),
            ("нет прочности", kind("defend", #""seconds": 10, "reward": {"coins": 5}, \#(raiders)"#)),
            ("поле не того вида", kind("trial", trial + #", "distance": 50"#)),
            ("пустая награда", kind("trial", #""seconds": 10, "count": 2, "reward": {}"#)),
            ("срок 0", kind("trial", #""seconds": 0, "count": 2, "reward": {"coins": 5}"#)),
            ("элиты больше всех", kind("trial", trial + #", "elites": 3"#)),
            ("гнёзд слишком много", kind("nests", #""seconds": 10, "hp": 5, "count": 9, "reward": {"coins": 5}, \#(raiders)"#)),
            ("нет такой карты", kind("trial", trial + #", "maps": ["nowhere"]"#)),
            ("нет такого усиления", kind("trial", #""seconds": 10, "count": 2, "reward": {"perk": "nothing"}"#)),
            ("торговцу нечем торговать", kind("merchant", #""choices": [{"title": "Bye"}]"#)),
            ("засада из никого", kind("merchant", #""choices": [{"title": "Go", "outcomes": [{"ambush": {"enemy": "nobody", "count": 3}}]}]"#)),
            ("два одинаковых id", kind("trial", trial) + "," + kind("trial", trial)),
        ]
        for (why, json) in bad { XCTAssertThrowsError(try pack(file(json)), why) }
        XCTAssertThrowsError(try pack(file(kind("trial", trial), chance: 2)))
        if let event = GameContent.current.events?.events.first {
            XCTAssertThrowsError(try pack(file(kind("merchant", #""choices": [\#(choice)]"#, id: event.id))), "id гостя занят событием: проклятие не найти")
        }
        XCTAssertNoThrow(try pack(file([kind("trial", trial, id: "a"), kind("merchant", #""choices": [\#(choice)]"#, id: "b"),
                                        kind("escort", #""seconds": 10, "hp": 5, "distance": 100, "reward": {"coins": 5}"#, id: "c")].joined(separator: ","))))
    }

    // MARK: Выбор и дорога

    func testPickDependsOnlyOnSeedWaveAndMap() throws {
        let map = GameContent.current.biomes.biomes[0].name
        let rules = try pack(file([kind("trial", trial + #", "weight": 3"#, id: "often"), kind("trial", trial, id: "rare"),
                                   kind("trial", trial + #", "minWave": 90"#, id: "late"), kind("trial", trial + #", "maps": ["\#(map)"], "weight": 0"#, id: "never")]
            .joined(separator: ","), first: 3, chance: 0.5)).encounters
        var seen: [String: Int] = [:]
        for seed in 0..<600 as Range<UInt64> {
            XCTAssertNil(Encounters.pick(wave: 2, map: map, seed: seed, file: rules))
            let id = Encounters.pick(wave: 7, map: map, seed: seed, file: rules)?.id
            XCTAssertEqual(id, Encounters.pick(wave: 7, map: map, seed: seed, file: rules)?.id)
            seen[id ?? "нет", default: 0] += 1
        }
        XCTAssertEqual(Double(seen["нет"] ?? 0) / 600, 0.5, accuracy: 0.08)
        XCTAssertEqual(Double(seen["often"] ?? 0) / Double(seen["rare"] ?? 1), 3, accuracy: 1.2)
        XCTAssertNil(seen["late"])
        XCTAssertNil(seen["never"])
    }

    func testCartGoesRoundAndComesBackToItsCourse() {
        XCTAssertEqual(Encounters.turn(course: 0.3, heading: 0.3) { _ in false }, 0.3, accuracy: 0.001)
        // Прямо занято — ближайший свободный поворот, и не в другую сторону от уже начатого
        func wall(_ a: CGFloat) -> Bool { cos(a) > 0.8 }
        let left = Encounters.turn(course: 0, heading: 0.8, blocked: wall)
        XCTAssertGreaterThan(sin(left), 0)
        XCTAssertLessThan(sin(Encounters.turn(course: 0, heading: -0.8, blocked: wall)), 0)
        XCTAssertFalse(wall(left))
        XCTAssertEqual(Encounters.turn(course: 1, heading: 2) { _ in true }, 1, accuracy: 0.001, "заперта — едет прямо, а не стоит")
    }

    // MARK: Удары по точке

    private func sprite() throws -> String {
        guard let sprite = GameContent.current.encounters?.kinds.first?.sprite else { throw XCTSkip("в пакете нет encounters.json") }
        return sprite
    }

    func testRaidersHitTheObjectiveAndOthersPassBy() throws {
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)
        hero.position = CGPoint(x: 2000, y: 0)
        let well = EncounterNode(sprite: try sprite(), height: 80, maxHP: 10_000)
        let parent = SKNode()
        parent.addChild(well)
        Siege.objective = well
        defer { Siege.clear() }
        let type = PackPick.first("обычный враг", in: EnemyType.allCases) { $0.def.special == nil && !$0.stats.explodesOnAttack && !$0.stats.isEthereal }
        let edge = well.sprite.size.width * 0.35
        func strike(at x: CGFloat, raids: Bool) -> Int {
            let enemy = EnemyEntity(type: type, target: hero)
            enemy.position = CGPoint(x: x, y: 0)
            if raids { enemy.component(ofType: ChaseComponent.self)?.target = well }
            let before = well.hp
            enemy.component(ofType: MeleeAttackComponent.self)?.update(deltaTime: 0.1)
            return before - well.hp
        }
        let reach = type.stats.attackRange
        XCTAssertGreaterThan(strike(at: edge + reach * 0.9, raids: true), 0)
        XCTAssertEqual(strike(at: edge + reach * 0.9, raids: false), 0, "идёт к герою мимо — не трогает")
        XCTAssertGreaterThan(strike(at: edge + reach * 0.2, raids: false), 0, "задел по дороге — бьёт")
        XCTAssertEqual(strike(at: edge + reach * 2, raids: true), 0)
        XCTAssertEqual(hero.hp, hero.maxHP)

        var broken = 0
        well.onBroken = { broken += 1 }
        well.receiveHit(20_000)
        well.receiveHit(5)
        XCTAssertEqual(broken, 1)
        XCTAssertTrue(well.isBroken && well.parent == nil && well.physicsBody == nil)
        XCTAssertEqual(strike(at: edge, raids: true), 0)
    }

    // MARK: Сцена: настоящий бой без экрана

    private var view: SKView!
    private var renderer: SKRenderer!
    private var time: TimeInterval = 0
    private var progress: ProgressionData!
    private var bag: InventoryData!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        bag = InventoryStore.data
        InventoryStore.reset()
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        renderer?.scene = nil
        renderer = nil
        view.presentScene(nil)
        view = nil
        Siege.clear()
        RunSaveStore.clear()
        ProgressionStore.data = progress
        InventoryStore.data = bag
        super.tearDown()
    }

    /// Сцена на волне без боссов; обычные враги стоят, чтобы не мешали считать
    private func start(wave: Int = 3, quiet: Bool = true, run: RunState = RunState()) throws -> GameScene {
        let scene = GameScene(size: view.bounds.size, startWave: wave, run: run)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        renderer = SKRenderer(device: try XCTUnwrap(MTLCreateSystemDefaultDevice()))
        scene.scaleMode = .aspectFit
        renderer.scene = scene
        scene.size = view.bounds.size
        scene.isPaused = false
        scene.godMode = true
        // Своя встреча — только та, что в тесте
        scene.worldNode.removeAllActions()
        scene.waves.debugHold = quiet
        time = 1000
        return scene
    }

    private func play(_ scene: GameScene, _ seconds: TimeInterval, until done: () -> Bool = { false }, each: () -> Void = {}) {
        for _ in 0..<Int(seconds * 60) where !done() {
            time += 1.0 / 60
            autoreleasepool { renderer.update(atTime: time) }
            each()
        }
    }

    private func def(_ kind: String, _ rest: String) throws -> EncounterDef {
        let json = #"{"id": "t", "kind": "\#(kind)", "title": "Task", "details": "Do it", "icon": "coins", "sprite": "\#(try sprite())", \#(rest)}"#
        return try JSONDecoder().decode(EncounterDef.self, from: Data(json.utf8))
    }

    func testDefendIsWonByHoldingOut() throws {
        let scene = try start()
        scene.startEncounter(try def("defend", #""seconds": 6, "hp": 1000000, "raiders": {"every": 0.5, "cap": 4}, "reward": {"coins": 50}"#))
        let e = try XCTUnwrap(scene.encounter), node = try XCTUnwrap(e.node)
        XCTAssertEqual(e.stage, .waiting)
        XCTAssertFalse(e.holdsWave, "пока герой не подошёл, волну не держит")
        XCTAssertNil(scene.taskLine)
        XCTAssertEqual(scene.encounterMarkers.count, 1)
        scene.player.position = CGPoint(x: node.position.x + 100, y: node.position.y)
        play(scene, 0.1)
        XCTAssertEqual(e.stage, .running)
        XCTAssertTrue(e.holdsWave)
        XCTAssertEqual(scene.run.encounterWave, 3)
        XCTAssertTrue(try XCTUnwrap(scene.taskLine).text.contains(L("Task")))
        XCTAssertTrue(scene.runNotes.contains { $0.now && $0.title == L("Task") })

        let coins = ProgressionStore.data.coins, killed = scene.waves.killed
        var raiders = 0
        play(scene, 9, until: { scene.encounter == nil }) { raiders = max(raiders, e.foes.count) }
        XCTAssertNil(scene.encounter, "срок вышел — задача кончилась")
        XCTAssertGreaterThan(raiders, 0)
        XCTAssertLessThan(node.hp, node.maxHP, "налётчики дошли и били точку")
        XCTAssertGreaterThanOrEqual(ProgressionStore.data.coins - coins, 50)
        XCTAssertEqual(scene.waves.killed, killed, "налётчики не из счёта волны")
        XCTAssertNil(Siege.objective)
        for foe in scene.enemies { XCTAssertTrue(foe.component(ofType: ChaseComponent.self)?.target === scene.player, "дальше — за героем") }
    }

    func testDefendIsLostWithThePoint() throws {
        let scene = try start()
        scene.startEncounter(try def("defend", #""seconds": 60, "hp": 1, "raiders": {"every": 0.3, "cap": 6}, "reward": {"perk": "\#(RunPerk.allCases[0].rawValue)"}"#))
        let node = try XCTUnwrap(scene.encounter?.node)
        scene.player.position = CGPoint(x: node.position.x + 120, y: node.position.y)
        play(scene, 25, until: { scene.encounter == nil })
        XCTAssertNil(scene.encounter)
        XCTAssertTrue(node.isBroken)
        XCTAssertTrue(scene.run.perks.isEmpty, "без награды")
    }

    func testCartRollsOnlyBesideTheHero() throws {
        let scene = try start()
        scene.startEncounter(try def("escort", #""seconds": 40, "hp": 1000000, "distance": 240, "speed": 60, "reward": {"coins": 10}"#))
        let e = try XCTUnwrap(scene.encounter), cart = try XCTUnwrap(e.node)
        scene.player.position = cart.position
        play(scene, 1)
        XCTAssertGreaterThan(e.travelled, 30)
        scene.player.position = CGPoint(x: cart.position.x + 900, y: cart.position.y)
        let at = cart.position
        play(scene, 1)
        XCTAssertEqual(cart.position, at, "герой ушёл — повозка ждёт")
        play(scene, 12, until: { scene.encounter == nil }) { scene.player.position = CGPoint(x: cart.position.x, y: cart.position.y - 60) }
        XCTAssertNil(scene.encounter)
        XCTAssertGreaterThanOrEqual(e.travelled, 240)
    }

    func testNestsAreTargetsAndKeepTheWaveOpen() throws {
        let scene = try start(quiet: false)
        scene.startEncounter(try def("nests", #""seconds": 30, "hp": 9000, "count": 2, "raiders": {"every": 1, "cap": 4}, "reward": {"coins": 10}"#))
        let e = try XCTUnwrap(scene.encounter)
        XCTAssertEqual(e.stage, .running)
        XCTAssertEqual(e.nests.count, 2)
        XCTAssertEqual(scene.allTargets.filter { $0 is EncounterNode }.count, 2)
        scene.waves.skipSpawning()
        play(scene, 3, each: { scene.enemies.filter { !$0.isExtra }.forEach { $0.receiveDamage(99_999, isCrit: false) } })
        XCTAssertEqual(scene.waves.phase, .spawning, "врагов волны нет, но гнёзда целы")
        XCTAssertFalse(e.foes.isEmpty)
        XCTAssertTrue(e.foes.allSatisfy { $0.isExtra && $0.isMinion })
        for nest in e.nests { nest.receiveDamage(99_999, isCrit: false) }
        play(scene, 0.1)
        XCTAssertNil(scene.encounter)
        play(scene, 3, until: { scene.waves.phase != .spawning }) { scene.enemies.forEach { $0.receiveDamage(99_999, isCrit: false) } }
        XCTAssertNotEqual(scene.waves.phase, .spawning, "волна закрылась")
    }

    func testTaskNeverHangsTheWave() throws {
        let scene = try start()
        scene.startEncounter(try def("nests", #""seconds": 2, "hp": 1000000, "count": 1, "raiders": {"every": 1, "cap": 2}, "reward": {"coins": 1000}"#))
        let coins = scene.runCoins
        play(scene, 3, each: { scene.player.position = CGPoint(x: 5000, y: 0) })
        XCTAssertNil(scene.encounter, "не успел — задача кончилась сама")
        XCTAssertLessThan(scene.runCoins - coins, 1000)
    }

    func testTrialStartsInTheRingAndEndsWithTheGuards() throws {
        let scene = try start()
        scene.startEncounter(try def("trial", #""seconds": 30, "count": 4, "elites": 1, "reward": {"item": "rare"}"#))
        let e = try XCTUnwrap(scene.encounter), chest = try XCTUnwrap(e.node)
        play(scene, 1)
        XCTAssertEqual(e.stage, .waiting)
        scene.player.position = CGPoint(x: chest.position.x + 60, y: chest.position.y)
        play(scene, 0.3)
        XCTAssertEqual(e.stage, .waiting, "мимо пробежал — не считается")
        // До первого же кадра испытания: дальше герой сам начнёт убивать стражу
        play(scene, 0.8, until: { e.stage == .running })
        XCTAssertEqual(e.stage, .running)
        XCTAssertEqual(e.foes.count, 4)
        XCTAssertEqual(e.foes.filter(\.isElite).count, 1)
        XCTAssertTrue(e.foes.allSatisfy { $0.isExtra && !$0.isMinion })
        let items = InventoryStore.data.backpack.count
        play(scene, 3, until: { scene.encounter == nil }) { e.foes.forEach { $0.receiveDamage(99_999, isCrit: false) } }
        XCTAssertNil(scene.encounter)
        XCTAssertGreaterThan(InventoryStore.data.backpack.count + scene.drops.count, items)
    }

    func testMerchantDealsOnceAndWaitsAfterRefusal() throws {
        let scene = try start()
        ProgressionStore.data.coins = 500
        scene.startEncounter(try def("merchant", #""choices": [{"title": "Buy", "cost": {"coins": 100}, "outcomes": [{"reward": {"coins": 1}}]}]"#))
        let trader = try XCTUnwrap(scene.encounter?.node)
        func visit() throws -> EventOverlay {
            scene.player.position = CGPoint(x: trader.position.x + 70, y: trader.position.y)
            play(scene, 2, until: { scene.overlay != nil })
            return try XCTUnwrap(scene.overlay as? EventOverlay)
        }
        try visit().onDecline?()
        XCTAssertNil(scene.run.encounterWave, "отказ — встреча не сыграна")
        play(scene, 2)
        XCTAssertNil(scene.overlay, "стоит в круге после отказа — окно само не открывается")
        scene.player.position = CGPoint(x: trader.position.x + 400, y: trader.position.y)
        play(scene, 0.2)
        let window = try visit()
        window.onChoose?(0)
        XCTAssertEqual(scene.run.encounterWave, 3)
        XCTAssertEqual(scene.snapshot().encounterWave, 3)
        XCTAssertLessThan(ProgressionStore.data.coins, 450)
        window.declineButton.onTap?()
        XCTAssertNil(scene.encounter, "сделка одна")
        XCTAssertEqual(scene.state, .playing)
    }

    func testHiddenPlaceIsSilentUntilBroken() throws {
        let scene = try start()
        scene.startEncounter(try def("trial", #""seconds": 30, "count": 1, "reward": {"coins": 1}, "hidden": {"sprite": "\#(try sprite())", "hp": 5}"#))
        let e = try XCTUnwrap(scene.encounter), wall = try XCTUnwrap(e.cover)
        XCTAssertTrue(scene.encounterMarkers.isEmpty && scene.encounterNotes.isEmpty)
        XCTAssertTrue(scene.breakables.contains { $0 === wall })
        XCTAssertFalse((scene.allTargets + scene.player.weapon.fallbackTargetProvider()).contains { $0 === wall }, "автоприцел не выдаёт тайник")
        scene.explosion(at: wall.position, damage: 50, radius: 60)
        XCTAssertEqual(e.stage, .waiting)
        XCTAssertNil(e.cover)
        XCTAssertEqual(e.node?.position, wall.position)
        XCTAssertEqual(scene.encounterMarkers.count, 1)
    }

    /// Встреча встаёт в стороне, а не на герое: иначе круг начал бы отсчёт сам. Места нет — встречи нет
    func testPlaceIsAsideOrNowhere() throws {
        let scene = try start()
        let chest = try def("trial", #""seconds": 30, "count": 1, "reward": {"coins": 1}"#)
        for _ in 0..<12 {
            scene.startEncounter(chest)
            guard let node = scene.encounter?.node else { continue }
            let d = hypot(node.position.x - scene.player.position.x, node.position.y - scene.player.position.y)
            XCTAssertGreaterThan(d, GameScene.ringRadius + 40)
            XCTAssertFalse(scene.props.isBlocked(node.position, radius: 80))
        }
    }

    /// Подошёл вплотную — герой разбирает стену сам; сундук за ней не начинается в ту же секунду
    func testHeroDigsTheWallByHand() throws {
        let scene = try start()
        scene.startEncounter(try def("trial", #""seconds": 30, "count": 1, "reward": {"coins": 1}, "hidden": {"sprite": "\#(try sprite())", "hp": 7000}"#))
        let e = try XCTUnwrap(scene.encounter), wall = try XCTUnwrap(e.cover)
        play(scene, 1)
        XCTAssertGreaterThan(wall.hp, wall.maxHP - 900, "издали герой её не разбирает (шальная пуля не в счёт)")
        let beside = CGPoint(x: wall.position.x, y: wall.position.y - wall.sprite.size.height * 0.35 - 40)
        play(scene, 4, until: { e.stage != .hidden }, each: { scene.player.position = beside })
        XCTAssertEqual(e.stage, .waiting)
        play(scene, 1, each: { scene.player.position = beside })
        XCTAssertEqual(e.stage, .waiting, "сундук сначала видно")
        play(scene, 3, until: { e.stage == .running }, each: { scene.player.position = beside })
        XCTAssertEqual(e.stage, .running)
    }

    /// Сыгранная встреча после выхода из игры не повторяется, а не сыгранная — та же самая
    func testPlayedEncounterIsNotOfferedAgain() throws {
        guard let file = GameContent.current.encounters else { throw XCTSkip("в пакете нет encounters.json") }
        let run = RunState()
        let wave = try XCTUnwrap((file.first..<200).first {
            !WaveSystem.rules.isBossWave($0) && !WaveSystem.rules.isMiniBossWave($0)
                && Encounters.pick(wave: $0, map: Biome.forWave($0).name, seed: run.seed, file: file) != nil
        })
        let scene = try start(wave: wave, run: run)
        XCTAssertTrue(scene.maybeStartEncounter(wave))
        run.encounterWave = wave
        XCTAssertFalse(scene.maybeStartEncounter(wave))
        let back = RunState(save: scene.snapshot())
        XCTAssertEqual(back.encounterWave, wave)
        XCTAssertEqual(back.seed, run.seed)
        run.encounterWave = nil
        // Любое зерно: на волне босса встреча не выпадает никогда, а не «в этот раз повезло»
        let boss = WaveSystem.rules.bossEvery
        scene.waves.debugSetWave(boss)
        for seed in UInt64(0)..<20 {
            run.seed = seed
            XCTAssertFalse(scene.maybeStartEncounter(boss), "на волне босса — только босс")
        }
    }

    func testWaitingEncounterLeavesWithTheMap() throws {
        let biomes = GameContent.current.biomes.biomes
        try XCTSkipIf(biomes.count < 2, "одна карта")
        let scene = try start()
        scene.startEncounter(try def("trial", trial))
        let other = try XCTUnwrap(biomes.first { $0.name != scene.biome.name })
        XCTAssertTrue(scene.maybeStartEncounter(4), "та же карта — ждёт дальше")
        XCTAssertNotNil(scene.encounter)
        scene.switchBiome(to: other)
        scene.run.encounterWave = 4
        _ = scene.maybeStartEncounter(4)
        XCTAssertNil(scene.encounter)
    }

    // MARK: Экран

    /// Строка задачи помещается под счётчиком волны на всех языках, а задача за краем экрана не теряется среди добычи
    func testTaskLineFitsAndArrowIsPinned() throws {
        let hud = HUDNode(sceneSize: CGSize(width: 667, height: 375))
        let language = Localization.choice
        defer { Localization.choice = language }
        for lang in Language.allCases {
            Localization.choice = lang
            for k in GameContent.current.encounters?.kinds ?? [] {
                hud.setTask([L(k.title), "0:45", "100%"].joined(separator: "  "), icon: k.icon, urgent: true)
                let row = try XCTUnwrap(hud.children.first { node in node.children.contains { ($0 as? SKLabelNode)?.text?.hasPrefix(L(k.title)) == true } })
                XCTAssertFalse(row.isHidden)
                let backpack = try XCTUnwrap(hud.children.compactMap { $0 as? GameButton }.map(\.frame.minX).min())
                XCTAssertLessThan(row.calculateAccumulatedFrame().maxX, backpack, "\(lang) \(k.id): лезет под рюкзак")
                let label = try XCTUnwrap(row.children.compactMap { $0 as? SKLabelNode }.first)
                XCTAssertGreaterThanOrEqual(label.fontSize, 9, "\(lang) \(k.id)")
            }
        }
        hud.setTask(nil)
        let near = (0..<6).map { (offset: CGPoint(x: 500 + CGFloat($0) * 10, y: 0), color: SKColor.white, mark: ColorMark.common) }
        hud.updateLootArrows([(offset: CGPoint(x: -2000, y: 0), color: .red, mark: .danger)] + near, pinned: 1)
        let arrows = hud.children.compactMap { $0 as? SKShapeNode }.filter { !$0.isHidden && $0.lineWidth == 1.5 }
        XCTAssertTrue(arrows.contains { $0.position.x < 0 }, "дальняя задача показана раньше ближней добычи")
    }
}
