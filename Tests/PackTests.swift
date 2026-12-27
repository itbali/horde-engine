import XCTest
import SpriteKit
@testable import HordeEngine

/// Пакеты игры (content/*.json): каждый — базовый и пакеты скинов — читается, ссылки сходятся,
/// картинки и звуки, которые он запрашивает, есть в скине или в базе
final class PackTests: XCTestCase {

    func testEveryPackLoads() throws {
        for id in ["base"] + PackTestSupport.skinIDs() where id == "base" || PackTestSupport.hasContent(id) {
            XCTAssertNoThrow(try PackTestSupport.load(id), "пакет \(id)")
        }
    }

    /// Картинка, которой нет ни в скине, ни в базе, роняет игру при первом появлении врага (`AssetStore.texture`).
    /// Базовый пакет (демо-игра) — только в сборке без своего пакета: сборка другой игры (скин со своим `content/`) базовое
    /// содержимое не грузит и его картинки может вырезать из бандла (Timber Fury — scripts/prune_bundle.py)
    func testEveryPackArtExists() throws {
        let otherGame = PackTestSupport.hasContent(Skin.current.id)
        for id in ["base"] + PackTestSupport.skinIDs() where id == "base" ? !otherGame : PackTestSupport.hasContent(id) {
            let pack = try PackTestSupport.load(id)
            let roots = id == "base" ? ["assets"] : ["skins/" + id, "assets"]
            func exists(_ rel: String) -> Bool {
                roots.contains { FileManager.default.fileExists(atPath: PackTestSupport.bundle.appendingPathComponent("\($0)/\(rel)").path) }
            }
            for w in pack.weapons { XCTAssertTrue(exists("weapons/\(w.icon).webp"), "\(id): нет иконки ствола \(w.icon)") }
            for e in pack.enemies { XCTAssertTrue(exists("enemies/\(e.sprite).webp"), "\(id): нет спрайта врага \(e.sprite)") }
            for b in pack.bosses { XCTAssertTrue(exists("enemies/boss_\(b.sprite).webp"), "\(id): нет спрайта босса \(b.sprite)") }
            for biome in pack.biomes.biomes {
                XCTAssertTrue(exists("backgrounds/bg_\(biome.name).webp"), "\(id): нет фона биома \(biome.name)")
                for item in biome.obstacles { XCTAssertTrue(exists("obstacles/\(item.name).webp"), "\(id): нет препятствия \(item.name)") }
                for item in biome.props { XCTAssertTrue(exists("props/\(item.name).webp"), "\(id): нет декора \(item.name)") }
            }
            for k in pack.encounters?.kinds ?? [] {
                for sprite in [k.sprite, k.hidden?.sprite].compactMap({ $0 }) {
                    XCTAssertTrue(exists("encounters/\(sprite).webp"), "\(id): нет картинки встречи \(sprite)")
                }
                XCTAssertTrue(exists("ui_icons/\(k.icon).webp"), "\(id): нет значка встречи \(k.icon)")
            }
            for c in pack.companions?.companions ?? [] {
                XCTAssertTrue(exists("companions/\(c.sprite).webp"), "\(id): нет картинки спутника \(c.sprite)")
            }
            for d in pack.encounters?.dungeons ?? [] {
                for sprite in [d.wall, d.down, d.exit].compactMap({ $0 }) {
                    XCTAssertTrue(exists("encounters/\(sprite).webp"), "\(id): нет картинки мини-карты \(sprite)")
                }
                if let icon = d.field?.icon { XCTAssertTrue(exists("ui_icons/\(icon).webp"), "\(id): нет значка условия \(icon)") }
            }
        }
    }

