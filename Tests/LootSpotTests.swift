import SpriteKit
import XCTest
@testable import HordeEngine

/// Добыча не падает внутрь препятствий и в тупики: туда, где герой может встать и куда есть дорога
final class LootSpotTests: XCTestCase {
    private var renderer: SKRenderer?
    private let hero = GameConfig.playerHeight * GameConfig.playerBodyAspect * 0.4

    override func tearDown() {
        renderer?.scene = nil
        super.tearDown()
    }

    private func wall(_ rect: CGRect) -> SKNode {
        let node = SKNode()
        node.position = CGPoint(x: rect.midX, y: rect.midY)
        let body = SKPhysicsBody(rectangleOf: rect.size)
        body.isDynamic = false
        body.categoryBitMask = GameConfig.Physics.obstacle
        node.physicsBody = body
        return node
    }

    /// Стены на пустом поле, герой в начале координат
    private func field(_ rects: [CGRect]) -> (scene: SKScene, nav: NavField, nodes: [SKNode], view: SKView) {
        let scene = SKScene(size: CGSize(width: 800, height: 800))
        let nodes = rects.map(wall)
        nodes.forEach(scene.addChild)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        view.presentScene(scene)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let nav = NavField()
        for _ in 0..<2 { nav.update(hero: .zero, world: scene.physicsWorld, propsVersion: 1, dt: 1) }
        XCTAssertTrue(nav.isReady)
        return (scene, nav, nodes, view)
    }

    private func gap(_ p: CGPoint, _ rects: [CGRect]) -> CGFloat {
        rects.map { hypot(max($0.minX - p.x, 0, p.x - $0.maxX), max($0.minY - p.y, 0, p.y - $0.maxY)) }.min() ?? .infinity
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    func testOpenGroundKeepsThePoint() {
        let f = field([CGRect(x: 300, y: -100, width: 200, height: 200)])
        for p in [CGPoint(x: 120.5, y: 33.25), CGPoint(x: 270, y: 0), CGPoint(x: -5000, y: 90)] {
            XCTAssertEqual(LootSpot.find(near: p, world: f.scene.physicsWorld, nav: f.nav), p)
        }
    }

    func testLeavesTheObstacleByTheShortestWay() {
        let rects = [CGRect(x: 300, y: -100, width: 200, height: 200)]
        let f = field(rects)
        for p in [CGPoint(x: 400, y: 0), CGPoint(x: 310, y: 5), CGPoint(x: 480, y: 80), CGPoint(x: 296, y: -60)] {
            let spot = LootSpot.find(near: p, world: f.scene.physicsWorld, nav: f.nav)
            XCTAssertGreaterThanOrEqual(gap(spot, rects), hero, "\(p): герой там не встанет")
            let out = min(p.x - 300, 500 - p.x, p.y + 100, 100 - p.y)
            XCTAssertLessThan(distance(spot, p), max(0, out) + LootSpot.radius + 2 * LootSpot.step, "\(p): слишком далеко")
        }
    }

    /// Щель уже героя: точка не в теле, но подойти к ней нельзя
    func testNarrowSlotIsNotAPlace() {
        let rects = [CGRect(x: 200, y: 12, width: 400, height: 120), CGRect(x: 200, y: -132, width: 400, height: 120)]
        let f = field(rects)
        let spot = LootSpot.find(near: CGPoint(x: 400, y: 0), world: f.scene.physicsWorld, nav: f.nav)
        XCTAssertGreaterThanOrEqual(gap(spot, rects), hero)
    }

    /// Мелкие кусочки и узкие шипы (колючая проволока) не проскакивают между точками проверки, где бы ни оказались под героем
    func testSmallPartsAreSeen() {
        for size in [CGSize(width: 8, height: 8), CGSize(width: 14, height: 14), CGSize(width: 8, height: 40), CGSize(width: 40, height: 8)] {
            var places: [(p: CGPoint, shift: CGPoint)] = []
            for i in 0..<9 {
                for j in 0..<9 {
                    places.append((CGPoint(x: CGFloat(i - 4) * 130, y: CGFloat(j - 4) * 130), CGPoint(x: CGFloat(i - 4) * 5, y: CGFloat(j - 4) * 5)))
                }
            }
            let rects = places.map { CGRect(x: $0.p.x + $0.shift.x - size.width / 2, y: $0.p.y + $0.shift.y - size.height / 2, width: size.width, height: size.height) }
            let f = field(rects)
            for (p, shift) in places {
                let spot = LootSpot.find(near: p, world: f.scene.physicsWorld, nav: f.nav)
                XCTAssertGreaterThanOrEqual(gap(spot, rects), hero, "\(size) со сдвигом \(shift)")
                XCTAssertLessThan(distance(spot, p), 80, "\(size) со сдвигом \(shift): слишком далеко")
            }
        }
    }

    /// Двор без входа: внутри свободно, но дороги туда нет — ни в просторный, ни в тесный
    func testClosedYardIsNotAPlace() {
        for hole in [CGFloat(60), 160] {
            let inner = CGRect(x: 400 - hole / 2, y: -hole / 2, width: hole, height: hole), outer = inner.insetBy(dx: -50, dy: -50)
            let rects = [CGRect(x: outer.minX, y: outer.minY, width: 50, height: outer.height), CGRect(x: inner.maxX, y: outer.minY, width: 50, height: outer.height),
                         CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: 50), CGRect(x: outer.minX, y: inner.maxY, width: outer.width, height: 50)]
            let f = field(rects)
            let spot = LootSpot.find(near: CGPoint(x: 400, y: 0), world: f.scene.physicsWorld, nav: f.nav)
            XCTAssertFalse(outer.contains(spot), "двор \(hole)")
            XCTAssertGreaterThanOrEqual(gap(spot, rects), hero)
        }
    }

