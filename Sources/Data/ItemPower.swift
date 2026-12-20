import Foundation

/// «Сила» набора характеристик — сумма вкладов в процентах прироста героя. Те же веса, что в
/// scripts/balance/rebalance_gear.py (по ним выровнены редкости, DECISIONS.md 10.12.2026).
/// В интерфейсе: стрелка «лучше/хуже» на карточке рюкзака, сортировка «лучшие сначала»,
/// две главные характеристики вещи.
extension ItemStats {
    static let powerWeights: [String: Double] = [
        "armor": 0.8, "maxHp": 0.6, "dodge": 160, "speed": 0.4, "damage": 100, "fireRate": 100,
        "critChance": 70, "critDamage": 30, "magazineSize": 30, "reloadSpeed": 30, "pickupRange": 15,
        "statusEffectDuration": 15, "cooldownReduction": 40, "minionDamage": 15, "dashCooldown": -15,
    ]

    var power: Double {
        ItemStats.fields.reduce(0) { $0 + (ItemStats.powerWeights[$1.key] ?? 0) * self[keyPath: $1.path] }
    }

    /// Характеристики по убыванию вклада (штрафы — в конце)
    var byContribution: [(key: String, value: Double)] {
        nonZero.map { ($0.key, $0.value) }
            .sorted { (ItemStats.powerWeights[$0.key] ?? 0) * $0.value > (ItemStats.powerWeights[$1.key] ?? 0) * $1.value }
    }

    /// Полные названия характеристик (карточка вещи, специализации класса); переводятся при показе
    private static let statNames: [String: String] = [ // i18n-keys
        "damage": "Damage", "fireRate": "Fire Rate", "critChance": "Crit Chance", "critDamage": "Crit Damage",
        "magazineSize": "Magazine", "reloadSpeed": "Reload Speed", "armor": "Armor", "maxHp": "Max HP",
        "dodge": "Dodge", "speed": "Speed", "pickupRange": "Pickup Range", "cooldownReduction": "Cooldown Reduction",
        "dashCooldown": "Dash Cooldown", "statusEffectDuration": "Status Duration", "minionDamage": "Turret Damage",
    ]

    private static func isFlat(_ key: String) -> Bool { ["armor", "maxHp", "speed"].contains(key) }

    /// «+12» / «+8%»
    static func number(_ key: String, _ value: Double) -> String {
        let sign = value > 0 ? "+" : (value < 0 ? "−" : "")
        return isFlat(key) ? "\(sign)\(Int(abs(value).rounded()))" : "\(sign)\(Int((abs(value) * 100).rounded()))%"
    }

    /// «+15% Fire Rate», «+20 Armor»
    static func statText(_ key: String, _ value: Double) -> String { "\(number(key, value)) \(statName(key))" }

    static func statName(_ key: String) -> String { statNames[key].map { L($0) } ?? key }

    /// Короткая запись для карточки рюкзака: «+12 ARM», «+8% DMG»
    static func shortText(_ key: String, _ value: Double) -> String {
        let flat = ["armor": "ARM", "maxHp": "HP", "speed": "SPD"] // i18n-keys
        let pct = [ // i18n-keys
                   "damage": "DMG", "fireRate": "F.R", "critChance": "CRT", "critDamage": "C.D", "magazineSize": "MAG",
                   "reloadSpeed": "RLD", "dodge": "DDG", "pickupRange": "PICK", "statusEffectDuration": "STS",
                   "cooldownReduction": "CDR", "minionDamage": "TUR", "dashCooldown": "DASH"]
        let sign = value > 0 ? "+" : ""
        if let name = flat[key] { return "\(sign)\(Int(value.rounded())) \(L(name))" }
        return "\(sign)\(Int((value * 100).rounded()))% \(pct[key].map { L($0) } ?? key)"
    }
}

/// Порядок вещей в рюкзаке (только показ: сами вещи в сохранении не переставляются)
enum BackpackSort: String, CaseIterable {
    case slot, rarity, best

    var title: String {
        switch self {
        case .slot: return L("SLOT")
        case .rarity: return L("RARITY")
        case .best: return L("BEST")
        }
    }

    var next: BackpackSort {
        let all = BackpackSort.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    static var saved: BackpackSort {
        get { UserDefaults.standard.string(forKey: "settings_backpackSort").flatMap(BackpackSort.init) ?? .slot }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "settings_backpackSort") }
    }
}
