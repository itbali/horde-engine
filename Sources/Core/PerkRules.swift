import CoreGraphics
import Foundation

// Чистая логика усилений забега: рулетка предложения, сочетания, потолки, эволюция оружия. Случайность — параметром,
// сцена только зовёт (`GameScene+Run`).

extension PerkDef {
    /// Вес в рулетке: свой, иначе по редкости (без неё — обычная)
    var offerWeight: Double { weight ?? (rarity ?? .common).weight }

    /// Проверка ссылок пакета
    static func validate(_ perks: [PerkDef], synergies: [SynergyDef], perk: (String) -> PerkDef?) throws {
        func bad(_ why: String) -> ContentError { .badFile("perks", why) }
        for p in perks {
            if let w = p.weight, w < 0 { throw bad("\(p.id): weight < 0") }
            for id in p.requires ?? [] {
                if id == p.id { throw bad("\(p.id): requires — само себя") }
                if perk(id) == nil { throw ContentError.unknownID("perks.\(p.id).requires", id) }
            }
        }
        var seen = Set<String>()
        for s in synergies {
            if !seen.insert(s.id).inserted { throw ContentError.duplicateID("perks.synergies", s.id) }
            if s.needs.count < 2 { throw bad("synergies.\(s.id): needs — не меньше двух усилений") }
            for id in s.needs {
                guard let p = perk(id) else { throw ContentError.unknownID("perks.synergies.\(s.id).needs", id) }
                if s.needs.filter({ $0 == id }).count > p.maxStacks { throw bad("synergies.\(s.id): \(id) столько раз не взять (maxStacks)") }
            }
            if s.effect == nil, s.reaction == nil { throw bad("synergies.\(s.id): нужен effect или reaction") }
            if let r = s.reaction {
                if r.when.isEmpty { throw bad("synergies.\(s.id).reaction.when пуст") }
                if r.radius <= 0 { throw bad("synergies.\(s.id).reaction.radius ≤ 0") }
                if r.kind != .spread, (r.damageShare ?? 0) <= 0 { throw bad("synergies.\(s.id).reaction: нужен damageShare") }
            }
        }
    }
}

extension RunPerk {
    var rarity: PerkRarity { def.rarity ?? .common }

    /// Что можно предложить: не взятое до предела, с выполненным `requires` и под оружие лоадаута
    /// (`loadout` nil — оружие не важно)
    static func eligible(taken: [RunPerk], loadout: [WeaponType]?, from pool: [RunPerk] = allCases) -> [RunPerk] {
        pool.filter { perk in
            guard taken.filter({ $0 == perk }).count < perk.maxStacks else { return false }
            guard (perk.def.requires ?? []).allSatisfy({ id in taken.contains { $0.rawValue == id } }) else { return false }
            guard let kind = perk.def.weapons, let loadout else { return true }
            return loadout.contains { ($0.def.melee != nil) == (kind == .melee) }
        }
    }

    /// До `count` разных усилений рулеткой по весам. В пакете без весов и редкостей — прежняя тасовка
    static func offer(taken: [RunPerk], loadout: [WeaponType]?, count: Int = 3, from pool: [RunPerk] = allCases,
                      using rng: inout some RandomNumberGenerator) -> [RunPerk] {
        var left = eligible(taken: taken, loadout: loadout, from: pool)
        guard pool.contains(where: { $0.def.weight != nil || $0.def.rarity != nil }) else {
            return Array(rng.shuffled(left).prefix(count))
        }
        let boost = max(1, GameRules.current.perkChoice?.evolutionBoost ?? 1)
        let wanted = boost > 1 ? WeaponEvolution.missing(loadout ?? [], taken: taken) : []
        var picked: [RunPerk] = []
        while picked.count < count,
              let index = Weighted.pick(left.map { $0.def.offerWeight * (wanted.contains($0.rawValue) ? boost : 1) }, using: &rng) {
            picked.append(left.remove(at: index))
        }
        return picked
    }
}

/// Перевыбор усилений в забеге — что уже сделано (`rules.json` → `perkTools`)
struct PerkToolState: Codable, Equatable {
    /// Сколько раз воспользовались: вид инструмента → раз
    var uses: [String: Int] = [:]
    /// Убранные до конца забега
    var banned: [String] = []
    /// Отложенное: точно будет в следующем выборе
    var held: String?
}

