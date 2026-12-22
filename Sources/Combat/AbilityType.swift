import Foundation

/// Активируемые абилки с кулдауном. По 3 на класс (DECISIONS.md);
/// остальные зарезервированы под будущий выбор при прокачке.
enum AbilityType: String, CaseIterable {
    case dash, freeze, grenade, cluster_grenade, airstrike, ground_slam
    case emp, turret, trap_mine, medkit, poison_cloud, stimulation_vial, battle_shout
    /// Баррикада инженера (из веб-версии, 17.12.2026; `BarricadeEffect`)
    case barricade

    var cooldown: TimeInterval {
        switch self {
        case .dash: return 6
        case .freeze: return 22
        case .grenade: return 8
        case .cluster_grenade: return 14
        case .airstrike: return 20
        case .ground_slam: return 12
        case .emp: return 25
        case .turret: return 18
        case .trap_mine: return 10
        case .medkit: return 30
        case .poison_cloud: return 12
        case .stimulation_vial: return 15
        case .battle_shout: return 15
        case .barricade: return 30
        }
    }

}

/// Кнопка навыка в бою: расходник 2.0.1 со счётчиком «xN» и кулдауном.
/// КД: max(0.2, база × (1 − min(CDR, 0.75))) (2.0.1/TS abilityStore).
final class AbilitySlot {
    let type: AbilityType
    /// id навыка в сохранении (SkillDef.id)
    let skillId: String
    /// Меняется посреди забега (`abilityCooldownMult` усилений); начатый откат сохраняет свою долю
    var cooldown: TimeInterval {
        didSet { if oldValue > 0 { cooldownRemaining *= cooldown / oldValue } }
    }
    private(set) var cooldownRemaining: TimeInterval = 0

    var isReady: Bool { cooldownRemaining <= 0 }
    var cooldownFraction: CGFloat {
        cooldown > 0 ? CGFloat(cooldownRemaining / cooldown) : 0
    }

    init(type: AbilityType, skillId: String, cooldown: TimeInterval) {
        self.type = type
        self.skillId = skillId
        self.cooldown = cooldown
    }

    func update(deltaTime dt: TimeInterval) {
        cooldownRemaining = max(0, cooldownRemaining - dt)
    }

    func trigger() {
        cooldownRemaining = cooldown
    }
}
