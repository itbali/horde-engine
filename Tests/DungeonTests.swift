import SpriteKit
import XCTest
@testable import HordeEngine

/// Мини-карты (`encounters.json` → `dungeons`): поверхность ждёт и возвращается как была, этажи идут по порядку, за стены не выйти.
/// Данные — свои, карта и картинки — из пакета; у игры без мини-карт бои пропускаются
final class DungeonTests: XCTestCase {
    private let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    private var renderer: SKRenderer!
    private var time: TimeInterval = 1000

    override func tearDown() {
        renderer?.scene = nil
        view.presentScene(nil)
        super.tearDown()
    }

    // MARK: Данные

    private func pack(_ dungeon: String, portal: String = "d") throws -> GameContent {
        let kinds = #"{"id": "p", "kind": "portal", "title": "T", "details": "D", "icon": "chest", "sprite": "s", "dungeon": "\#(portal)"}"#
        let text = #"{"first": 1, "chance": 1, "kinds": [\#(kinds)], "dungeons": [\#(dungeon)]}"#
        return try GameContent { $0 == "encounters" ? Data(text.utf8) : AssetStore.packData($0) }
    }

    private func json(_ rest: String, map: String? = nil) -> String {
        #"{"id": "d", "map": "\#(map ?? GameContent.current.biomes.biomes[0].name)", "exit": "s", \#(rest)}"#
    }