    /// Замах в крови (`<замах>_damage`) — тот же замах: анимация `attack`, столько же кадров, иначе набор молча не сыграет
    func testWoundedAttacksMatch() throws {
        for skin in Set(["hero"] + GameContent.current.classes.map(\.skin)).sorted() {
            for folder in CharacterAttack.folders(skin: skin) {
                let wounded = folder + CharacterAttack.damagedSuffix
                guard AssetStore.data(subdirectory: "characters/" + wounded, "meta", ext: "json") != nil else { continue }
                let own = try XCTUnwrap(CharacterFrameSet.load(skin: folder), "\(wounded): нет самого замаха \(folder)")
                let hurt = try XCTUnwrap(CharacterFrameSet.load(skin: wounded), "\(wounded): битый meta.json или не хватает кадров")
                XCTAssertEqual(hurt.animations["attack"]?.count, own.animations["attack"]?.count, wounded)
            }
        }
    }

    /// Перевод (базы и каждого скина) держит те же спецификаторы формата, что и ключ: лишний или потерянный
    /// `%d`/`%@` в `L(key, args…)` — мусор на экране или падение `String(format:)`. «25% faster» без
    /// аргументов — не спецификатор (пробел как флаг не считаем)
    func testTranslationsKeepFormatSpecifiers() throws {
        let regex = try NSRegularExpression(pattern: #"%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[dfs@]|%%"#)
        func specs(_ text: String) -> [String] {
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        }
        let dirs = ["assets/i18n"] + PackTestSupport.skinIDs().map { "skins/\($0)/i18n" }
        var checked = 0
        for dir in dirs {
            let url = PackTestSupport.bundle.appendingPathComponent(dir)
            for file in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] where file.hasSuffix(".json") {
                let data = try Data(contentsOf: url.appendingPathComponent(file))
                let table = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: String], "\(dir)/\(file)")
                for (key, value) in table {
                    XCTAssertEqual(specs(value), specs(key), "\(dir)/\(file): «\(key)» → «\(value)»")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 500)
    }

