import CoreGraphics
import Foundation

/// Изменение статов героя — общее для перков мастерства класса (`classes.json` → `perks[].effect`) и усилений
/// забега (`perks.json` → `perks[].effect`). В JSON — только то, что меняется; остальное нейтрально (×1, +0, нет).
/// Незнакомое поле — ошибка пакета (опечатка молча не сработала бы).
///
/// | поле | действие |
/// |---|---|
/// | `damageMult`, `fireRateMult`, `pickupMult`, `statusDurationMult`, `regenMult`, `coinMult` | множитель урона, темпа, радиуса подбора, длительности статусов, регенерации, монет (идёт в `CoinMath`, а не в Greed) |
/// | `maxHpMult` | множитель здоровья (с округлением) |
/// | `dashCooldownMult` | множитель отката рывка (не меньше `PlayerStats.minDashCooldown`) |
/// | `critChance` | +шанс крита (не выше 1) |
/// | `critDamage`, `armor` | +бонус крита, +броня |
/// | `extraPierce`, `extraChain` | +враг насквозь, +враг в цепи у всех стволов; `extraChain` — и у взмаха ближнего боя (от ближайшего задетого, вне дуги) |
/// | `dodge`, `moveSpeedMult`, `rangeMult` | +уворот (не выше 0,9), множители скорости бега и дальности |
/// | `reloadMult`, `abilityCooldownMult` | множители ВРЕМЕНИ: 0.85 — перезарядка или откат навыков на 15% короче |
/// | `onHit`, `onKillBlast`, `lifeOnKillEvery`, `versusStatus`, `arcMult`, `lowHpDamageMult`, `fullHpDamageMult`, `bossDamageMult`, `thorns`, `shieldEvery`, `dashStrike`, `crushMult` | боевые эффекты — `CombatExtras` |
/// | `lastStand`, `bloodlust`, `dashMine` | блоки движка: +30% урона ниже 30% здоровья; 1 HP за 5 убийств; рывок оставляет мину |
struct StatEffect: Decodable {
    var critChance: CGFloat = 0
    var lastStand = false
    var extraPierce = 0
    var fireRateMult: CGFloat = 1
    var pickupMult: CGFloat = 1
    var armor: CGFloat = 0
    var statusDurationMult: CGFloat = 1
    var regenMult: CGFloat = 1
    var maxHpMult: CGFloat = 1
    var damageMult: CGFloat = 1
    var critDamage: CGFloat = 0
    var extraChain = 0
    var coinMult: CGFloat = 1
    var dashCooldownMult: Double = 1
    var bloodlust = false
    var dashMine = false
    var dodge: CGFloat = 0
    var moveSpeedMult: CGFloat = 1
    var reloadMult: CGFloat = 1
    var rangeMult: CGFloat = 1
    var arcMult: CGFloat = 1
    var abilityCooldownMult: CGFloat = 1
    var onHit: [HitStatus] = []
    var onKillBlast: KillBlast?
    var lifeOnKillEvery = 0
    var versusStatus: [StatusKind: CGFloat] = [:]
    var lowHpDamageMult: CGFloat = 1
    var fullHpDamageMult: CGFloat = 1
    var bossDamageMult: CGFloat = 1
    var thorns = 0
    var shieldEvery: TimeInterval = 0
    var dashStrike: DashStrike?
    var crushMult: CGFloat = 1

    /// Рывок бьёт врагов на пути: ближе `radius` к линии рывка, урон — доля удара оружия героя
    struct DashStrike: Decodable {
        var damageShare: CGFloat
        var radius: CGFloat
    }

    /// Статус от попадания героя: с шансом `chance` на `duration` секунд
    struct HitStatus: Decodable {
        let kind: StatusKind
        var chance: Double
        var duration: TimeInterval
    }

    /// Взрыв на месте убитого: с шансом `chance`, урон — доля `damageShare` удара оружия героя
    struct KillBlast: Decodable {
        var chance: Double
        var radius: CGFloat
        var damageShare: CGFloat
    }

    init() {}