/// Инструменты окна выбора усиления: другие карточки, убрать карточку до конца забега, отложить её на следующий выбор
enum PerkTool: String, CaseIterable, CodingKey {
    case reroll, ban, hold

    var title: String {
        switch self {
        case .reroll: return L("REROLL")
        case .ban: return L("BANISH")
        case .hold: return L("HOLD")
        }
    }
}

extension GameRules.PerkTools {
    func rule(_ tool: PerkTool) -> Tool? {
        switch tool {
        case .reroll: return reroll
        case .ban: return ban
        case .hold: return hold
        }
    }

    /// Сколько раз ещё можно
    func left(_ tool: PerkTool, state: PerkToolState) -> Int {
        max(0, (rule(tool)?.perRun ?? 0) - (state.uses[tool.rawValue] ?? 0))
    }

    /// Цена следующего раза в монетах: первые `free` — бесплатно, дальше дорожает в `growth` раз
    func cost(_ tool: PerkTool, wave: Int, state: PerkToolState) -> Int {
        guard let rule = rule(tool), let cost = rule.cost else { return 0 }
        let paid = (state.uses[tool.rawValue] ?? 0) - (rule.free ?? 0)
        guard paid >= 0 else { return 0 }
        return Int((Double(cost.int(wave)) * pow(rule.growth ?? 1, Double(paid))).rounded())
    }
}

extension RunPerk {
    /// Карточки следующего выбора: отложенное — первым, убранного нет; `avoiding` — по возможности не те же, что сейчас
    static func roll(taken: [RunPerk], loadout: [WeaponType]?, tools: PerkToolState, avoiding: [RunPerk] = [], count: Int = 3,
                     from all: [RunPerk] = allCases, using rng: inout some RandomNumberGenerator) -> [RunPerk] {
        let pool = all.filter { !tools.banned.contains($0.rawValue) }
        let held = tools.held.flatMap { id in eligible(taken: taken, loadout: loadout, from: pool).first { $0.rawValue == id } }
        let start = held.map { [$0] } ?? []
        let fresh = pool.filter { !avoiding.contains($0) && !start.contains($0) }
        var result = start + offer(taken: taken, loadout: loadout, count: count - start.count, from: fresh, using: &rng)
        // Новых не хватило — добираем из показанных
        if result.count < count, !avoiding.isEmpty {
            result += offer(taken: taken, loadout: loadout, count: count - result.count, from: pool.filter { !result.contains($0) }, using: &rng)
        }
        return result
    }
}

/// Рулетка по весам: номер выпавшего, nil — выбирать не из чего
enum Weighted {
    static func pick(_ weights: [Double], using rng: inout some RandomNumberGenerator) -> Int? {
        let total = weights.reduce(0) { $0 + max(0, $1) }
        guard total > 0 else { return nil }
        var roll = rng.unit() * total
        for (i, w) in weights.enumerated() where w > 0 {
            roll -= w
            if roll < 0 { return i }
        }
        return weights.lastIndex { $0 > 0 }
    }
}

extension SynergyDef {
    /// Взято ли всё нужное
    func isComplete(_ taken: [String]) -> Bool {
        Dictionary(grouping: needs, by: { $0 }).allSatisfy { id, n in taken.filter { $0 == id }.count >= n.count }
    }

    static func active(_ taken: [RunPerk], all: [SynergyDef] = GameContent.current.synergies) -> [SynergyDef] {
        guard !all.isEmpty else { return [] }
        let ids = taken.map(\.rawValue)
        return all.filter { $0.isComplete(ids) }
    }

    /// Сочетание, которое соберётся, если взять `perk`, и остальные его части
    static func completed(by perk: RunPerk, taken: [RunPerk], all: [SynergyDef] = GameContent.current.synergies)
        -> (synergy: SynergyDef, others: [String])? {
        let ids = taken.map(\.rawValue)
        guard let s = all.first(where: { $0.needs.contains(perk.rawValue) && !$0.isComplete(ids) && $0.isComplete(ids + [perk.rawValue]) })
        else { return nil }
        var others = s.needs
        others.remove(at: others.firstIndex(of: perk.rawValue)!)
        return (s, others)
    }

