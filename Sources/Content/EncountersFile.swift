import CoreGraphics
import Foundation

/// Файл `content/encounters.json` (необязательный): задачи посреди волны, редкие гости и тайники.
/// С волны `first` на каждой обычной волне с шансом `chance` — одна встреча из `kinds` по весам. Поля — `content/README.md`
struct EncountersFile: Decodable {
    let first: Int
    let chance: Double
    let kinds: [EncounterDef]
    /// Мини-карты, в которые ведут встречи вида `portal`
    let dungeons: [DungeonDef]?
}

struct EncounterDef: Decodable {
    enum Kind: String, Decodable, CaseIterable {
        /// Удержать точку `seconds` секунд: налётчики идут на неё, а не на героя
        case defend
        /// Проводить повозку `distance` точек: едет, пока герой рядом
        case escort
        /// Закрыть (разбить) `count` гнёзд, из которых лезут враги
        case nests
        /// Сундук с испытанием: постоял рядом — выходят `count` врагов, перебить всех за `seconds`
        case trial
        /// Гость с вариантами на выбор — то же окно, что у событий между волнами
        case merchant
        /// Ход в мини-карту `dungeon`: постоял рядом — герой внутри, волна ждёт
        case portal

        /// Задача, а не гость
        var isTask: Bool { self != .merchant }
        /// Начинается не с первого шага в круг, а когда герой в нём постоял
        var needsDwell: Bool { self == .trial || self == .merchant || self == .portal }
    }

    let id: String
    let kind: Kind
    /// Ключи перевода: баннер и строка под боем
    let title: String
    let details: String
    /// Значок `ui_icons` — у задачи в HUD, в инвентаре, в окне гостя
    let icon: String
    /// Картинка `encounters/<sprite>.webp` и её рост в мире
    let sprite: String
    let height: CGFloat?
    /// Вес в рулетке, с какой волны и на каких картах бывает (нет — на всех)
    let weight: Double?
    let minWave: Int?
    let maps: [String]?
    /// Сколько ждёт героя, с (нет — 45)
    let wait: Double?
    /// Срок задачи, с: точку — столько держать, остальное — успеть
    let seconds: Double?
    /// Прочность точки, повозки или одного гнезда на первой волне; дальше растёт вместе с врагами
    let hp: Int?
    let distance: CGFloat?
    let speed: CGFloat?
    let count: Int?
    /// Испытание: сколько из `count` — элита
    let elites: Int?
    let raiders: Raiders?
    let hidden: Hidden?
    let reward: RunEventDef.Reward?
    let choices: [RunEventDef.Choice]?
    /// Ход: куда ведёт (`dungeons[].id`)
    let dungeon: String?

    /// Кто мешает: раз в `every` секунд выходит враг (у гнёзд — из каждого), живых не больше `cap`
    struct Raiders: Decodable {
        let every: Double
        let cap: Int
    }

    /// Тайник: встреча стоит за преградой `sprite`, пока её не разобьют; `hint` — ключ перевода намёка при начале волны
    struct Hidden: Decodable {
        let sprite: String
        let height: CGFloat?
        let hp: Int
        let hint: String?
    }

    static let defaultWait: TimeInterval = 45
    static let defaultHeight: CGFloat = 84

    /// Окно гостя — событие с теми же вариантами: и показ, и проклятия в записи забега работают как у событий
    var event: RunEventDef? {
        choices.map { RunEventDef(id: id, title: title, details: details, icon: icon, weight: nil, minWave: nil, choices: $0) }
    }
}

extension EncountersFile {
    static let shape: PackShape = {
        let reward = RunEventDef.Reward.shape
        let outcome = PackShape.object(["weight": .any, "details": .any, "reward": reward, "ambush": .fields("enemy", "count"),
                                        "curse": .fields("effect", "waves", "title", "details", "icon")])
        let choice = PackShape.object(["title": .any, "details": .any, "cost": .fields("coins", "hpShare"), "outcomes": .list(outcome)])
        let kind = PackShape.object([
            "id": .any, "kind": .any, "title": .any, "details": .any, "icon": .any, "sprite": .any, "height": .any, "weight": .any,
            "minWave": .any, "maps": .any, "wait": .any, "seconds": .any, "hp": .any, "distance": .any, "speed": .any, "count": .any,
            "elites": .any, "raiders": .fields("every", "cap"), "hidden": .fields("sprite", "height", "hp", "hint"),
            "reward": reward, "choices": .list(choice), "dungeon": .any,
        ])
        return .object(["first": .any, "chance": .any, "kinds": .list(kind), "dungeons": .list(DungeonDef.shape)])
    }()

