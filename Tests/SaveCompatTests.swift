import XCTest
@testable import HordeEngine

/// Сохранение игрока читается без потерь: прогресс (`zs_ios_progression`), рюкзак и экипировка (`zs_ios_inventory`)
/// и история забегов (`zs_run_history`) — снимок «богатого» сохранения в `GoldenFixtures` (`<prefix>_save.json`).
/// У базового пакета (демо-игра) снимок записан 20.12.2026; у игры на движке — свой: правки движка не должны терять ни поле, ни вещь.
/// Рюкзак терпим к нечитаемым вещам (выкидывает молча) — поэтому отдельно сверяется число вещей.
final class SaveCompatTests: XCTestCase {

    struct SaveBundle: Codable {
        var progression: ProgressionData
        var inventory: InventoryData
        var history: RunHistory.Stored
        /// Сколько вещей было при записи (рюкзак + экипировка)
        var itemCount: Int
    }

    private var fixture: URL { GoldenFixtures.directory.appendingPathComponent("\(GoldenFixtures.prefix)_save.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    /// Сохранение «как у игрока со стажем»: всё оружие и навыки, классы, развилки, мастерство, задания, вещи всех видов
    private func richSave() -> SaveBundle {
        var p = ProgressionData()
        p.coins = 123_456
        p.maxWaveReached = 137
        p.lastSelectedWave = 120
        p.totalKills = 98_765
        p.upgradeLevels = Dictionary(uniqueKeysWithValues: UpgradeDef.all.map { ($0.id, min($0.maxLevel, 7)) })
        p.activeSkillCounts = Dictionary(uniqueKeysWithValues: SkillDef.all.map { ($0.id, 3) })
        p.unlockedWeapons = WeaponType.allCases.map(\.rawValue)
        p.weaponLoadout = Array(WeaponType.allCases.prefix(3).map(\.rawValue))
        p.skillLoadout = Array(SkillDef.all.prefix(4).map(\.id))
        p.selectedClass = PlayerClass.allCases.first?.rawValue
        p.classSelected = true
        p.defeatedBosses = BossType.allCases.map(\.rawValue)
        p.tutorialComplete = true
        p.dailyClaimed = "2026-12-19"
        p.dailyStreak = 4
        p.weaponKills = Dictionary(uniqueKeysWithValues: WeaponType.allCases.map { ($0.rawValue, 777) })
        p.classKills = Dictionary(uniqueKeysWithValues: PlayerClass.allCases.map { ($0.rawValue, 5000) })
        p.foundItems = ItemTemplate.all.prefix(40).map(\.id)
        p.claimedSets = EquipmentSets.all.prefix(2).map(\.id.rawValue)
        p.prestige = 2
        p.weekly = WeeklyState(week: "2026-W51", progress: ["killZombies": 1200, "runs": 3], claimed: ["runs"])
        p.enemyKills = Dictionary(uniqueKeysWithValues: Bestiary.all.prefix(10).map { ($0.id, 42) })
        p.bestiarySeen = Bestiary.all.map(\.id)
        p.skillLevels = Dictionary(uniqueKeysWithValues: SkillDef.all.filter { $0.requiredClass != nil }.map { ($0.id, 3) })
        for spec in ClassSpecs.all where spec.tier == 30 {
            p.specChoices["\(spec.classID)_30"] = spec.id
        }
        var inv = InventoryData()
        var rng = Golden.RNG(2026)
        for (i, t) in ItemTemplate.all.enumerated() {
            let item = ItemGenerator.make(from: t, modifier: 0.85 + Double(i % 7) * 0.05)
            if inv.equipment[t.type] == nil { inv.equipment[t.type] = item } else { inv.backpack.append(item) }
        }
        inv.backpack.shuffle(using: &rng)
        inv.locked = Set(inv.backpack.prefix(5).map(\.id))
        inv.seen = Set(inv.backpack.prefix(30).map(\.id))
        var history = RunHistory.Stored()
        for i in 0..<12 {
            history = RunHistory.adding(RunRecord(date: Date(timeIntervalSince1970: 1_766_000_000 + Double(i) * 3600),
                                                  startWave: 1 + i * 5, endWave: 10 + i * 7, kills: 300 + i * 40, coins: 900 + i,
                                                  seconds: 400 + i * 30, bosses: i % 3, playerClass: p.selectedClass,
                                                  weapons: p.weaponLoadout, died: i % 2 == 0, daily: i == 5), to: history, dailyWin: i == 5)
        }
        return SaveBundle(progression: p, inventory: inv, history: history,
                          itemCount: inv.backpack.count + inv.equipment.count)
    }

    /// JSON одной строкой на значение: ключи по порядку; массивы чисел и строк и пары «ключ, значение»
    /// (так JSONEncoder пишет словарь с ключом-перечислением) — без учёта порядка
    private func canonical(_ x: Any, _ path: String = "") -> String {
        if let d = x as? [String: Any] {
            return d.keys.sorted().map { canonical(d[$0]!, path + "." + $0) }.joined(separator: "\n")
        }
        if let a = x as? [Any] {
            if a.allSatisfy({ !($0 is [String: Any]) && !($0 is [Any]) }) {
                return path + "=[" + a.map { "\($0)" }.sorted().joined(separator: ",") + "]"
            }
            if a.count % 2 == 0, stride(from: 0, to: a.count, by: 2).allSatisfy({ a[$0] is String }) {
                var pairs: [String: Any] = [:]
                for i in stride(from: 0, to: a.count, by: 2) { pairs[a[i] as! String] = a[i + 1] }
                return canonical(pairs, path)
            }
            return a.enumerated().map { canonical($0.element, path + "[\($0.offset)]") }.joined(separator: "\n")
        }
        return path + "=\(x)"
    }

    func testSaveReadsWithoutLoss() throws {
        guard let raw = try? Data(contentsOf: fixture) else {
            try FileManager.default.createDirectory(at: fixture.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(richSave()).write(to: fixture)
            XCTFail("сохранение записано: \(fixture.path) — прогоните ещё раз")
            return
        }
        let save = try Self.decoder.decode(SaveBundle.self, from: raw)
        XCTAssertEqual(save.inventory.backpack.count + save.inventory.equipment.count, save.itemCount,
                       "вещи из сохранения выпали при чтении")
        // Прочитать и записать заново — тот же JSON: ни одно поле не потерялось и не поменялось
        // (сравнение без учёта порядка у множеств и словарей со строковыми ключами-перечислениями)
        let again = canonical(try JSONSerialization.jsonObject(with: try Self.encoder.encode(save)))
        let was = canonical(try JSONSerialization.jsonObject(with: raw))
        let a = was.split(separator: "\n"), b = again.split(separator: "\n")
        var diffs = 0
        for i in 0..<max(a.count, b.count) where diffs < 20 {
            let x = i < a.count ? String(a[i]) : "<нет>", y = i < b.count ? String(b[i]) : "<нет>"
            if x != y { XCTFail("строка \(i + 1): было \(x) стало \(y)"); diffs += 1 }
        }
        // Статы героя на этом сохранении считаются (вещи, комплекты, классы, развилки — по id из сохранения)
        let equipped = Array(save.inventory.equipment.values)
        let stats = PlayerStatsBuilder.build(playerClass: save.progression.selectedClass.flatMap(PlayerClass.init(rawValue:)),
                                             upgrades: save.progression.upgradeLevels, equipped: equipped,
                                             prestige: save.progression.prestige, classKills: save.progression.classKills,
                                             specs: ItemStats())
        XCTAssertGreaterThan(stats.maxHP, 0)
    }
}
