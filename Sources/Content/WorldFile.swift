import CoreGraphics
import Foundation

/// Файл `content/world.json` (необязательный): погода и смена дня и ночи по волнам. Нет файла — нет ни того, ни другого.
/// Поля — `content/README.md`
struct WorldFile: Decodable {
    let weather: Weather?
    let dayCycle: DayCycle?

    /// С волны `first` раз в `waves` волн решается, какая погода: с шансом `chance` — одна из `kinds` по весам
    struct Weather: Decodable {
        let first: Int
        let chance: Double
        let waves: Int
        let kinds: [FieldCondition]
    }

    /// Фазы идут по кругу с первой волны, каждая — свои `waves` волн
    struct DayCycle: Decodable {
        let phases: [FieldCondition]
    }
}

/// Условие на поле — погода или время суток: что меняет в бою и как выглядит. Боссов не касается (кроме статусов, к которым
/// они и так нечувствительны): их бой настроен отдельно
struct FieldCondition: Decodable {
    let id: String
    /// Ключ перевода: баннер, вкладка «Герой и баффы»
    let title: String
    /// Ключ перевода: что меняется. Нет — условие ничего не меняет (ясный день): ни значка, ни строки во вкладке
    let details: String?
    /// Значок `ui_icons`
    let icon: String?
    /// Герою — тем же блоком, что усиления и проклятия, с общими потолками `perkCaps`
    let hero: StatEffect?
    let enemies: Enemies?
    /// Во сколько раз дольше держатся статусы на герое и врагах: `{"burn": 0.5}`
    let statuses: [String: Double]?
    /// Множитель шанса вещи с обычного врага
    let loot: Double?
    let look: Look?

    /// Погода: вес в рулетке, с какой волны и на каких картах бывает (нет — на всех)
    let weight: Double?
    let minWave: Int?
    let maps: [String]?
    /// Время суток: сколько волн длится
    let waves: Int?

    /// Множители обычных врагов; `weights` — кто выходит чаще (как `enemies` у биома), `elite` — шанс элиты
    struct Enemies: Decodable {
        let hp: Double?
        let damage: Double?
        let speed: Double?
        let elite: Double?
        let weights: [String: Double]?
    }

    struct Look: Decodable {
        let shade: Shade?
        let fog: ContentColor?
        let fogAlpha: CGFloat?
        let particles: Biome.Ambience.Particles?
    }

    /// Тьма или пелена: экран закрашен цветом `color` с плотностью `alpha`, вокруг героя — чистый круг радиуса `light`
    struct Shade: Decodable {
        let color: ContentColor
        let alpha: CGFloat
        let light: CGFloat
    }

    /// Есть ли о чём сказать игроку
    var isNotable: Bool { details != nil }
}

extension WorldFile {
    static let shape = PackShape.object([
        "weather": .object(["first": .any, "chance": .any, "waves": .any, "kinds": .list(FieldCondition.shape)]),
        "dayCycle": .object(["phases": .list(FieldCondition.shape)]),
    ])

    func validate(enemy: (String) -> Bool, map: (String) -> Bool) throws {
        func bad(_ why: String) -> ContentError { .badFile("world", why) }
        if let w = weather {
            if w.first < 1 || w.waves < 1 { throw bad("weather: first и waves — не меньше 1") }
            if !(0...1).contains(w.chance) { throw bad("weather.chance — от 0 до 1") }
            if w.kinds.isEmpty { throw bad("weather.kinds пуст") }
            for k in w.kinds where k.waves != nil { throw bad("\(k.id): waves — у времени суток, срок погоды — weather.waves") }
        }
        if let cycle = dayCycle {
            if cycle.phases.isEmpty { throw bad("dayCycle.phases пуст") }
            for p in cycle.phases {
                if (p.waves ?? 0) < 1 { throw bad("\(p.id): waves — сколько волн длится, не меньше 1") }
                if p.weight != nil || p.minWave != nil || p.maps != nil { throw bad("\(p.id): weight, minWave и maps — только у погоды") }
            }
        }
        var seen = Set<String>()
        for c in (weather?.kinds ?? []) + (dayCycle?.phases ?? []) {
            if !seen.insert(c.id).inserted { throw ContentError.duplicateID("world", c.id) }
            try c.validate(enemy: enemy, map: map)
        }
    }
}

extension FieldCondition {
    static let shape = PackShape.object([
        "id": .any, "title": .any, "details": .any, "icon": .any, "hero": .any, "statuses": .any, "loot": .any,
        "weight": .any, "minWave": .any, "maps": .any, "waves": .any,
        "enemies": .fields("hp", "damage", "speed", "elite", "weights"),
        "look": .object(["shade": .fields("color", "alpha", "light"), "fog": .any, "fogAlpha": .any,
                         "particles": Biome.Ambience.Particles.shape]),
    ])

