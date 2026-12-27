import CoreGraphics
import Foundation

/// Мини-карта (`encounters.json` → `dungeons`): подземелье, дупло, подвал. Этажи по порядку; зачищен — награда и выбор: глубже или
/// наверх с добычей. Волна на поверхности ждёт. Поля — `content/README.md`
struct DungeonDef: Decodable {
    let id: String
    /// Карта из `biomes.json`: фон, предметы, туман, кто водится. Обычно с `indoor`
    let map: String
    /// Ширина и высота этажа, единицы мира (нет — 1700×1200)
    let size: [CGFloat]?
    /// Картинки `encounters/`: стена по краю, ход вниз, выход наверх
    let wall: String?
    let down: String?
    let exit: String
    /// Условие на всех этажах — как погода в `world.json`: темнота, туман, эффект на героя и врагов
    let field: FieldCondition?
    let floors: [Floor]
    /// Этажи не кончаются: после последнего — снова он, но каждый раз сильнее на столько
    let deeper: Growth?

    struct Floor: Decodable {
        /// Сколько врагов выйдет, сколько из них элиты, сколько живых сразу (8), раз в сколько секунд выходит новый (1)
        let enemies: Int
        let elites: Int?
        let maxAlive: Int?
        let every: Double?
        /// На сколько волн враги сильнее, чем на поверхности
        let levels: Int?
        /// Мини-босс этажа (`bosses.json`): выходит, когда выпущена половина врагов
        let boss: String?
        /// Сколько на этаже препятствий (4), декора (6) и ящиков (1)
        let obstacles: Int?
        let props: Int?
        let crates: Int?
        let reward: RunEventDef.Reward?
    }

    struct Growth: Decodable {
        let levels: Int
        let enemies: Int?
    }

    /// Этаж `number` (с единицы) со всеми числами; nil — ниже ничего нет
    struct Plan: Equatable {
        let enemies: Int
        let elites: Int
        let maxAlive: Int
        let every: Double
        let levels: Int
        let boss: String?
    }

    func floor(_ number: Int) -> Floor? {
        guard number >= 1, number <= floors.count || deeper != nil else { return nil }
        return floors[min(number, floors.count) - 1]
    }

    func plan(_ number: Int) -> Plan? {
        guard let f = floor(number) else { return nil }
        let extra = max(0, number - floors.count)
        let enemies = f.enemies + extra * (deeper?.enemies ?? 0)
        return Plan(enemies: enemies, elites: min(enemies, f.elites ?? 0), maxAlive: f.maxAlive ?? 8, every: f.every ?? 1,
                    levels: (f.levels ?? 0) + extra * (deeper?.levels ?? 0), boss: f.boss)
    }

    var area: CGSize { CGSize(width: size?.first ?? 1700, height: size?.last ?? 1200) }

    /// Из скольких этажей этот: nil — этаж один или уже ниже дна (`deeper`), там «из скольких» было бы неправдой
    func total(at number: Int) -> Int? { floors.count > 1 && number <= floors.count ? floors.count : nil }

    /// «Этаж 1/3» — на плашке счётчика и в подписи хода
    func floorTitle(_ number: Int) -> String { total(at: number).map { L("Floor %d/%d", number, $0) } ?? L("Floor %d", number) }

    /// «Этаж 1 из 3» — баннер при спуске
    func floorBanner(_ number: Int) -> String { total(at: number).map { L("Floor %d of %d", number, $0) } ?? L("Floor %d", number) }
}

extension DungeonDef {
    static let shape = PackShape.object([
        "id": .any, "map": .any, "size": .any, "wall": .any, "down": .any, "exit": .any, "field": FieldCondition.shape,
        "floors": .list(.object([
            "enemies": .any, "elites": .any, "maxAlive": .any, "every": .any, "levels": .any, "boss": .any,
            "obstacles": .any, "props": .any, "crates": .any, "reward": RunEventDef.Reward.shape,
        ])),
        "deeper": .fields("levels", "enemies"),
    ])

    func validate(perk: (String) -> Bool, enemy: (String) -> Bool, skill: (String) -> Bool, map known: (String) -> Bool,
                  miniBoss: (String) -> Bool) throws {
        func bad(_ why: String) -> ContentError { .badFile("encounters", "dungeons.\(id): \(why)") }
        if !known(map) { throw ContentError.unknownID("encounters.dungeons.\(id).map", map) }
        // Меньше — герою негде уворачиваться, больше — врагов придётся искать
        if let size, size.count != 2 || size.contains(where: { !(900...4000).contains($0) }) { throw bad("size — [ширина, высота], каждая от 900 до 4000") }
        if floors.isEmpty { throw bad("floors пуст") }
        if down == nil, floors.count > 1 || deeper != nil { throw bad("этажей больше одного — нужна картинка down") }
        if let deeper, deeper.levels < 1 || (deeper.enemies ?? 0) < 0 { throw bad("deeper: levels — от 1, enemies — не меньше 0") }
        for (i, f) in floors.enumerated() {
            let name = "floors[\(i)]"
            if !(0...200).contains(f.enemies) || f.enemies == 0 && f.boss == nil { throw bad("\(name).enemies — от 1 до 200 (0 — только с boss)") }
            if let e = f.elites, !(0...f.enemies).contains(e) { throw bad("\(name).elites — от 0 до enemies") }
            if let n = f.maxAlive, !(1...40).contains(n) { throw bad("\(name).maxAlive — от 1 до 40") }
            if let t = f.every, t <= 0 { throw bad("\(name).every — больше 0") }
            if (f.levels ?? 0) < 0 { throw bad("\(name).levels — не меньше 0") }
            if let b = f.boss, !miniBoss(b) { throw bad("\(name).boss — нет такого мини-босса: \(b)") }
            for (key, n) in [("obstacles", f.obstacles), ("props", f.props), ("crates", f.crates)] {
                if let n, !(0...30).contains(n) { throw bad("\(name).\(key) — от 0 до 30") }
            }
            if let reward = f.reward {
                if reward.isEmpty { throw bad("\(name).reward пуст") }
                try reward.validate(field: "encounters.dungeons.\(id)", perk: perk, skill: skill)
            }
        }
        if let field {
            if field.waves != nil || field.weight != nil || field.minWave != nil || field.maps != nil { throw bad("field: waves, weight, minWave и maps здесь не нужны") }
            try field.validate(file: "encounters", enemy: enemy, map: known)
        }
    }
}
