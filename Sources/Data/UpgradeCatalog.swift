import Foundation

/// Пассивный апгрейд Арсенала (вкладка UPGRADES).
/// Поля как у `UpgradeDef` в 2.0.1: name, description, icon, maxLevel, baseCost, costMultiplier, effectPerLevel.
struct UpgradeDef: Decodable {
    let id: String
    let name: String
    /// Текст «за уровень» из бинаря 2.0.1
    let description: String
    /// Имя иконки в assets/skills/<icon>.webp
    let icon: String
    let maxLevel: Int
    let baseCost: Double
    let costMultiplier: Double
    /// Эффект за уровень: 10 для Vitality (HP), у остальных — доля (0.05 = 5%)
    let effectPerLevel: Double

    /// Цена покупки следующего уровня при текущем уровне `level` (0-based):
    /// floor(baseCost × costMultiplier^level) — сверено со скринами 2.0.1 до монеты.
    func cost(atLevel level: Int) -> Int {
        Int(floor(baseCost * pow(costMultiplier, Double(level))))
    }

    /// Суммарный эффект на уровне `level`
    func effect(atLevel level: Int) -> Double { effectPerLevel * Double(level) }

    static func named(_ id: String) -> UpgradeDef? { GameContent.current.upgradeIndex[id] }

    /// Блоки эффектов движка: id апгрейда в пакете — один из них (формулы — `PlayerStatsBuilder`, монеты — `CoinMath`)
    static let effects: Set<String> = ["vitality", "agility", "endurance", "magnetism", "greed", "dodge", "ballistics",
                                       "trigger_happy", "sleight_hand", "deep_pockets", "crit_damage", "crit_chance"]

    /// Апгрейды пакета в порядке экрана (`content/upgrades.json`; у зомби-игры — 12 апгрейдов 2.0.1)
    static var all: [UpgradeDef] { GameContent.current.upgrades }

    /// Сила апгрейда на уровне `level`: эффект за уровень из пакета × уровень; апгрейда нет в пакете — 0
    static func effect(_ id: String, level: Int) -> Double {
        (named(id)?.effectPerLevel ?? 0) * Double(level)
    }

    /// Сверка с ценами со скриншотов 2.0.1:
    /// Dodge 9/10 → 21345, Trigger Happy 8/10 → 5125, Ballistics 22/99 → 13801.
    static func selfCheck() -> Bool {
        guard let dodge = named("dodge"), let th = named("trigger_happy"), let bal = named("ballistics") else {
            assertionFailure("UpgradeDef.selfCheck: missing upgrade")
            return false
        }
        let ok = dodge.cost(atLevel: 9) == 21345
            && th.cost(atLevel: 8) == 5125
            && bal.cost(atLevel: 22) == 13801
            && bal.maxLevel == 99
            && all.count == 12
        assert(ok, "UpgradeDef.selfCheck: costs differ from 2.0.1 screenshots")
        return ok
    }
}