    private enum Keys: String, CodingKey, CaseIterable {
        case critChance, lastStand, extraPierce, fireRateMult, pickupMult, armor, statusDurationMult, regenMult, maxHpMult
        case damageMult, critDamage, extraChain, coinMult, dashCooldownMult, bloodlust, dashMine
        case dodge, moveSpeedMult, reloadMult, rangeMult, arcMult, abilityCooldownMult, onHit, onKillBlast, lifeOnKillEvery
        case versusStatus, lowHpDamageMult, fullHpDamageMult, bossDamageMult, thorns, shieldEvery
        case dashStrike, crushMult
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let unknown = try? decoder.container(keyedBy: AnyCodingKey.self).allKeys.first(where: { Keys(stringValue: $0.stringValue) == nil }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "нет поля эффекта «\(unknown.stringValue)»"))
        }
        func v(_ k: Keys, _ d: CGFloat) throws -> CGFloat { try c.decodeIfPresent(CGFloat.self, forKey: k) ?? d }
        func b(_ k: Keys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? false }
        func i(_ k: Keys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: k) ?? 0 }
        critChance = try v(.critChance, 0)
        lastStand = try b(.lastStand)
        extraPierce = try i(.extraPierce)
        fireRateMult = try v(.fireRateMult, 1); pickupMult = try v(.pickupMult, 1); armor = try v(.armor, 0)
        statusDurationMult = try v(.statusDurationMult, 1); regenMult = try v(.regenMult, 1); maxHpMult = try v(.maxHpMult, 1)
        damageMult = try v(.damageMult, 1); critDamage = try v(.critDamage, 0); extraChain = try i(.extraChain)
        coinMult = try v(.coinMult, 1); dashCooldownMult = try c.decodeIfPresent(Double.self, forKey: .dashCooldownMult) ?? 1
        bloodlust = try b(.bloodlust); dashMine = try b(.dashMine)
        dodge = try v(.dodge, 0); moveSpeedMult = try v(.moveSpeedMult, 1); reloadMult = try v(.reloadMult, 1)
        rangeMult = try v(.rangeMult, 1); arcMult = try v(.arcMult, 1); abilityCooldownMult = try v(.abilityCooldownMult, 1)
        onHit = try c.decodeIfPresent([HitStatus].self, forKey: .onHit) ?? []
        onKillBlast = try c.decodeIfPresent(KillBlast.self, forKey: .onKillBlast)
        lifeOnKillEvery = try i(.lifeOnKillEvery); thorns = try i(.thorns)
        for (name, mult) in try c.decodeIfPresent([String: CGFloat].self, forKey: .versusStatus) ?? [:] {
            guard let kind = StatusKind(rawValue: name) else {
                throw DecodingError.dataCorruptedError(forKey: .versusStatus, in: c, debugDescription: "нет статуса «\(name)»")
            }
            versusStatus[kind] = mult
        }
        lowHpDamageMult = try v(.lowHpDamageMult, 1); fullHpDamageMult = try v(.fullHpDamageMult, 1)
        bossDamageMult = try v(.bossDamageMult, 1)
        shieldEvery = try c.decodeIfPresent(TimeInterval.self, forKey: .shieldEvery) ?? 0
        dashStrike = try c.decodeIfPresent(DashStrike.self, forKey: .dashStrike); crushMult = try v(.crushMult, 1)
        for (key, value) in [(Keys.moveSpeedMult, moveSpeedMult), (.reloadMult, reloadMult), (.rangeMult, rangeMult),
                             (.arcMult, arcMult), (.abilityCooldownMult, abilityCooldownMult)] where value <= 0 {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "множитель должен быть больше 0")
        }
        if lifeOnKillEvery < 0 || thorns < 0 || shieldEvery < 0 {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "lifeOnKillEvery, thorns, shieldEvery — не меньше 0"))
        }
    }

    /// Применить к статам (порядок — как в 2.0.1: крит с потолком 1, здоровье — с округлением)
    func apply(to s: inout PlayerStats) {
        if critChance != 0 { s.critChance = min(1, s.critChance + critChance) }
        if lastStand { s.lastStand = true }
        s.extraPierce += extraPierce
        if fireRateMult != 1 { s.fireRateMult *= fireRateMult }
        if pickupMult != 1 { s.pickupRadius *= pickupMult }
        s.armor += armor
        if statusDurationMult != 1 { s.statusDurationMult *= statusDurationMult }
        if regenMult != 1 { s.hpRegenPerSecond *= regenMult }
        if maxHpMult != 1 { s.maxHP = Int((CGFloat(s.maxHP) * maxHpMult).rounded()) }
        if damageMult != 1 { s.damageMult *= damageMult }
        s.critDamage += critDamage
        s.extraChain += extraChain
        if coinMult != 1 { s.coinPerkMult *= coinMult }
        if dashCooldownMult != 1 { s.dashCooldown = max(PlayerStats.minDashCooldown, s.dashCooldown * dashCooldownMult) }
        if bloodlust { s.bloodlust = true }
        if dashMine { s.dashMine = true }
        if dodge != 0 { s.dodgeChance = max(0, min(0.9, s.dodgeChance + dodge)) }
        if moveSpeedMult != 1 { s.moveSpeed *= moveSpeedMult }
        // В пакете — множитель времени, а в статах — скорости перезарядки
        if reloadMult != 1 { s.reloadMult /= reloadMult }
        if rangeMult != 1 { s.rangeMult *= rangeMult }
        if abilityCooldownMult != 1 { s.cooldownReduction = min(0.75, 1 - (1 - s.cooldownReduction) * abilityCooldownMult) }
    }

    /// Сложить с другим эффектом (общие потолки `PerkCaps` считаются по сумме): прибавки складываются, множители
    /// перемножаются; «раз в N» (`lifeOnKillEvery`, `shieldEvery`) складываются частотой — см. `CombatExtras`
    mutating func merge(_ e: StatEffect) {
        critChance += e.critChance; critDamage += e.critDamage; armor += e.armor; dodge += e.dodge
        extraPierce += e.extraPierce; extraChain += e.extraChain; thorns += e.thorns
        fireRateMult *= e.fireRateMult; pickupMult *= e.pickupMult; statusDurationMult *= e.statusDurationMult
        regenMult *= e.regenMult; maxHpMult *= e.maxHpMult; damageMult *= e.damageMult; coinMult *= e.coinMult
        dashCooldownMult *= e.dashCooldownMult; moveSpeedMult *= e.moveSpeedMult; reloadMult *= e.reloadMult
        rangeMult *= e.rangeMult; arcMult *= e.arcMult; abilityCooldownMult *= e.abilityCooldownMult
        lowHpDamageMult *= e.lowHpDamageMult; fullHpDamageMult *= e.fullHpDamageMult; bossDamageMult *= e.bossDamageMult
        lastStand = lastStand || e.lastStand; bloodlust = bloodlust || e.bloodlust; dashMine = dashMine || e.dashMine
    }
}