    /// Подсказка карточки выбора: «+ Горючая смесь = Огненный вихрь»
    static func hint(for perk: RunPerk, taken: [RunPerk], all: [SynergyDef] = GameContent.current.synergies) -> String? {
        completed(by: perk, taken: taken, all: all).map { s, others in
            let names = others.map { id in GameContent.current.perk(id).map { L($0.title) } ?? id }.joined(separator: " + ")
            return L("+ %@ = %@", names, L(s.title))
        }
    }
}

/// Общие потолки сложения усилений, сочетаний и проклятий забега (`rules.json` → `perkCaps`). Ключ — имя поля эффекта;
/// для прибавок и множителей роста — потолок, для времени (`reloadMult`, `abilityCooldownMult`, `dashCooldownMult`) и
/// «раз в N» (`lifeOnKillEvery`, `shieldEvery`) — нижний предел. Вещи, прокачка и класс в потолок не входят
struct PerkCaps: Decodable {
    static let ceilings: Set<String> = [
        "critChance", "critDamage", "armor", "dodge", "extraPierce", "extraChain", "thorns",
        "fireRateMult", "pickupMult", "statusDurationMult", "regenMult", "maxHpMult", "damageMult", "coinMult",
        "moveSpeedMult", "rangeMult", "arcMult", "lowHpDamageMult", "fullHpDamageMult", "bossDamageMult",
        "versusStatus", "onHitChance", "onKillBlastChance", "onKillBlastShare",
    ]
    static let floors: Set<String> = ["reloadMult", "abilityCooldownMult", "dashCooldownMult", "lifeOnKillEvery", "shieldEvery"]

    let values: [String: Double]

    init(values: [String: Double]) { self.values = values }

    init(from decoder: Decoder) throws {
        values = try decoder.singleValueContainer().decode([String: Double].self)
        if let unknown = values.keys.sorted().first(where: { !Self.ceilings.contains($0) && !Self.floors.contains($0) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "нет потолка «\(unknown)»"))
        }
    }

    func limit<T: BinaryFloatingPoint>(_ value: T, _ key: String) -> T {
        guard let cap = values[key].map({ T($0) }) else { return value }
        return Self.floors.contains(key) ? max(value, cap) : min(value, cap)
    }

    private func limit(_ value: Int, _ key: String) -> Int { values[key].map { min(value, Int($0)) } ?? value }

    /// Сумма эффектов забега — в потолки (кроме боевых: их ограничивает `CombatExtras.clamp`)
    func clamp(_ e: inout StatEffect) {
        e.critChance = limit(e.critChance, "critChance"); e.critDamage = limit(e.critDamage, "critDamage")
        e.armor = limit(e.armor, "armor"); e.dodge = limit(e.dodge, "dodge")
        e.extraPierce = limit(e.extraPierce, "extraPierce"); e.extraChain = limit(e.extraChain, "extraChain")
        e.fireRateMult = limit(e.fireRateMult, "fireRateMult"); e.pickupMult = limit(e.pickupMult, "pickupMult")
        e.statusDurationMult = limit(e.statusDurationMult, "statusDurationMult"); e.regenMult = limit(e.regenMult, "regenMult")
        e.maxHpMult = limit(e.maxHpMult, "maxHpMult"); e.damageMult = limit(e.damageMult, "damageMult")
        e.coinMult = limit(e.coinMult, "coinMult"); e.moveSpeedMult = limit(e.moveSpeedMult, "moveSpeedMult")
        e.rangeMult = limit(e.rangeMult, "rangeMult"); e.reloadMult = limit(e.reloadMult, "reloadMult")
        e.abilityCooldownMult = limit(e.abilityCooldownMult, "abilityCooldownMult")
        e.dashCooldownMult = limit(e.dashCooldownMult, "dashCooldownMult")
    }
}

/// Все эффекты забега разом: усиления, собранные сочетания, проклятия событий
enum RunEffects {
    static func apply(_ effects: [StatEffect], caps: PerkCaps?, to stats: inout PlayerStats) {
        guard let caps else {
            // Без потолков — по одному, как раньше (здоровье округляется на каждом шаге)
            for e in effects { e.apply(to: &stats) }
            return
        }
        guard !effects.isEmpty else { return }
        var total = StatEffect()
        for e in effects { total.merge(e) }
        caps.clamp(&total)
        total.apply(to: &stats)
    }
}