    func validate(perk: (String) -> Bool, enemy: (String) -> Bool, skill: (String) -> Bool, map: (String) -> Bool,
                  miniBoss: (String) -> Bool) throws {
        if first < 1 { throw ContentError.badFile("encounters", "first — не меньше 1") }
        if !(0...1).contains(chance) { throw ContentError.badFile("encounters", "chance — от 0 до 1") }
        if kinds.isEmpty { throw ContentError.badFile("encounters", "kinds пуст") }
        var seen = Set<String>()
        for k in kinds {
            if !seen.insert(k.id).inserted { throw ContentError.duplicateID("encounters", k.id) }
            try k.validate(perk: perk, enemy: enemy, skill: skill, map: map)
        }
        var places = Set<String>()
        for d in dungeons ?? [] {
            if !places.insert(d.id).inserted { throw ContentError.duplicateID("encounters.dungeons", d.id) }
            try d.validate(perk: perk, enemy: enemy, skill: skill, map: map, miniBoss: miniBoss)
        }
        let targets = Set(kinds.compactMap(\.dungeon))
        if let lost = targets.subtracting(places).min() { throw ContentError.unknownID("encounters.dungeon", lost) }
        if let idle = places.subtracting(targets).min() { throw ContentError.badFile("encounters", "в мини-карту \(idle) не ведёт ни один portal") }
    }
}

extension EncounterDef {
    /// Каким видам что нужно; лишнее поле — тоже ошибка: оно ничего бы не делало
    private var needs: (required: Set<String>, optional: Set<String>) {
        switch kind {
        case .defend: return (["seconds", "hp", "raiders", "reward"], [])
        case .escort: return (["seconds", "hp", "distance", "reward"], ["speed", "raiders"])
        case .nests: return (["seconds", "hp", "count", "raiders", "reward"], [])
        case .trial: return (["seconds", "count", "reward"], ["elites", "hidden"])
        case .merchant: return (["choices"], ["hidden"])
        case .portal: return (["dungeon"], ["hidden"])
        }
    }

    fileprivate func validate(perk: (String) -> Bool, enemy: (String) -> Bool, skill: (String) -> Bool, map: (String) -> Bool) throws {
        func bad(_ why: String) -> ContentError { .badFile("encounters", "\(id): \(why)") }
        let given = Set([("seconds", seconds != nil), ("hp", hp != nil), ("distance", distance != nil), ("speed", speed != nil),
                         ("count", count != nil), ("elites", elites != nil), ("raiders", raiders != nil), ("hidden", hidden != nil),
                         ("reward", reward != nil), ("choices", choices != nil), ("dungeon", dungeon != nil)].filter(\.1).map(\.0))
        if let missing = needs.required.subtracting(given).min() { throw bad("для \(kind.rawValue) нужно поле \(missing)") }
        if let extra = given.subtracting(needs.required).subtracting(needs.optional).min() { throw bad("поле \(extra) у \(kind.rawValue) ничего не делает") }

        for (name, value) in [("seconds", seconds), ("wait", wait), ("distance", distance.map(Double.init)), ("speed", speed.map(Double.init)),
                              ("height", height.map(Double.init)), ("raiders.every", raiders?.every)] {
            if let value, value <= 0 { throw bad("\(name) — больше 0") }
        }
        if let hp, hp < 1 { throw bad("hp — от 1") }
        if let hidden, hidden.hp < 1 { throw bad("hidden.hp — от 1") }
        if let raiders, !(1...30).contains(raiders.cap) { throw bad("raiders.cap — от 1 до 30") }
        if let count, !(1...(kind == .nests ? 6 : 30)).contains(count) { throw bad("count — от 1 до \(kind == .nests ? 6 : 30)") }
        if let elites, elites < 0 || elites > count ?? 0 { throw bad("elites — от 0 до count") }
        if (weight ?? 1) < 0 { throw bad("weight — не меньше 0") }
        for name in maps ?? [] where !map(name) { throw ContentError.unknownID("encounters.\(id).maps", name) }
        if let reward {
            if reward.isEmpty { throw bad("reward пуст") }
            try reward.validate(field: "encounters.\(id)", perk: perk, skill: skill)
        }
        try event?.validate(file: "encounters", perk: perk, enemy: enemy, skill: skill)
    }
}

/// Какая встреча на волне и куда едет повозка — чистая логика
enum Encounters {
    /// Зависит только от зерна забега, волны и карты: выход из игры встречу не меняет
    static func pick(wave: Int, map: String, seed: UInt64, file: EncountersFile?) -> EncounterDef? {
        guard let file, wave >= file.first else { return nil }
        var rng = RunSeed.generator(seed, "encounter", wave)
        guard Double.random(in: 0..<1, using: &rng) < file.chance else { return nil }
        let pool = file.kinds.filter { ($0.minWave ?? 1) <= wave && ($0.maps?.contains(map) ?? true) }
        return Weighted.pick(pool.map { $0.weight ?? 1 }, using: &rng).map { pool[$0] }
    }

    /// Куда повозке повернуть: ближе всего к пути `course`, но не дёргаясь от нынешнего `heading`; `blocked` — занято ли
    /// направление. Занято всё — прямо, чтобы не встать навсегда
    static func turn(course: CGFloat, heading: CGFloat, blocked: (CGFloat) -> Bool) -> CGFloat {
        func gap(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(atan2(sin(a - b), cos(a - b))) }
        let free = (0..<18).map { course + CGFloat($0) * .pi / 9 }.filter { !blocked($0) }
        return free.min { gap($0, course) + 0.5 * gap($0, heading) < gap($1, course) + 0.5 * gap($1, heading) } ?? course
    }
}