    /// Дерево срубили, а карта обхода ещё помнит его стеной: добыча остаётся на месте пня
    func testFelledTreeKeepsItsLoot() {
        let f = field([CGRect(x: 300, y: -100, width: 180, height: 200)])
        let stump = CGPoint(x: 390, y: 0)
        XCTAssertEqual(f.nav.isReached(stump), false)
        f.nodes[0].physicsBody = nil
        XCTAssertEqual(LootSpot.find(near: stump, world: f.scene.physicsWorld, nav: f.nav), stump)
    }

    /// Пока дороги нет никуда (герой сам взаперти), добыча остаётся на свободном месте
    func testNoRoadAtAllKeepsAFreePlace() {
        let f = field([CGRect(x: -100, y: -100, width: 30, height: 200), CGRect(x: 70, y: -100, width: 30, height: 200),
                       CGRect(x: -100, y: 70, width: 200, height: 30), CGRect(x: -100, y: -100, width: 200, height: 30)])
        let p = CGPoint(x: 400, y: 0)
        XCTAssertEqual(LootSpot.find(near: p, world: f.scene.physicsWorld, nav: f.nav), p)
    }

    func testStaysInsideTheFloor() {
        let rects = [CGRect(x: 300, y: -100, width: 200, height: 200)]
        let f = field(rects)
        // Ближайший выход — за правой стеной площадки
        let area = CGRect(x: -400, y: -400, width: 910, height: 800)
        let spot = LootSpot.find(near: CGPoint(x: 490, y: 0), world: f.scene.physicsWorld, nav: f.nav, area: area)
        XCTAssertTrue(area.contains(spot))
        XCTAssertGreaterThanOrEqual(gap(spot, rects), hero)
        let edge = CGPoint(x: area.maxX, y: 300)
        XCTAssertEqual(LootSpot.find(near: edge, world: f.scene.physicsWorld, nav: f.nav, area: area), edge, "край площадки — тоже место")
    }

    // MARK: В бою

    private func battle() throws -> (GameScene, (TimeInterval, () -> Void) -> Void) {
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        let renderer = SKRenderer(device: try XCTUnwrap(MTLCreateSystemDefaultDevice()))
        self.renderer = renderer
        scene.scaleMode = .aspectFit
        renderer.scene = scene
        scene.size = view.bounds.size
        scene.isPaused = false
        scene.godMode = true
        scene.worldNode.removeAllActions()
        scene.waves.debugHold = true
        var time: TimeInterval = 1000
        return (scene, { seconds, each in
            for _ in 0..<Int(seconds * 60) {
                time += 1.0 / 60
                autoreleasepool { renderer.update(atTime: time) }
                each()
            }
        })
    }

