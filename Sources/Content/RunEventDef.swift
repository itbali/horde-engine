import CoreGraphics
import Foundation

/// Файл `content/events.json` (необязательный): события между волнами — после волны `first` и через каждые `every`,
/// с шансом `chance`; не после волн с выбором усиления, босса и мини-босса (`RunEvents.isDue`)
struct RunEventsFile: Decodable {
    let every: Int
    let first: Int
    let chance: Double
    let events: [RunEventDef]
}

struct RunEventDef: Decodable {
    let id: String
    let title: String
    let details: String
    let icon: String
    let weight: Double?
    let minWave: Int?
    let choices: [Choice]

    struct Choice: Decodable {
        let title: String
        let details: String?
        let cost: Cost?
        let outcomes: [Outcome]?

        /// Бесплатный отказ: ничего не стоит и ничего не делает (`outcomes` нет или в них пусто)
        var isDecline: Bool { (cost?.isFree ?? true) && (outcomes ?? []).allSatisfy(\.isEmpty) }
    }

    struct Cost: Decodable {
        let coins: Int?
        /// Доля максимума здоровья (не убивает: не хватает здоровья — выбор закрыт)
        let hpShare: Double?
        var isFree: Bool { (coins ?? 0) <= 0 && (hpShare ?? 0) <= 0 }
    }

    struct Outcome: Decodable {
        let weight: Double?
        /// Ключ перевода: что случилось (в окне итога)
        let details: String?
        let reward: Reward?
        let curse: Curse?
        let ambush: Ambush?

        var isEmpty: Bool { (reward?.isEmpty ?? true) && curse == nil && ambush == nil && details == nil }
    }

    struct Reward: Decodable {
        let coins: Int?
        /// До 1 включительно — доля максимума здоровья, больше — HP
        let heal: Double?
        /// Редкость (случайное такое усиление) или id усиления
        let perk: String?
        let item: ItemRarity?
        let buff: String?
        let ability: Ability?

        var isEmpty: Bool { coins == nil && heal == nil && perk == nil && item == nil && buff == nil && ability == nil }

        struct Ability: Decodable { let id: String; let count: Int }
    }

    struct Curse: Decodable {
        let effect: StatEffect
        let waves: Int
        /// Ключи перевода и значок для окна итога и вкладки «Герой и баффы»
        let title: String?
        let details: String?
        let icon: String?
    }

    struct Ambush: Decodable { let enemy: String; let count: Int }
}

extension RunEventsFile {
    static let maxChoices = 3

    func validate(perk: (String) -> Bool, enemy: (String) -> Bool, skill: (String) -> Bool) throws {
        func bad(_ why: String) -> ContentError { .badFile("events", why) }
        if every < 1 || first < 1 { throw bad("every и first — не меньше 1") }
        if !(0...1).contains(chance) { throw bad("chance — от 0 до 1") }
        if events.isEmpty { throw bad("пустой список") }
        var seen = Set<String>()
        for e in events {
            if !seen.insert(e.id).inserted { throw ContentError.duplicateID("events", e.id) }
            let real = e.choices.filter { !$0.isDecline }
            if real.isEmpty || real.count > Self.maxChoices || e.choices.count - real.count > 1 {
                throw bad("\(e.id): choices — от 1 до \(Self.maxChoices) и не больше одного отказа")
            }
            for c in real {
                if (c.outcomes ?? []).isEmpty { throw bad("\(e.id): «\(c.title)» стоит, но без outcomes") }
                if let hp = c.cost?.hpShare, !(0..<1).contains(hp) { throw bad("\(e.id): hpShare — от 0 до 1") }
                if !(c.outcomes ?? []).contains(where: { ($0.weight ?? 1) > 0 }) { throw bad("\(e.id): у всех outcomes вес 0") }
                for o in c.outcomes ?? [] {
                    let field = "events.\(e.id)"
                    if let p = o.reward?.perk, PerkRarity(rawValue: p) == nil, !perk(p) { throw ContentError.unknownID(field + ".perk", p) }
                    if let b = o.reward?.buff, PlayerBuff(rawValue: b) == nil { throw ContentError.unknownID(field + ".buff", b) }
                    if let a = o.reward?.ability, !skill(a.id) { throw ContentError.unknownID(field + ".ability", a.id) }
                    if let a = o.ambush, !enemy(a.enemy) { throw ContentError.unknownID(field + ".ambush", a.enemy) }
                    if let a = o.ambush, !(1...30).contains(a.count) { throw bad("\(e.id): ambush.count — от 1 до 30") }
                    if let c = o.curse, c.waves < 1 { throw bad("\(e.id): curse.waves < 1") }
                }
            }
        }
    }
}

/// Когда событие и какое — чистая логика
enum RunEvents {
    static func isDue(after wave: Int, file: RunEventsFile?, waves: GameRules.Waves, choice: GameRules.PerkChoice?) -> Bool {
        guard let file, wave >= file.first, (wave - file.first) % file.every == 0 else { return false }
        return !waves.isBossWave(wave) && !waves.isMiniBossWave(wave) && choice?.isDue(after: wave, boss: false) != true
    }

    /// Событие рулеткой по весам: с `minWave`, не то же, что в прошлый раз (если есть другое)
    static func pick(_ events: [RunEventDef], wave: Int, last: String?, using rng: inout some RandomNumberGenerator) -> RunEventDef? {
        let open = events.filter { ($0.minWave ?? 1) <= wave }
        let fresh = open.filter { $0.id != last }
        let pool = fresh.isEmpty ? open : fresh
        return Weighted.pick(pool.map { $0.weight ?? 1 }, using: &rng).map { pool[$0] }
    }

    static func outcome(_ choice: RunEventDef.Choice, using rng: inout some RandomNumberGenerator) -> RunEventDef.Outcome? {
        outcomeIndex(choice, using: &rng).flatMap { choice.outcomes?[$0] }
    }

    static func outcomeIndex(_ choice: RunEventDef.Choice, using rng: inout some RandomNumberGenerator) -> Int? {
        Weighted.pick((choice.outcomes ?? []).map { $0.weight ?? 1 }, using: &rng)
    }

    /// Цена в HP: вверх до целого
    static func hpCost(_ cost: RunEventDef.Cost?, maxHP: Int) -> Int {
        Int((Double(maxHP) * (cost?.hpShare ?? 0)).rounded(.up))
    }

    static func canPay(_ cost: RunEventDef.Cost?, coins: Int, hp: Int, maxHP: Int) -> Bool {
        coins >= cost?.coins ?? 0 && (cost?.hpShare ?? 0 <= 0 || hp > hpCost(cost, maxHP: maxHP))
    }
}

extension RunEvents {
    /// Усиление-награда: `id` — редкость (случайное такое) или само усиление. Такого уже не взять — любое доступное
    static func perk(_ id: String, taken: [RunPerk], loadout: [WeaponType], from pool: [RunPerk] = RunPerk.allCases,
                     using rng: inout some RandomNumberGenerator) -> RunPerk? {
        let open = RunPerk.eligible(taken: taken, loadout: loadout, from: pool)
        let exact: [RunPerk]
        if let rarity = PerkRarity(rawValue: id) {
            exact = open.filter { $0.rarity == rarity }
        } else {
            exact = pool.filter { p in p.rawValue == id && taken.filter { $0 == p }.count < p.maxStacks }
        }
        let from = exact.isEmpty ? open : exact
        return Weighted.pick(from.map(\.def.offerWeight), using: &rng).map { from[$0] }
    }
}