    /// Ошибки пакета называются по-человечески: файл, поле, id
    func testBrokenPackReportsWhatIsWrong() throws {
        let base = { (name: String) in
            try? Data(contentsOf: PackTestSupport.bundle.appendingPathComponent("assets/content/\(name).json"))
        }
        func load(replacing file: String, with json: String) -> String {
            do {
                _ = try GameContent { $0 == file ? Data(json.utf8) : base($0) }
                return "без ошибки"
            } catch { return "\(error)" }
        }
        XCTAssertTrue(load(replacing: "enemies", with: #"{"golden": "nobody", "enemies": []}"#).contains("enemies"))
        let unknownSpawn = #"{"golden": "a", "enemies": [{"id": "a", "name": "A", "hp": 1, "speed": 1, "height": 1, "damage": 1, "weight": 1, "unlockWave": 1, "onDeath": [{"kind": "spawn", "enemy": "ghost_of_nobody", "count": 1, "radius": 1}]}]}"#
        XCTAssertTrue(load(replacing: "enemies", with: unknownSpawn).contains("ghost_of_nobody"))
        XCTAssertTrue(load(replacing: "weapons", with: #"{"starting": "nope", "weapons": []}"#).contains("weapons"))
    }

    /// Ближний бой: удар достаёт врага перед героем в пределах дальности и не трогает того, кто сзади или далеко
    func testMeleeHitsOnlyInsideTheArc() throws {
        let json = #"{"id": "test_axe", "name": "Axe", "melee": {"arc": 120}, "damage": 3, "fireMs": 400, "magazine": 5, "reload": 1, "range": 80, "color": [1, 1, 1], "sound": "shot_heavy"}"#
        let axe = WeaponType(def: try JSONDecoder().decode(WeaponDef.self, from: Data(json.utf8)))
        let hero = PlayerEntity(playerClass: nil, weapon: axe)
        hero.position = .zero
        let enemy = EnemyType.allCases.first { !$0.isSummonOnly }!
        func dummy(_ x: CGFloat, _ y: CGFloat) -> EnemyEntity {
            let z = EnemyEntity(type: enemy, wave: 1, target: hero)
            z.position = CGPoint(x: x, y: y)
            return z
        }
        let front = dummy(90, 0), behind = dummy(-90, 0), far = dummy(400, 0), side = dummy(60, 60), outside = dummy(30, 80)
        hero.weapon.targetProvider = { [front, behind, far, side, outside] }
        let struck = hero.weapon.strike(from: .zero, angle: 0, melee: axe.def.melee!, stats: axe.stats)
        XCTAssertEqual(struck, 2, "перед героем: вплотную спереди и сбоку в дуге")
        XCTAssertLessThan(front.hp, front.maxHP)
        XCTAssertLessThan(side.hp, side.maxHP)
        XCTAssertEqual(behind.hp, behind.maxHP)
        XCTAssertEqual(far.hp, far.maxHP)
        XCTAssertEqual(outside.hp, outside.maxHP, "69° — вне дуги 120°")
    }
}

/// Дымовой прогон содержимого текущего пакета — без имён какой-либо игры, поэтому годится для любой:
/// `xcodebuild test … -only-testing:<цель тестов>/PackSmokeTests GAME_SKIN=<пакет>`
final class PackSmokeTests: XCTestCase {

    func testEveryEnemyLivesAndDies() {
        let hero = PlayerEntity(playerClass: nil)
        for type in EnemyType.allCases {
            for distance: CGFloat in [60, 250, 600] {
                let z = EnemyEntity(type: type, wave: 30, target: hero)
                z.position = .zero
                hero.position = CGPoint(x: distance, y: 0)
                for _ in 0..<30 { z.updateComponents(deltaTime: 1.0 / 30) }
                z.takeDamage(z.maxHP * 10)
                XCTAssertTrue(z.isDead, "\(type) не умирает")
            }
        }
    }

    func testEveryBossFights() {
        let hero = PlayerEntity(playerClass: nil)
        for type in BossType.allCases {
            let boss = BossEntity(type: type, wave: type.isMini ? 15 : 10, target: hero)
            var summoned = 0
            boss.onSummon = { _, count in summoned += count }
            for distance: CGFloat in [80, 400] {
                boss.position = .zero
                hero.position = CGPoint(x: distance, y: 0)
                // Механика крутится внутри updateComponents, как в сцене
                for _ in 0..<300 { boss.updateComponents(deltaTime: 1.0 / 30) }
            }
            XCTAssertGreaterThan(boss.maxHP, 0, "\(type)")
            if type.stats.summons != nil { XCTAssertGreaterThan(summoned, 0, "\(type) не призывает за 20 с") }
        }
        XCTAssertFalse(BossType.rotation.isEmpty)
        XCTAssertNotNil(BossType.forWave(10))
        XCTAssertNotNil(BossType.miniForWave(5))
    }

    /// Каждый ствол пакета стреляет снарядом или бьёт вплотную
    func testEveryWeaponAttacks() {
        for type in WeaponType.allCases {
            let hero = PlayerEntity(playerClass: nil, weapon: type)
            hero.position = .zero
            let enemy = EnemyType.allCases.first { !$0.isSummonOnly }!
            let target = EnemyEntity(type: enemy, wave: 1, target: hero)
            target.position = CGPoint(x: min(type.stats.range * 0.5, 60), y: 0)
            hero.weapon.targetProvider = { [target] }
            var shots = 0
            hero.weapon.fireProjectile = { _, _, _ in shots += 1 }
            for _ in 0..<60 { hero.weapon.update(deltaTime: 1.0 / 30) }
            if type.def.melee != nil {
                XCTAssertLessThan(target.hp, target.maxHP, "\(type): удар не достал")
            } else {
                XCTAssertGreaterThan(shots, 0, "\(type): не стреляет")
            }
        }
        XCTAssertTrue(WeaponType.allCases.contains(.starting))
    }
}