/// Эволюция оружия в забеге: `weapons.json` → `evolvesInto`, `evolveNeeds`
enum WeaponEvolution {
    struct Offer {
        let from: WeaponType
        let to: WeaponType
    }

    /// Результат → первое оружие цепочки; заодно проверка ссылок
    static func roots(_ weapons: [WeaponDef]) throws -> [String: String] {
        let index = Dictionary(weapons.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var parent: [String: String] = [:]
        for w in weapons {
            guard let to = w.evolvesInto else {
                if w.evolveNeeds != nil { throw ContentError.badFile("weapons", "\(w.id): evolveNeeds без evolvesInto") }
                continue
            }
            guard let result = index[to] else { throw ContentError.unknownID("weapons.\(w.id).evolvesInto", to) }
            if !result.evolvedOnly { throw ContentError.badFile("weapons", "\(to): результат эволюции — нужен \"evolvedOnly\": true") }
            if let other = parent[to] { throw ContentError.badFile("weapons", "\(to): эволюция сразу из \(other) и \(w.id)") }
            if (w.evolveNeeds?.perks ?? []).isEmpty, w.evolveNeeds?.wave == nil {
                throw ContentError.badFile("weapons", "\(w.id): evolvesInto без evolveNeeds")
            }
            parent[to] = w.id
        }
        for w in weapons where w.evolvedOnly && parent[w.id] == nil {
            throw ContentError.badFile("weapons", "\(w.id): evolvedOnly, но никто в него не эволюционирует")
        }
        var out: [String: String] = [:]
        for id in parent.keys {
            var root = id, steps = 0
            while let up = parent[root] {
                root = up
                steps += 1
                if steps > weapons.count { throw ContentError.badFile("weapons", "\(id): эволюция по кругу") }
            }
            out[id] = root
        }
        return out
    }

    /// Дальность удара до и после, если выросла заметно (от 5%). Только ближний бой: стрельба и так бьёт за край экрана
    static func rangeGain(_ offer: Offer) -> (was: Int, now: Int)? {
        guard offer.from.def.melee != nil, offer.to.def.melee != nil else { return nil }
        let was = offer.from.packRange, now = offer.to.packRange
        return Double(now) >= Double(was) * 1.05 ? (was, now) : nil
    }

    /// Готовая эволюция: взяты все усиления и пройдена волна
    static func ready(_ loadout: [WeaponType], taken: [RunPerk], wave: Int) -> Offer? {
        let ids = taken.map(\.rawValue)
        for w in loadout {
            guard let into = w.def.evolvesInto, let to = WeaponType(rawValue: into), let needs = w.def.evolveNeeds,
                  wave >= needs.wave ?? 0 else { continue }
            let perks = Dictionary(grouping: needs.perks ?? [], by: { $0 })
            if perks.allSatisfy({ id, n in ids.filter { $0 == id }.count >= n.count }) { return Offer(from: w, to: to) }
        }
        return nil
    }

    /// Каких усилений не хватает (хотя бы одной штуки) до эволюции оружия лоадаута
    static func missing(_ loadout: [WeaponType], taken: [RunPerk]) -> Set<String> {
        var out = Set<String>()
        for w in loadout where w.def.evolvesInto != nil {
            for (id, n) in Dictionary(grouping: w.def.evolveNeeds?.perks ?? [], by: { $0 })
            where taken.filter({ $0.rawValue == id }).count < n.count { out.insert(id) }
        }
        return out
    }

    /// Строка на карточке усиления: для эволюции какого оружия оно нужно
    static func hint(for perk: RunPerk, taken: [RunPerk], loadout: [WeaponType]) -> String? {
        loadout.first { missing([$0], taken: taken).contains(perk.rawValue) }.map { L("Evolves: %@", $0.title) }
    }

    /// Лоадаут сохранения с эволюциями этого забега (`RunState.evolved`) — после «Продолжить» сцена новая
    static func apply(_ evolved: [String: String], to loadout: [WeaponType]) -> [WeaponType] {
        loadout.map { w in
            var now = w
            while let next = evolved[now.rawValue].flatMap(WeaponType.init(rawValue:)), next != now { now = next }
            return now
        }
    }
}
