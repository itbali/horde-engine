import SpriteKit
import XCTest
@testable import HordeEngine

/// Случайные монеты с земли (`rules.json` → `coins.drop`): границы, не больше прежнего, без поля — как раньше
final class CoinDropTests: XCTestCase {
    private typealias Drop = GameRules.Coins.Drop
    private var progress: ProgressionData!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
    }

    override func tearDown() {
        ProgressionStore.data = progress
        super.tearDown()
    }

    private func pack(_ json: String?) throws -> GameContent {
        try GameContent { name in
            guard name == "rules", let raw = AssetStore.packData("rules"),
                  var rules = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  var coins = rules["coins"] as? [String: Any] else { return AssetStore.packData(name) }
            coins["drop"] = json.map { try! JSONSerialization.jsonObject(with: Data($0.utf8)) }
            rules["coins"] = coins
            return try? JSONSerialization.data(withJSONObject: rules)
        }
    }

    func testFieldIsOptionalAndChecked() throws {
        XCTAssertNil(try pack(nil).rules.coins.drop)
        let drop = try XCTUnwrap(try pack(#"{"min": 1, "max": 10}"#).rules.coins.drop)
        XCTAssertEqual([drop.min, drop.max], [1, 10])
        XCTAssertNoThrow(try pack(#"{"min": 5, "max": 5}"#))
        for (json, why) in [(#"{"min": 0, "max": 10}"#, "пустая монетка"), (#"{"min": 6, "max": 5}"#, "границы наоборот"), (#"{"max": 5}"#, "нет min")] {
            XCTAssertThrowsError(try pack(json), why)
        }
    }

    func testRollStaysInRangeAndNeverPaysMore() {
        var rng = SeededGenerator(seed: 1)
        func seen(_ fixed: Int, _ drop: Drop = Drop(min: 1, max: 10)) -> Set<Int> { Set((0..<600).map { _ in drop.roll(fixed, using: &rng) }) }
        XCTAssertEqual(seen(10), Set(1...10), "обычный враг")
        XCTAssertEqual(seen(30), Set(1...10), "сильный враг и ящик — столько же")
        XCTAssertEqual(seen(2), [1, 2], "детёныш за 2 монеты дороже не стал")
        XCTAssertEqual(seen(0), [0])
        XCTAssertEqual(seen(3, Drop(min: 5, max: 9)), [3])
    }

    private func scene(_ drop: Drop?) -> GameScene {
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        scene.coinDrop = drop
        return scene
    }

    /// Что упало с убитого; остальная добыча случайна и сюда не входит
    private func coins(_ scene: GameScene, _ kill: () -> Void) -> [Int] {
        scene.drops.forEach { $0.removeFromParent() }
        scene.drops.removeAll()
        kill()
        return scene.drops.compactMap { if case .coin(let value) = $0.kind { return value } else { return nil } }
    }

    func testEnemiesDropRandomCoins() throws {
        let types = EnemyType.allCases
        let old = scene(nil), new = scene(Drop(min: 1, max: 10))
        for type in types {
            let usual = coins(old) { old.reward(from: EnemyEntity(type: type, wave: 1, target: old.player)) }
            XCTAssertEqual(usual, [type.coinReward], "нет поля — как раньше")
            for _ in 0..<20 {
                let value = try XCTUnwrap(coins(new) { new.reward(from: EnemyEntity(type: type, wave: 1, target: new.player)) }.first)
                XCTAssertTrue((min(1, type.coinReward)...min(10, type.coinReward)).contains(value), "\(type.rawValue): \(value)")
            }
        }
        let golden = GameContent.current.goldenEnemy
        XCTAssertEqual(coins(old) { old.goldenEnemyKilled(EnemyEntity(type: golden, wave: 1, target: old.player)) }, Array(repeating: 10, count: 6))
        let spill = coins(new) { new.goldenEnemyKilled(EnemyEntity(type: golden, wave: 1, target: new.player)) }
        XCTAssertEqual(spill.count, 6)
        XCTAssertTrue(spill.allSatisfy { (1...10).contains($0) })
    }

    /// При подборе: разброс есть — видно начисленное, нет — прежняя надпись
    func testPickupShowsAmount() {
        func text(_ drop: Drop?) -> [String] {
            let scene = scene(drop)
            XCTAssertTrue(scene.apply(drop: DropEntity(kind: .coin(7), position: scene.player.position)))
            return scene.worldNode.children.compactMap { ($0 as? SKLabelNode)?.text }
        }
        XCTAssertTrue(text(nil).contains(L("+coin")))
        XCTAssertTrue(text(Drop(min: 1, max: 10)).contains("+7"))
    }
}
