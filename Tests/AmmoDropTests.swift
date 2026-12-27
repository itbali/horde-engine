import SpriteKit
import XCTest
@testable import HordeEngine

/// Ящик патронов по правилам пакета (`rules.json` → `drops.ammo`): без поля — как раньше, `nothing` — ниоткуда не падает,
/// `buff` и `boost` — действуют время, повтор продлевает, а не складывает
final class AmmoDropTests: XCTestCase {
    private typealias Ammo = GameRules.Drops.Ammo
    private var progress: ProgressionData!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
    }

    override func tearDown() {
        ProgressionStore.data = progress
        super.tearDown()
    }

    private func pack(_ key: String, _ json: String?) throws -> GameContent {
        try GameContent { name in
            guard name == "rules", let raw = AssetStore.packData("rules"),
                  var rules = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  var drops = rules["drops"] as? [String: Any] else { return AssetStore.packData(name) }
            drops[key] = json.map { try! JSONSerialization.jsonObject(with: Data($0.utf8)) }
            rules["drops"] = drops
            return try? JSONSerialization.data(withJSONObject: rules)
        }
    }

    private func rule(_ json: String) throws -> Ammo { try XCTUnwrap(try pack("ammo", json).rules.drops.ammo) }

    func testFieldIsOptionalAndChecked() throws {
        XCTAssertNil(try pack("ammo", nil).rules.drops.ammo)
        for json in [#"{"gives": "nothing"}"#, #"{"gives": "reload"}"#, #"{"_why": "x", "gives": "buff", "buff": "adrenaline", "seconds": 6}"#,
                     #"{"gives": "boost", "damage": 1.2, "seconds": 6, "title": "T"}"#, #"{"gives": "boost", "attackSpeed": 1.2, "seconds": 6, "title": "T", "icon": "hd_adrenaline"}"#] {
            XCTAssertNoThrow(try pack("ammo", json), json)
        }
        for (json, why) in [
            (#"{"gives": "money"}"#, "незнакомое действие"),
            (#"{"seconds": 5}"#, "не сказано, что даёт"),
            (#"{"gives": "buff", "seconds": 5}"#, "какой бафф"),
            (#"{"gives": "buff", "buff": "infinite_ammo", "seconds": 5}"#, "незнакомый бафф"),
            (#"{"gives": "buff", "buff": "adrenaline"}"#, "на сколько"),
            (#"{"gives": "buff", "buff": "adrenaline", "seconds": 0}"#, "на ноль секунд"),
            (#"{"gives": "boost", "seconds": 5, "title": "T"}"#, "усиление ничего не усиливает"),
            (#"{"gives": "boost", "damage": 0.5, "seconds": 5, "title": "T"}"#, "ослабление"),
            (#"{"gives": "boost", "damage": 1.5, "seconds": 5}"#, "без названия"),
            (#"{"gives": "nothing", "duration": 5}"#, "незнакомое поле"),
        ] {
            XCTAssertThrowsError(try pack("ammo", json), why)
        }
        XCTAssertThrowsError(try pack("amo", #"{"gives": "nothing"}"#), "опечатка в самом поле")
    }

    private func scene(_ rule: Ammo?) -> GameScene {
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        scene.ammoDrop = rule
        return scene
    }

    /// Сколько чего выпало с `kills` убитых и из `kills` ящиков с припасами
    private func fallen(_ scene: GameScene, kills: Int) -> (ammo: Int, medkits: Int, supplies: Set<String>) {
        scene.drops.forEach { $0.removeFromParent() }
        scene.drops.removeAll()
        let type = EnemyType.allCases[0]
        for _ in 0..<kills { autoreleasepool { scene.reward(from: EnemyEntity(type: type, wave: 1, target: scene.player)) } }
        func name(_ kind: DropEntity.Kind) -> String {
            switch kind {
            case .ammoBox: return "ammo"
            case .medkit: return "medkit"
            case .coin: return "coin"
            case .item, .buffChest: return "other"
            }
        }
        let names = scene.drops.map { name($0.kind) }
        return (names.filter { $0 == "ammo" }.count, names.filter { $0 == "medkit" }.count, Set((0..<200).map { _ in name(scene.supply(coins: 5)) }))
    }

    func testNothingFallsFromAnySource() throws {
        let table = GameRules.current.drops.onKill
        guard table.contains(where: { $0.drop == "ammo" }), table.contains(where: { $0.drop == "medkit" }) else { throw XCTSkip("в пакете патроны не падают") }
        let usual = fallen(scene(nil), kills: 400)
        XCTAssertGreaterThan(usual.ammo, 0, "нет поля — как раньше")
        XCTAssertEqual(usual.supplies, ["ammo", "medkit", "coin"])
        let none = fallen(scene(try rule(#"{"gives": "nothing"}"#)), kills: 400)
        XCTAssertEqual(none.ammo, 0)
        XCTAssertGreaterThan(none.medkits, 0, "остальное падает")
        XCTAssertEqual(none.supplies, ["medkit", "coin"])
    }

    private func pickUp(_ scene: GameScene) { XCTAssertTrue(scene.apply(drop: DropEntity(kind: .ammoBox, position: scene.player.position))) }
    private func texts(_ scene: GameScene) -> [String] { scene.worldNode.children.compactMap { ($0 as? SKLabelNode)?.text } }

    func testBuffIsExtendedNotStacked() throws {
        let scene = scene(try rule(#"{"gives": "buff", "buff": "adrenaline", "seconds": 6}"#))
        let hero = scene.player!
        let longer = hero.playerClass?.def.buffDurationMult ?? 1, usual = hero.effectiveFireRateMult
        pickUp(scene)
        XCTAssertEqual(hero.remaining(.adrenaline), 6 * longer, accuracy: 1e-6)
        XCTAssertTrue(texts(scene).contains(PlayerBuff.adrenaline.shortTitle))
        let once = hero.effectiveFireRateMult
        XCTAssertGreaterThan(once, usual)
        hero.adrenalineRemaining = 2
        pickUp(scene)
        XCTAssertEqual(hero.remaining(.adrenaline), 6 * longer, accuracy: 1e-6, "снова полное время, а не сумма")
        XCTAssertEqual(hero.effectiveFireRateMult, once)
    }

    func testBoostRaisesDamageAndSpeedForAWhile() throws {
        let scene = scene(try rule(#"{"gives": "boost", "damage": 1.25, "attackSpeed": 1.5, "seconds": 4, "title": "SHARP"}"#))
        let hero = scene.player!
        let longer = hero.playerClass?.def.buffDurationMult ?? 1
        let damage = hero.effectiveDamageMult, rate = hero.effectiveFireRateMult
        pickUp(scene)
        XCTAssertTrue(texts(scene).contains("SHARP"))
        hero.tick(deltaTime: 3 * longer)
        pickUp(scene)
        XCTAssertEqual(hero.boostRemaining, 4 * longer, accuracy: 1e-6)
        XCTAssertEqual(hero.effectiveDamageMult, damage * 1.25, accuracy: 1e-6)
        XCTAssertEqual(hero.effectiveFireRateMult, rate * 1.5, accuracy: 1e-6)
        let shown = try XCTUnwrap(hero.heroEffects.first { $0.title == "SHARP" }, "видно в инвентаре")
        XCTAssertEqual(shown.icon, Ammo.defaultIcon)
        XCTAssertTrue(shown.details.contains("25") && shown.details.contains("50"), shown.details)
        XCTAssertFalse(shown.harmful)
        hero.tick(deltaTime: 4 * longer + 0.1)
        XCTAssertNil(hero.boost)
        XCTAssertEqual(hero.effectiveDamageMult, damage)
        XCTAssertEqual(hero.effectiveFireRateMult, rate)
        XCTAssertFalse(hero.heroEffects.contains { $0.title == "SHARP" })
    }

    /// Ради ближнего боя всё и затевалось: топор с усилением бьёт чаще и сильнее
    func testBoostWorksForMelee() throws {
        let json = #"{"id": "test_axe", "name": "Axe", "melee": {"arc": 120}, "damage": 10, "fireMs": 500, "magazine": 1, "reload": 1, "range": 90, "color": [1, 1, 1], "sound": "shot_heavy"}"#
        let axe = WeaponType(def: try JSONDecoder().decode(WeaponDef.self, from: Data(json.utf8)))
        func damage(_ boost: PlayerEntity.Boost?) -> Int {
            let hero = PlayerEntity(playerClass: nil, weapon: axe)
            hero.stats.critChance = 0
            let enemy = EnemyEntity(type: EnemyType.allCases.first { !$0.isSummonOnly }!, wave: 5000, target: hero)
            enemy.position = CGPoint(x: 50, y: 0)
            hero.weapon.targetProvider = { [enemy] }
            if let boost { hero.grant(boost, duration: 100) }
            for _ in 0..<600 { hero.weapon.update(deltaTime: 1.0 / 60) }
            return enemy.maxHP - enemy.hp
        }
        let usual = damage(nil)
        XCTAssertGreaterThan(usual, 0)
        XCTAssertGreaterThan(Double(damage(.init(damage: 1, attackSpeed: 2, title: "", icon: ""))), Double(usual) * 1.8)
        XCTAssertGreaterThan(Double(damage(.init(damage: 2, attackSpeed: 1, title: "", icon: ""))), Double(usual) * 1.8)
    }

    /// Значок усиления, заданный пакетом, существует
    func testPackIconExists() throws {
        guard let rule = GameRules.current.drops.ammo, rule.gives == .boost else { throw XCTSkip("в пакете усиления нет") }
        let icon = rule.icon ?? Ammo.defaultIcon
        XCTAssertNotNil(AssetStore.optionalTexture(subdirectory: "buffs", icon), icon)
    }
}