/// Любой ключ JSON — проверить, что в объекте нет незнакомых полей
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Усиление забега из пакета (`content/perks.json`): выбор 1 из 3 (`PerkChoiceOverlay`) после босса, а с
/// `rules.json` → `perkChoice` — и между волнами. Действует до конца забега; в сохранение не идёт (`RunState` живёт в памяти)
struct PerkDef: Decodable {
    let id: String
    /// Значок `ui_icons`/`buffs` (`UIIcon.sprite`)
    let icon: String
    /// Ключи перевода названия и описания
    let title: String
    let details: String
    /// Сколько раз можно взять за забег
    let maxStacks: Int
    let effect: StatEffect
    /// Редкость: цвет карточки и вес в рулетке по умолчанию
    let rarity: PerkRarity?
    /// Вес в рулетке предложения (нет — по редкости)
    let weight: Double?
    /// О чём усиление (для игрока и отчётов; на предложение не влияет)
    let tags: [PerkTag]?
    /// Предлагается, только если взяты все эти усиления
    let requires: [String]?
    /// Предлагается, только если в лоадауте есть такое оружие
    let weapons: WeaponKind?

    enum WeaponKind: String, Decodable { case ranged, melee }
}

enum PerkRarity: String, Decodable, CaseIterable {
    case common, rare, epic
    var weight: Double {
        switch self {
        case .common: return 100
        case .rare: return 40
        case .epic: return 12
        }
    }

    /// Обещание награды, посреди фразы: «за этаж: редкое усиление на забег»
    var promise: String {
        switch self {
        case .common: return L("a boost for the run")
        case .rare: return L("a rare boost for the run")
        case .epic: return L("an epic boost for the run")
        }
    }
}

enum PerkTag: String, Decodable, CaseIterable {
    case fire, ice, poison, shock, crit, blast, damage, defense, mobility, economy
}

/// Файл `content/perks.json`
struct PerksFile: Decodable {
    let perks: [PerkDef]
    let synergies: [SynergyDef]?
}

/// Сочетание усилений (`perks.json` → `synergies`): срабатывает само, когда взяты все `needs`
/// (id, записанный дважды, — нужно две штуки)
struct SynergyDef: Decodable {
    let id: String
    let icon: String
    let title: String
    let details: String
    let needs: [String]
    let effect: StatEffect?
    let reaction: Reaction?

    /// Реакция статусов: на враге разом все `when` — взрыв, раскол или перенос на соседей
    struct Reaction: Decodable {
        enum Kind: String, Decodable {
            /// Урон всем в радиусе; статусы `when` с врага сгорают
            case explosion
            /// То же ледяными осколками
            case shatter
            /// Статусы `when` перекидываются на соседей в радиусе
            case spread
        }
        let when: [StatusKind]
        let kind: Kind
        let radius: CGFloat
        /// Урон — доля удара оружия героя
        let damageShare: CGFloat?
        /// Не чаще раза в столько секунд
        let cooldown: TimeInterval?
    }
}
