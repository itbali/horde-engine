import Foundation

/// Активный навык-расходник Арсенала (вкладка SKILLS).
/// Поля как у `SkillDef` в 2.0.1: name, description, cost, maxCount, requiredClass.
/// Покупка: +1 к счётчику до maxCount; использование: −1 и кулдаун
/// max(0.2 с, cooldown × (1 − min(CDR, 0.75))) — spec §2.3.
struct SkillDef: Decodable {
    /// Совпадает с assets/abilities/<id>.webp
    let id: String
    let name: String
    /// Описание из бинаря 2.0.1
    let description: String
    let cost: Int
    let maxCount: Int
    /// raw-значение класса (`experimenter` / `soldier` / `engineer`); nil — навык для всех.
    /// Классовые навыки в магазине видны только своему классу.
    let requiredClass: String?
    /// Базовый кулдаун в секундах (TS COOLDOWN_MS / 1000)
    let cooldown: TimeInterval

    var icon: String { id }

    static func named(_ id: String) -> SkillDef? { all.first { $0.id == id } }

    /// Навыки пакета игры (`content/skills.json`): id — блок поведения `AbilityType`, остальное — данные
    static var all: [SkillDef] { GameContent.current.skills }
}
