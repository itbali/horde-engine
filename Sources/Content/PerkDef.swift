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
/// | `extraPierce`, `extraChain` | +враг насквозь, +враг в цепи у всех стволов |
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

    private enum Keys: String, CodingKey, CaseIterable {
        case critChance, lastStand, extraPierce, fireRateMult, pickupMult, armor, statusDurationMult, regenMult, maxHpMult
        case damageMult, critDamage, extraChain, coinMult, dashCooldownMult, bloodlust, dashMine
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
    }
}

/// Любой ключ JSON — проверить, что в объекте нет незнакомых полей
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Усиление забега из пакета (`content/perks.json`): после каждого босса — выбор 1 из 3 (`PerkChoiceOverlay`).
/// Действует до конца забега; в сохранение не идёт (`RunState` живёт в памяти)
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
}

/// Файл `content/perks.json`
struct PerksFile: Decodable {
    let perks: [PerkDef]
}