    /// `file` — в каком файле пакета условие записано
    func validate(file: String = "world", enemy: (String) -> Bool, map: (String) -> Bool) throws {
        func bad(_ why: String) -> ContentError { .badFile(file, "\(id): \(why)") }
        // Максимум здоровья прыгал бы с каждой сменой погоды, и герой терял бы здоровье на ровном месте
        if let hero, hero.maxHpMult != 1 { throw bad("maxHpMult здесь нельзя") }
        for (name, mult) in statuses ?? [:] {
            if StatusKind(rawValue: name) == nil { throw ContentError.unknownID("\(file).\(id).statuses", name) }
            if mult < 0 { throw bad("statuses.\(name) — не меньше 0") }
        }
        for name in (enemies?.weights ?? [:]).keys where !enemy(name) { throw ContentError.unknownID("\(file).\(id).enemies.weights", name) }
        for name in maps ?? [] where !map(name) { throw ContentError.unknownID("\(file).\(id).maps", name) }
        for (name, mult) in [("hp", enemies?.hp), ("damage", enemies?.damage), ("speed", enemies?.speed)] {
            if let mult, mult <= 0 { throw bad("enemies.\(name) — больше 0") }
        }
        if (enemies?.elite ?? 1) < 0 || (loot ?? 1) < 0 || (weight ?? 1) < 0 { throw bad("elite, loot и weight — не меньше 0") }
        if let s = look?.shade, !(0...0.95).contains(s.alpha) || s.light < 60 { throw bad("shade: alpha — от 0 до 0.95, light — от 60") }
        let changes = hero != nil || enemies != nil || statuses != nil || loot != nil
        if changes, details == nil { throw bad("меняет бой, но без details — игрок не узнает") }
    }
}

/// Итог всех условий поля для боя; без условий — всё нейтрально
struct FieldModifiers {
    var enemyHP: CGFloat = 1
    var enemyDamage: CGFloat = 1
    var enemySpeed: CGFloat = 1
    var elite: Double = 1
    var loot: Double = 1
    var statuses: [StatusKind: Double] = [:]
    var weights: [String: Double] = [:]
    var hero: [StatEffect] = []

    init(_ conditions: [FieldCondition] = []) {
        for c in conditions {
            enemyHP *= CGFloat(c.enemies?.hp ?? 1)
            enemyDamage *= CGFloat(c.enemies?.damage ?? 1)
            enemySpeed *= CGFloat(c.enemies?.speed ?? 1)
            elite *= c.enemies?.elite ?? 1
            loot *= c.loot ?? 1
            for (name, mult) in c.statuses ?? [:] { if let kind = StatusKind(rawValue: name) { statuses[kind, default: 1] *= mult } }
            for (name, mult) in c.enemies?.weights ?? [:] { weights[name, default: 1] *= mult }
            if let h = c.hero { hero.append(h) }
        }
    }
}

/// Какая погода и какое время суток на волне — чистая логика: зависит только от волны, карты и зерна забега
enum WorldClock {
    struct Active {
        let condition: FieldCondition
        /// Сколько волн ещё держится, считая эту
        let wavesLeft: Int
    }

    static func phase(wave: Int, cycle: WorldFile.DayCycle?) -> Active? {
        guard let phases = cycle?.phases, !phases.isEmpty else { return nil }
        var rest = (max(1, wave) - 1) % phases.reduce(0) { $0 + ($1.waves ?? 1) }
        for p in phases {
            let length = p.waves ?? 1
            if rest < length { return Active(condition: p, wavesLeft: length - rest) }
            rest -= length
        }
        return nil
    }

    static func weather(wave: Int, map: String, seed: UInt64, rules: WorldFile.Weather?) -> Active? {
        guard let rules, wave >= rules.first else { return nil }
        let spell = (wave - rules.first) / rules.waves, day = (wave - rules.first) % rules.waves
        var rng = RunSeed.generator(seed, "weather", spell)
        guard Double.random(in: 0..<1, using: &rng) < rules.chance else { return nil }
        // Порог волны — по началу погоды: посреди срока она не меняется
        let start = wave - day
        let pool = rules.kinds.filter { ($0.minWave ?? 1) <= start && ($0.maps?.contains(map) ?? true) }
        return Weighted.pick(pool.map { $0.weight ?? 1 }, using: &rng).map { Active(condition: pool[$0], wavesLeft: rules.waves - day) }
    }
}
