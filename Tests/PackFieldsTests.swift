import SpriteKit
import XCTest
@testable import HordeEngine

/// Поля пакета для игры про лесоруба (20.12.2026): срубаемые деревья (`crush`), туман и частицы биома
/// (`ambience`), размер нарисованного взмаха (`melee.swing`). Без них пакет игры не меняется
final class PackFieldsTests: XCTestCase {

    func testBiomeCrushAndAmbienceDecode() throws {
        let json = """
        {"name": "pine",
         "obstacles": [{"name": "tree", "weight": 1, "scale": 0.5, "hp": 8, "crush": 10}],
         "props": [{"name": "bush", "weight": 1, "scale": 0.2}],
         "ambience": {"fog": [0.5, 0.7, 0.4], "particles": {"kind": "twinkle", "color": [1, 1, 0.5]}}}
        """
        let biome = try JSONDecoder().decode(Biome.self, from: Data(json.utf8))
        XCTAssertEqual(biome.obstacles[0].hp, 8)
        XCTAssertEqual(biome.obstacles[0].crush, 10)
        XCTAssertNil(biome.props[0].crush)
        let ambience = try XCTUnwrap(biome.ambience)
        XCTAssertEqual(ambience.fogAlpha, 0.1, "плотность тумана по умолчанию")
        XCTAssertEqual(ambience.particles?.kind, "twinkle")
        XCTAssertEqual(ambience.particles?.rate, 6, "частота частиц по умолчанию")
        XCTAssertEqual(ambience.particles?.glow, false)
    }

    func testBiomeHazardDecode() throws {
        let json = #"{"name": "bog", "obstacles": [], "props": [{"name": "toxic_puddle", "weight": 1, "scale": 0.1, "hazard": {"kind": "poison", "duration": 2}}, {"name": "reeds", "weight": 1, "scale": 0.1}]}"#
        let biome = try JSONDecoder().decode(Biome.self, from: Data(json.utf8))
        XCTAssertEqual(biome.props[0].hazard?.kind, .poison)
        XCTAssertEqual(biome.props[0].hazard?.duration, 2)
        XCTAssertNil(biome.props[1].hazard, "обычный декор — не ловушка")
    }

    func testBiomeEnemyWeights() throws {
        let json = #"{"name": "bog", "obstacles": [], "props": [], "enemies": {"toad": 3, "owl": 0.5}}"#
        let biome = try JSONDecoder().decode(Biome.self, from: Data(json.utf8))
        XCTAssertEqual(biome.enemies?["toad"], 3)
        XCTAssertEqual(biome.enemies?["owl"], 0.5)
        XCTAssertNil(biome.title, "без названия — без баннера")
        let titled = #"{"name": "bog", "obstacles": [], "props": [], "title": "SWAMP"}"#
        XCTAssertEqual(try JSONDecoder().decode(Biome.self, from: Data(titled.utf8)).title, "SWAMP")
        let plain = #"{"name": "field", "obstacles": [], "props": []}"#
        XCTAssertNil(try JSONDecoder().decode(Biome.self, from: Data(plain.utf8)).enemies, "без поля — веса как были")
    }

    func testBiomeWithoutAmbienceHasNone() throws {
        let json = #"{"name": "quarry", "obstacles": [], "props": []}"#
        XCTAssertNil(try JSONDecoder().decode(Biome.self, from: Data(json.utf8)).ambience)
        // Без `ambience` движок тумана и частиц не добавляет; у демо-игры они в её пакете
        XCTAssertNil(WorldAmbience.style(for: "no_such_biome"))
        let style = try XCTUnwrap(WorldAmbience.style(for: "quarry"))
        XCTAssertEqual(style.fogAlpha, 0.12)
        guard case .rise = style.particles else { return XCTFail("в каменоломне поднимаются искры") }
    }

    func testMeleeSwingDefaultAndOverride() throws {
        func weapon(_ melee: String) throws -> WeaponDef {
            let json = """
            {"id": "axe", "name": "Axe", "sound": "shot", "damage": 2, "fireMs": 450, "magazine": 8, "reload": 1,
             "range": 85, "color": [1, 1, 1], "melee": \(melee)}
            """
            return try JSONDecoder().decode(WeaponDef.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try weapon(#"{"arc": 140}"#).melee?.swing, 1.1)
        XCTAssertEqual(try weapon(#"{"arc": 140, "swing": 1.9}"#).melee?.swing, 1.9)
    }

    /// Срубленное дерево (`crush`) не разваливается на куски: на сцене остаётся один ствол, который падает
    /// вокруг основания, а сам узел уходит из сцены и не мешает (тело снято)
    func testFallingTreeLeavesOneTrunk() {
        let parent = SKNode()
        let tree = CrateNode(key: "t", texture: SKTexture(), size: CGSize(width: 40, height: 100), hp: 1)
        tree.crush = 5
        var broken = false
        tree.onBreak = { _ in broken = true }
        parent.addChild(tree)
        tree.receiveShot(3, isCrit: false, from: CGPoint(x: -100, y: 0))
        XCTAssertTrue(broken, "добыча, как у ящика")
        XCTAssertNil(tree.parent)
        XCTAssertNil(tree.physicsBody)
        XCTAssertEqual(parent.children.count, 1, "только ствол, без кусков ящика")
        let trunk = parent.children[0] as? SKSpriteNode
        XCTAssertEqual(trunk?.anchorPoint.y ?? 0, 0.08, accuracy: 0.001, "падает вокруг основания")
    }

    /// Плевок: вид снаряда из данных (иглы дикобраза), без поля — кислота, как у плевальщика
    func testSpitEffectFromData() throws {
        let quill = try JSONDecoder().decode(EnemyDef.Special.self,
                                             from: Data(#"{"kind": "spit", "cooldown": 2, "effect": "quill", "color": [1, 1, 0.9]}"#.utf8))
        XCTAssertEqual(quill.effect, "quill")
        XCTAssertNotNil(quill.color)
        let acid = try JSONDecoder().decode(EnemyDef.Special.self, from: Data(#"{"kind": "spit", "cooldown": 2}"#.utf8))
        XCTAssertEqual(acid.effect, "acid")
        XCTAssertNil(acid.color)
    }

    /// Придавило деревом: за одного премии нет, дальше растёт быстрее числа зверей
    func testCrushBonus() {
        XCTAssertEqual(GameScene.crushBonus(1), 0)
        XCTAssertEqual(GameScene.crushBonus(2), 30)
        XCTAssertEqual(GameScene.crushBonus(3), 90)
        XCTAssertEqual(GameScene.crushBonus(4), 180)
    }
}