    /// Вещь упала в середину неломаемого препятствия — герой доходит до неё ногами и подбирает
    func testHeroPicksUpLootFromAnObstacle() throws {
        InventoryStore.data = InventoryData()
        let (scene, play) = try battle()
        let start = scene.player.position
        let rect = CGRect(x: start.x + 120, y: start.y - 110, width: 220, height: 220)
        scene.worldNode.addChild(wall(rect))
        play(0.5) {}
        for kind in [DropEntity.Kind.item(ItemGenerator.random()), .coin(5)] {
            let drop = DropEntity(kind: kind, position: CGPoint(x: rect.midX, y: rect.midY))
            scene.addDrop(drop)
            XCTAssertGreaterThanOrEqual(gap(drop.position, [rect]), hero)
            XCTAssertTrue(scene.drops.contains { $0 === drop })
            // Встаёт рядом с добычей: физика вытолкнула бы его из препятствия
            scene.player.position = drop.position
            play(0.2) {}
            XCTAssertFalse(scene.drops.contains { $0 === drop }, "не подобрал")
            scene.player.position = start
            play(0.2) {}
        }
    }

    /// Настоящие препятствия пакета: тела — по непрозрачной части картинки, а не прямоугольники. Из середины каждого и из любой
    /// точки вокруг добыча попадает туда, где герой встанет
    func testEveryObstacleOfThePackLetsLootOut() throws {
        let (scene, play) = try battle()
        let start = scene.player.position
        var seen = Set<String>(), stuck = 0
        for biome in Biome.all {
            for item in biome.obstacles where item.hp == nil && seen.insert("\(item.name)@\(item.scale)").inserted {
                let texture = AssetStore.texture(.obstacles, item.name)
                let scale = item.scale * EnemyType.worldScale
                let size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
                guard let body = PropsManager.body(for: item.name, texture: texture, size: size) else { continue }
                let parts = PropsManager.solidRects(texture.cgImage(), size: size)
                let node = SKNode()
                node.position = CGPoint(x: start.x + 200 + size.width / 2, y: start.y)
                node.physicsBody = body
                scene.worldNode.addChild(node)
                #if DEBUG
                scene.props.debugBumpVersion()
                #endif
                scene.player.position = start
                play(0.5) {}
                for share in [CGPoint.zero, CGPoint(x: 0.3, y: 0.1), CGPoint(x: -0.25, y: -0.3), CGPoint(x: 0.1, y: 0.4)] {
                    let p = CGPoint(x: node.position.x + share.x * size.width, y: node.position.y + share.y * size.height)
                    if !NavField.isFree(p, radius: hero, world: scene.physicsWorld) { stuck += 1 }
                    let drop = DropEntity(kind: .coin(1), position: p)
                    scene.addDrop(drop)
                    let inside = CGPoint(x: drop.position.x - node.position.x, y: drop.position.y - node.position.y)
                    XCTAssertGreaterThanOrEqual(gap(inside, parts), hero, "\(item.name) \(share) → \(inside)")
                    XCTAssertLessThan(distance(drop.position, p), max(size.width, size.height) / 2 + 60, "\(item.name) \(share): далеко")
                    XCTAssertNotEqual(NavField.shared.isReached(drop.position), nil, item.name)
                }
                scene.drops.forEach { $0.removeFromParent() }
                scene.drops.removeAll()
                node.removeFromParent()
            }
        }
        if !seen.isEmpty { XCTAssertGreaterThan(stuck, 0, "ни одна точка не попала в препятствие — проверка пустая") }
    }

    /// Добыча из разбитого ящика лежит там, где стоял ящик
    func testCrateLootStaysWhereTheCrateWas() throws {
        let (scene, play) = try battle()
        #if DEBUG
        scene.props.debugPlaceCrates(around: scene.player.position, worldNode: scene.worldNode)
        #endif
        play(0.5) {}
        XCTAssertFalse(scene.breakables.isEmpty)
        // Герой мог сам разбить ближний ящик, пока шло время
        scene.drops.forEach { $0.removeFromParent() }
        scene.drops.removeAll()
        for crate in scene.breakables {
            let at = crate.targetPosition
            crate.receiveDamage(1_000_000, isCrit: false)
            for drop in scene.drops { XCTAssertEqual(distance(drop.position, at), 0, accuracy: 0.01) }
            scene.drops.forEach { $0.removeFromParent() }
            scene.drops.removeAll()
        }
    }
}