    func testPlanGrowsBelowTheLastFloor() throws {
        let file = try pack(json(#""down": "s", "deeper": {"levels": 3, "enemies": 2}, "floors": [{"enemies": 4}, {"enemies": 6, "elites": 1, "levels": 2}]"#)).encounters
        let d = try XCTUnwrap(file?.dungeons?.first)
        XCTAssertEqual(d.plan(1), .init(enemies: 4, elites: 0, maxAlive: 8, every: 1, levels: 0, boss: nil))
        XCTAssertEqual(d.plan(4)?.enemies, 10)
        XCTAssertEqual(d.plan(4)?.levels, 8)
        let ends = try pack(json(#""floors": [{"enemies": 4}]"#)).encounters?.dungeons?.first
        XCTAssertNotNil(ends?.plan(1))
        XCTAssertNil(ends?.plan(2), "ниже последнего этажа ничего нет")
    }

    func testMistakesAreErrors() {
        for (rest, portal, why) in [
            (#""floors": []"#, "d", "ни одного этажа"),
            (#""floors": [{"enemies": 0}]"#, "d", "пустой этаж"),
            (#""floors": [{"enemies": 3}, {"enemies": 3}]"#, "d", "два этажа без картинки хода вниз"),
            (#""floors": [{"enemies": 3, "boss": "nobody"}]"#, "d", "неизвестный мини-босс"),
            (#""floors": [{"enemies": 3, "elites": 4}]"#, "d", "элиты больше, чем врагов"),
            (#""floors": [{"enemies": 3, "monsters": 4}]"#, "d", "незнакомое поле"),
            (#""size": [300, 300], "floors": [{"enemies": 3}]"#, "d", "слишком тесно"),
            (#""floors": [{"enemies": 3}]"#, "x", "ход ведёт в никуда"),
        ] {
            XCTAssertThrowsError(try pack(json(rest), portal: portal), why)
        }
        XCTAssertThrowsError(try pack(json(#""floors": [{"enemies": 3}]"#, map: "nowhere")), "неизвестная карта")
    }

    // MARK: Бой

    private func start(run: RunState = RunState()) throws -> (GameScene, DungeonDef) {
        guard let def = GameContent.current.encounters?.dungeons?.first else { throw XCTSkip("в пакете нет мини-карт") }
        let scene = GameScene(size: view.bounds.size, startWave: 3, run: run)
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
        return (scene, def)
    }

    private func play(_ scene: GameScene, _ seconds: TimeInterval, until done: () -> Bool = { false }, each: () -> Void = {}) {
        for _ in 0..<Int(seconds * 60) where !done() {
            time += 1.0 / 60
            autoreleasepool { renderer.update(atTime: time) }
            each()
        }
    }

    private func enter(_ scene: GameScene, _ def: DungeonDef) throws -> Dungeon {
        let portal = try XCTUnwrap(GameContent.current.encounters?.kinds.first { $0.dungeon == def.id && $0.hidden == nil })
        scene.startEncounter(portal)
        let node = try XCTUnwrap(scene.encounter?.node)
        play(scene, 4, until: { scene.dungeon != nil }, each: { if scene.dungeon == nil { scene.player.position = CGPoint(x: node.position.x, y: node.position.y - 60) } })
        return try XCTUnwrap(scene.dungeon)
    }

    /// Добить этаж: враги умирают, как только вышли
    private func clear(_ scene: GameScene, _ d: Dungeon) {
        play(scene, 60, until: { d.isCleared }) {
            scene.enemies.forEach { $0.takeDamage(1_000_000) }
            scene.bosses.forEach { $0.takeDamage(1_000_000) }
        }
    }

    func testHeroStandsInTheMiddleOfTheFloor() throws {
        let (scene, def) = try start()
        let d = try enter(scene, def)
        play(scene, 0.5)
        XCTAssertLessThan(hypot(scene.player.position.x - d.arena.midX, scene.player.position.y - d.arena.midY), 60)
        XCTAssertLessThan(hypot(scene.cameraNode.position.x - scene.player.position.x, scene.cameraNode.position.y - scene.player.position.y), 30)
        XCTAssertFalse(scene.props.isBlocked(d.arena.origin, radius: 0))
    }

    /// Волна наверху стоит, враги и добыча — те же и на тех же местах; ход за героем закрылся
    func testSurfaceWaitsAndComesBack() throws {
        let run = RunState()
        let (scene, def) = try start(run: run)
        let foe = EnemyEntity(type: EnemyType.allCases[0], wave: 3, target: scene.player)
        // Дальше, чем достаёт любой ствол: до спуска герой его не убьёт
        foe.position = CGPoint(x: 4000, y: 300)
        scene.register(foe)
        scene.addDrop(DropEntity(kind: .medkit, position: CGPoint(x: -500, y: 200)))
        let props = scene.props, map = scene.biome.name, spawned = scene.waves.spawned
        let d = try enter(scene, def)
        let hero = d.surface.hero, foeAt = foe.position
        XCTAssertEqual(run.encounterWave, 3)
        XCTAssertEqual(scene.biome.name, def.map)
        XCTAssertFalse(scene.enemies.contains { $0 === foe })
        XCTAssertNil(foe.parent)
        scene.waves.debugHold = false
        play(scene, 3)
        XCTAssertEqual(scene.waves.spawned, spawned, "волна не идёт")
        XCTAssertEqual(scene.waves.killed, 0)
        scene.waves.debugHold = true

        clear(scene, d)
        XCTAssertEqual(scene.waves.killed, 0, "враги мини-карты — не из волны")
        scene.leaveDungeon()
        XCTAssertNil(scene.dungeon)
        XCTAssertNil(scene.encounter)
        XCTAssertTrue(scene.props === props)
        XCTAssertEqual(scene.biome.name, map)
        XCTAssertEqual(scene.player.position, hero)
        XCTAssertTrue(scene.enemies.count == 1 && scene.enemies[0] === foe && foe.parent != nil)
        XCTAssertEqual(foe.position, foeAt)
        XCTAssertTrue(scene.drops.contains { if case .medkit = $0.kind { return $0.position.x == -500 } else { return false } })
        play(scene, 1)
        XCTAssertEqual(scene.state, .playing)
        XCTAssertFalse(scene.maybeStartEncounter(3), "второй раз на той же волне ход не откроется")
    }

    /// Этаж за этажом через ходы: награда каждого, следующий сильнее, наверх — с любого зачищенного
    func testFloorsGoOneByOne() throws {
        let (scene, def) = try start()
        try XCTSkipIf(def.floors.count < 2, "один этаж")
        let d = try enter(scene, def)
        XCTAssertTrue(d.exits.isEmpty, "пока этаж не зачищен, выхода нет")
        let first = d.arena
        clear(scene, d)
        XCTAssertEqual(d.exits.map(\.deeper), [false, true])
        for exit in d.exits {
            XCTAssertGreaterThan(hypot(exit.node.position.x - scene.player.position.x, exit.node.position.y - scene.player.position.y), 80, "ход не под героем")
            XCTAssertTrue(d.arena.contains(exit.node.position))
        }
        let down = try XCTUnwrap(d.exits.last?.node.position)
        play(scene, 4, until: { d.floor == 2 }, each: { if d.floor == 1 { scene.player.position = down } })
        XCTAssertEqual(d.floor, 2)
        XCTAssertFalse(d.isCleared)
        XCTAssertFalse(d.arena.intersects(first), "следующий этаж — в другом месте")
        XCTAssertTrue(d.arena.contains(scene.player.position))
        clear(scene, d)
        let up = try XCTUnwrap(d.exits.first?.node.position)
        play(scene, 4, until: { scene.dungeon == nil }, each: { if scene.dungeon != nil { scene.player.position = up } })
        XCTAssertNil(scene.dungeon)
    }

    func testBossFloorWaitsForTheBoss() throws {
        let (scene, _) = try start()
        guard let def = GameContent.current.encounters?.dungeons?.first(where: { $0.floors.contains { $0.boss != nil } }),
              let floor = def.floors.firstIndex(where: { $0.boss != nil }) else { throw XCTSkip("этажа с мини-боссом нет") }
        let d = try enter(scene, def)
        for _ in 0..<floor {
            clear(scene, d)
            let down = try XCTUnwrap(d.exits.last?.node.position), next = d.floor + 1
            play(scene, 4, until: { d.floor == next }, each: { if d.floor < next { scene.player.position = down } })
        }
        XCTAssertEqual(d.floor, floor + 1)
        play(scene, 40, until: { !scene.bosses.isEmpty }, each: { scene.enemies.forEach { $0.takeDamage(1_000_000) } })
        let boss = try XCTUnwrap(scene.bosses.first)
        XCTAssertTrue(d.arena.contains(boss.position), "мини-босс вышел внутри стен")
        play(scene, 12, until: { scene.bosses.isEmpty }) {
            scene.enemies.forEach { $0.takeDamage(1_000_000) }
            if !scene.bosses.isEmpty { XCTAssertFalse(d.isCleared, "мини-босс жив — этаж не зачищен") }
        }
        clear(scene, d)
        XCTAssertTrue(d.isCleared)
    }

    func testNobodyLeavesThroughTheWall() throws {
        let (scene, def) = try start()
        let d = try enter(scene, def)
        play(scene, 5, until: { !scene.enemies.isEmpty })
        let foe = try XCTUnwrap(scene.enemies.first)
        scene.player.position = CGPoint(x: d.arena.maxX + 500, y: d.arena.midY)
        foe.position = CGPoint(x: d.arena.midX, y: d.arena.minY - 900)
        scene.addDrop(DropEntity(kind: .medkit, position: CGPoint(x: d.arena.minX - 300, y: d.arena.midY)))
        play(scene, 0.1)
        XCTAssertTrue(d.arena.contains(scene.player.position))
        XCTAssertTrue(d.arena.contains(foe.position))
        XCTAssertTrue(scene.drops.allSatisfy { d.arena.contains($0.position) })
        // Стены настоящие: для карты обхода и рывка там занято
        XCTAssertFalse(NavField.isFree(CGPoint(x: d.arena.maxX + 60, y: d.arena.midY), radius: 20, world: scene.physicsWorld))
        XCTAssertTrue(NavField.isFree(CGPoint(x: d.arena.midX, y: d.arena.midY), radius: 20, world: scene.physicsWorld))
    }

    /// Яйцо матки лопнуло, когда герой уже ушёл: враг за 60 000 точек держал бы волну вечно
    func testLateHatchlingIsForgotten() throws {
        let (scene, def) = try start()
        let above = scene.player.position
        let d = try enter(scene, def)
        func egg(at point: CGPoint) -> EnemyEntity {
            let e = EnemyEntity(type: EnemyType.allCases[0], wave: 3, target: scene.player)
            e.position = point
            return e
        }
        let count = scene.enemies.count
        scene.register(egg(at: above))
        XCTAssertEqual(scene.enemies.count, count)
        let below = CGPoint(x: d.arena.midX + 200, y: d.arena.midY)
        scene.register(egg(at: below))
        XCTAssertEqual(scene.enemies.count, count + 1)
        scene.leaveDungeon()
        scene.register(egg(at: below))
        XCTAssertTrue(scene.enemies.isEmpty)
    }

    /// Вышли из игры внизу — забег продолжится наверху с начала этой волны, а добыча двух мест не пропадёт
    func testRunEndsInsideWithoutLosses() throws {
        let kept = InventoryStore.data
        defer { InventoryStore.data = kept }
        InventoryStore.reset()
        let (scene, def) = try start()
        func item(at point: CGPoint) -> DropEntity { DropEntity(kind: .item(ItemGenerator.random(allowed: [.rare])), position: point) }
        scene.addDrop(item(at: CGPoint(x: 900, y: 0)))
        let d = try enter(scene, def)
        scene.addDrop(item(at: CGPoint(x: d.arena.midX + 500, y: d.arena.midY)))
        XCTAssertEqual(scene.snapshot().wave, 3)
        scene.finishRunStats(died: false, record: false)
        XCTAssertEqual(InventoryStore.data.backpack.count, 2)
        XCTAssertTrue(d.surface.drops.isEmpty)
    }

    /// Волну сменили из DEV-панели — сцена не остаётся наполовину в подземелье
    func testNewWaveBringsHeroBack() throws {
        let (scene, def) = try start()
        _ = try enter(scene, def)
        scene.waves.debugStart(wave: 4)
        XCTAssertNil(scene.dungeon)
        XCTAssertEqual(scene.biome.name, Biome.forWave(4).name)
        play(scene, 1)
        XCTAssertEqual(scene.state, .playing)
    }

    /// Картинка стены любой ширины ложится внахлёст и в рядах, и в боковых столбиках: щелей в край не видно
    func testWallHasNoGaps() {
        let arena = CGRect(x: -850, y: -600, width: 1700, height: 1200)
        for ratio in [0.5, 1, 1.2, 2, 3] as [CGFloat] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 40 * ratio, height: 40)).image { $0.fill(CGRect(x: 0, y: 0, width: 200, height: 200)) }
            let texture = SKTexture(image: image)
            let pieces = GameScene.walls(around: arena, texture: texture).children.compactMap { $0 as? SKSpriteNode }.filter { $0.texture === texture }
            XCTAssertFalse(pieces.isEmpty)
            func isOpen(_ x: CGFloat, _ y: CGFloat) -> Bool { !pieces.contains { $0.frame.contains(CGPoint(x: x, y: y)) } }
            let rows = stride(from: arena.minX, through: arena.maxX, by: 5).filter { isOpen($0, arena.minY) || isOpen($0, arena.maxY) }
            let columns = stride(from: arena.minY, through: arena.maxY, by: 5).filter { isOpen(arena.minX, $0) || isOpen(arena.maxX, $0) }
            XCTAssertEqual(rows, [], "ширина ×\(ratio): щели сверху или снизу")
            XCTAssertEqual(columns, [], "ширина ×\(ratio): щели по бокам")
        }
    }

    /// Верхняя стена и тьма за ней — позади бойцов, остальные — поверх; полоски героя выше любой стены
    func testFarWallStandsBehindFighters() throws {
        let arena = CGRect(x: -850, y: -600, width: 1700, height: 1200)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
        let texture = SKTexture(image: image)
        let sprites = GameScene.walls(around: arena, texture: texture).children.compactMap { $0 as? SKSpriteNode }
        func layers(_ x: CGFloat, _ y: CGFloat) -> (wall: CGFloat, shade: CGFloat)? {
            let here = sprites.filter { $0.frame.contains(CGPoint(x: x, y: y)) }
            guard let wall = here.filter({ $0.texture === texture }).map(\.zPosition).max(), let shade = here.filter({ $0.texture !== texture }).map(\.zPosition).max() else { return nil }
            return (wall, shade)
        }
        let top = try XCTUnwrap(layers(0, arena.maxY + 20))
        XCTAssertLessThan(top.shade, top.wall)
        XCTAssertLessThan(top.wall, GameConfig.Z.obstacles, "ниже препятствий, добычи и бойцов")
        XCTAssertGreaterThan(top.shade, GameConfig.Z.props, "но закрывает землю")
        for (x, y) in [(CGFloat(0), arena.minY - 20), (arena.minX - 20, 0), (arena.maxX + 20, 0)] {
            let side = try XCTUnwrap(layers(x, y))
            XCTAssertLessThan(side.shade, side.wall)
            XCTAssertGreaterThan(side.shade, GameConfig.Z.effects)
        }

        let (scene, def) = try start()
        XCTAssertFalse(scene.player.barsOverWalls)
        let d = try enter(scene, def)
        let bars = try XCTUnwrap(scene.player.childNode(withName: "bars"))
        XCTAssertGreaterThan(scene.player.zPosition + bars.zPosition, GameConfig.Z.walls)
        clear(scene, d)
        scene.leaveDungeon()
        XCTAssertEqual(bars.zPosition, 0, "наверху — как было")
    }

    /// Подсказка без значка: текст по центру плашки, со значком — справа от него
    func testToastWithoutIconIsCentered() throws {
        let (scene, _) = try start()
        func toast(_ texture: SKTexture?) throws -> SKNode {
            let before = Set(scene.hud.children.map(ObjectIdentifier.init))
            scene.hud.showToast(texture: texture, text: "Go deeper or leave with the loot")
            return try XCTUnwrap(scene.hud.children.first { !before.contains(ObjectIdentifier($0)) })
        }
        func label(_ node: SKNode) throws -> CGRect { try XCTUnwrap(node.children.compactMap { $0 as? SKLabelNode }.first).frame }
        let plain = try toast(nil), icon = try toast(MenuAmbience.dotTexture)
        XCTAssertEqual(try label(plain).midX, 0, accuracy: 1)
        XCTAssertTrue(plain.children.compactMap { $0 as? SKSpriteNode }.isEmpty)
        let sprite = try XCTUnwrap(icon.children.compactMap { $0 as? SKSpriteNode }.first)
        XCTAssertGreaterThan(try label(icon).minX, sprite.frame.maxX)
    }

    /// На зачищенном этаже нет ни волны, ни ящиков поддержки: стоять там и копить монеты нельзя
    func testClearedFloorIsNotAFarm() throws {
        let (scene, def) = try start()
        let d = try enter(scene, def)
        clear(scene, d)
        // Ящики и деревья этажа — законная добыча, но расстановка случайна: герой мог задеть их посреди проверки.
        // Ломаем всё заранее, вместе с парой ящиков рядом с ним
        #if DEBUG
        scene.props.debugPlaceCrates(around: CGPoint(x: d.arena.midX, y: d.arena.midY + 110), worldNode: scene.worldNode)
        #endif
        scene.breakables.forEach { $0.receiveDamage(1_000_000, isCrit: false) }
        XCTAssertTrue(scene.breakables.isEmpty)
        play(scene, 1)
        scene.drops.forEach { $0.removeFromParent() }
        scene.drops.removeAll()
        let coins = scene.runCoins
        play(scene, GameRules.current.drops.supportCrate.everySeconds + 5, until: { !scene.drops.isEmpty },
             each: { scene.player.position = CGPoint(x: d.arena.midX, y: d.arena.midY + 300) })
        XCTAssertTrue(scene.drops.isEmpty)
        XCTAssertEqual(scene.runCoins, coins)
    }
}
